#!/usr/bin/env python3
"""Turn captured flows into an endpoint inventory, an OpenAPI document and a
paste-ready Kotlin endpoint table.

    python3 tools/sniff/analyze.py                     # every capture in ./captures
    python3 tools/sniff/analyze.py captures/session-*.jsonl
    python3 tools/sniff/analyze.py --out api/observed

Only the standard library is required. OpenAPI is always written as JSON; YAML
is written too when PyYAML happens to be importable.
"""

from __future__ import annotations

import argparse
import glob
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

UUID_RE = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", re.I)
HEX_RE = re.compile(r"[0-9a-f]+", re.I)
OPAQUE_RE = re.compile(r"[A-Za-z0-9_-]{20,}")


def templatize(path: str) -> str:
    """Collapse identifier-looking path segments so variants group together."""
    out = []
    for segment in path.split("/"):
        if not segment:
            out.append(segment)
        elif UUID_RE.fullmatch(segment):
            out.append("{uuid}")
        elif segment.isdigit():
            out.append("{id}")
        elif len(segment) >= 16 and HEX_RE.fullmatch(segment):
            out.append("{hash}")
        elif OPAQUE_RE.fullmatch(segment) and not segment.isalpha():
            out.append("{token}")
        else:
            out.append(segment)
    return "/".join(out) or "/"


# --------------------------------------------------------------------- schema
def infer(node: Any) -> dict[str, Any]:
    if isinstance(node, dict):
        if "__redacted" in node:
            return {
                "type": "string",
                "x-redacted": True,
                "x-shape": node.get("shape"),
                "x-length": node.get("len"),
                "description": f"redacted at capture time ({node.get('shape')}, {node.get('len')} chars)",
            }
        return {
            "type": "object",
            "properties": {key: infer(value) for key, value in node.items()},
            "required": sorted(node.keys()),
        }
    if isinstance(node, list):
        if not node:
            return {"type": "array", "items": {}}
        items = infer(node[0])
        for element in node[1:]:
            items = merge(items, infer(element))
        return {"type": "array", "items": items}
    if isinstance(node, bool):
        return {"type": "boolean"}
    if isinstance(node, int):
        return {"type": "integer", "examples": [node]}
    if isinstance(node, float):
        return {"type": "number", "examples": [node]}
    if node is None:
        return {"type": "null"}
    return {"type": "string", "examples": [node]}


def merge(a: dict[str, Any], b: dict[str, Any]) -> dict[str, Any]:
    """Merge two inferred schemas across samples of the same endpoint."""
    if not a:
        return b
    if not b:
        return a
    if a.get("type") == "null":
        return {**b, "x-nullable": True}
    if b.get("type") == "null":
        return {**a, "x-nullable": True}
    if a.get("type") != b.get("type"):
        return {"oneOf": [a, b]}
    if a.get("type") == "object":
        properties = dict(a.get("properties", {}))
        for key, schema in b.get("properties", {}).items():
            properties[key] = merge(properties[key], schema) if key in properties else schema
        required = sorted(set(a.get("required", [])) & set(b.get("required", [])))
        return {"type": "object", "properties": properties, "required": required}
    if a.get("type") == "array":
        return {"type": "array", "items": merge(a.get("items", {}), b.get("items", {}))}
    examples = list(dict.fromkeys((a.get("examples") or []) + (b.get("examples") or [])))[:3]
    merged = {**a}
    if examples:
        merged["examples"] = examples
    if a.get("x-redacted") or b.get("x-redacted"):
        merged["x-redacted"] = True
    return merged


# ---------------------------------------------------------------- aggregation
class Endpoint:
    def __init__(self, method: str, host: str, template: str) -> None:
        self.method = method
        self.host = host
        self.template = template
        self.count = 0
        self.statuses: defaultdict[int, int] = defaultdict(int)
        self.query_keys: set[str] = set()
        self.request_headers: set[str] = set()
        self.needs_auth = False
        self.request_schema: dict[str, Any] = {}
        self.response_schema: dict[str, Any] = {}
        self.durations: list[float] = []
        self.sample: dict[str, Any] | None = None

    def add(self, record: dict[str, Any]) -> None:
        request, response = record["request"], record["response"]
        self.count += 1
        self.statuses[response["status"]] += 1
        self.durations.append(record.get("duration_ms") or 0.0)
        self.query_keys.update(request.get("query", {}).keys())
        for name in request.get("headers", {}):
            self.request_headers.add(name.lower())
            if name.lower() in ("authorization", "x-api-key", "x-auth-token", "cookie"):
                self.needs_auth = True
        body = request.get("body", {})
        if "json" in body:
            self.request_schema = merge(self.request_schema, infer(body["json"]))
        elif "form" in body:
            self.request_schema = merge(self.request_schema, infer(body["form"]))
        if "json" in response.get("body", {}) and 200 <= response["status"] < 300:
            self.response_schema = merge(self.response_schema, infer(response["body"]["json"]))
        if self.sample is None or (200 <= response["status"] < 300 and self.sample["response"]["status"] >= 300):
            self.sample = record

    @property
    def key(self) -> str:
        return f"{self.method} {self.host}{self.template}"


def load(paths: list[str]) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for path in paths:
        with open(path, encoding="utf-8") as handle:
            for line_no, line in enumerate(handle, 1):
                line = line.strip()
                if not line:
                    continue
                try:
                    records.append(json.loads(line))
                except ValueError as exc:
                    print(f"  ! {path}:{line_no} skipped ({exc})", file=sys.stderr)
    return records


# -------------------------------------------------------------------- outputs
def kotlin_name(method: str, template: str) -> str:
    parts = [p for p in re.split(r"[/{}\-.]", template) if p and p not in ("api", "v1", "v2", "v3")]
    camel = parts[0].lower() if parts else "root"
    for part in parts[1:]:
        camel += part[:1].upper() + part[1:]
    return f"{method.lower()}{camel[:1].upper()}{camel[1:]}"


def write_inventory(endpoints: list[Endpoint], out: Path) -> None:
    lines = [
        "# Observed API inventory",
        "",
        "Generated by `tools/sniff/analyze.py` from captured traffic. Values marked",
        "redacted were replaced at capture time; their shape and length are kept.",
        "",
        "| # | Method | Host | Path | Calls | Statuses | Auth | Median ms |",
        "|---|--------|------|------|-------|----------|------|-----------|",
    ]
    for index, endpoint in enumerate(endpoints, 1):
        statuses = ", ".join(f"{code}x{count}" for code, count in sorted(endpoint.statuses.items()))
        durations = sorted(endpoint.durations) or [0.0]
        median = durations[len(durations) // 2]
        lines.append(
            f"| {index} | `{endpoint.method}` | `{endpoint.host}` | `{endpoint.template}` | "
            f"{endpoint.count} | {statuses} | {'yes' if endpoint.needs_auth else 'no'} | {median:.0f} |"
        )
    lines.append("")
    for index, endpoint in enumerate(endpoints, 1):
        lines += [f"## {index}. `{endpoint.method} {endpoint.template}`", ""]
        lines.append(f"- host: `{endpoint.host}`")
        lines.append(f"- calls: {endpoint.count}, statuses: {dict(endpoint.statuses)}")
        lines.append(f"- auth header seen: {'yes' if endpoint.needs_auth else 'no'}")
        if endpoint.query_keys:
            lines.append(f"- query keys: {', '.join(sorted(endpoint.query_keys))}")
        if endpoint.request_schema:
            lines += ["", "Request body schema:", "", "```json",
                      json.dumps(endpoint.request_schema, indent=2, ensure_ascii=False), "```"]
        if endpoint.response_schema:
            lines += ["", "Response body schema:", "", "```json",
                      json.dumps(endpoint.response_schema, indent=2, ensure_ascii=False), "```"]
        lines.append("")
    out.write_text("\n".join(lines), encoding="utf-8")


def build_openapi(endpoints: list[Endpoint]) -> dict[str, Any]:
    hosts = sorted({endpoint.host for endpoint in endpoints})
    paths: dict[str, Any] = {}
    for endpoint in endpoints:
        operation: dict[str, Any] = {
            "operationId": kotlin_name(endpoint.method, endpoint.template),
            "summary": f"observed {endpoint.count}x on {endpoint.host}",
            "x-host": endpoint.host,
            "parameters": [],
            "responses": {},
        }
        for name in re.findall(r"\{(\w+)\}", endpoint.template):
            operation["parameters"].append(
                {"name": name, "in": "path", "required": True, "schema": {"type": "string"}}
            )
        for name in sorted(endpoint.query_keys):
            operation["parameters"].append(
                {"name": name, "in": "query", "required": False, "schema": {"type": "string"}}
            )
        if endpoint.needs_auth:
            operation["security"] = [{"bearerAuth": []}]
        if endpoint.request_schema:
            operation["requestBody"] = {
                "required": True,
                "content": {"application/json": {"schema": endpoint.request_schema}},
            }
        for status in sorted(endpoint.statuses):
            response: dict[str, Any] = {"description": f"seen {endpoint.statuses[status]}x"}
            if 200 <= status < 300 and endpoint.response_schema:
                response["content"] = {"application/json": {"schema": endpoint.response_schema}}
            operation["responses"][str(status)] = response
        paths.setdefault(endpoint.template, {})[endpoint.method.lower()] = operation

    return {
        "openapi": "3.1.0",
        "info": {
            "title": "MultiSport mobile API (observed)",
            "version": "0.0.0-observed",
            "description": (
                "Reconstructed from traffic captured on the owner's own device and account. "
                "Undocumented and unstable - treat every field as a hypothesis until re-verified."
            ),
        },
        "servers": [{"url": f"https://{host}"} for host in hosts],
        "components": {
            "securitySchemes": {"bearerAuth": {"type": "http", "scheme": "bearer"}}
        },
        "paths": paths,
    }


def write_kotlin(endpoints: list[Endpoint], out: Path) -> None:
    lines = [
        "// Generated by tools/sniff/analyze.py - paste into",
        "// shared/src/commonMain/kotlin/app/openmultisport/core/provider/multisport/MultisportEndpoints.kt",
        "",
        "internal object ObservedEndpoints {",
    ]
    seen: set[str] = set()
    for endpoint in endpoints:
        name = kotlin_name(endpoint.method, endpoint.template)
        suffix = 2
        while name in seen:
            name, suffix = f"{name}{suffix}", suffix + 1
        seen.add(name)
        lines.append(f'    // {endpoint.method} https://{endpoint.host}{endpoint.template}'
                     f'  ({endpoint.count} calls, auth={endpoint.needs_auth})')
        lines.append(f'    const val {name}: String = "{endpoint.template}"')
    lines += ["}", ""]
    out.write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("captures", nargs="*", help="capture .jsonl files (default: captures/*.jsonl)")
    parser.add_argument("--out", default="api/observed", help="output directory")
    args = parser.parse_args()

    paths = args.captures or sorted(glob.glob("captures/*.jsonl"))
    if not paths:
        print("no capture files found - run ./tools/sniff/capture.sh first", file=sys.stderr)
        return 1

    records = load(paths)
    if not records:
        print("capture files contained no flows", file=sys.stderr)
        return 1

    grouped: dict[tuple[str, str, str], Endpoint] = {}
    for record in records:
        request = record["request"]
        key = (request["method"], request["host"], templatize(request["path"]))
        grouped.setdefault(key, Endpoint(*key)).add(record)

    endpoints = sorted(grouped.values(), key=lambda e: (e.host, e.template, e.method))

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    write_inventory(endpoints, out_dir / "inventory.md")
    document = build_openapi(endpoints)
    (out_dir / "openapi.json").write_text(json.dumps(document, indent=2, ensure_ascii=False), encoding="utf-8")
    try:
        import yaml  # type: ignore

        (out_dir / "openapi.yaml").write_text(
            yaml.safe_dump(document, sort_keys=False, allow_unicode=True), encoding="utf-8"
        )
    except ImportError:
        pass
    write_kotlin(endpoints, out_dir / "endpoints.kt.txt")

    print(f"flows analysed : {len(records)} from {len(paths)} file(s)")
    print(f"endpoints found: {len(endpoints)}")
    for endpoint in endpoints:
        print(f"  {endpoint.method:6s} {endpoint.host}{endpoint.template}  ({endpoint.count})")
    print(f"\nwritten to {out_dir}/: inventory.md, openapi.json, endpoints.kt.txt")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
