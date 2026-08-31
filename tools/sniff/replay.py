#!/usr/bin/env python3
"""Re-issue a captured request, so you can confirm how an endpoint behaves
before writing the Kotlin client for it.

Captures are redacted; the real values live in the gitignored
`<session>.secrets.json` sidecar next to them, which this script reads back to
rebuild the original request.

    python3 tools/sniff/replay.py --list
    python3 tools/sniff/replay.py --index 4 --dry-run     # print an equivalent curl
    python3 tools/sniff/replay.py --index 4               # actually send it
    python3 tools/sniff/replay.py --index 4 --header 'Authorization: Bearer <new>'

Useful checks once it runs: does the endpoint answer without the auth header
(--drop-header Authorization), does a stale token give 401, does the check-in
code change between two calls a minute apart.
"""

from __future__ import annotations

import argparse
import glob
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any
from urllib.parse import urlencode

# Never replayed verbatim - they describe the captured connection, not this one.
SKIP_HEADERS = {"host", "content-length", "connection", "accept-encoding", "transfer-encoding"}


def rehydrate(node: Any, secrets: dict[str, str]) -> Any:
    """Replace redaction descriptors with the captured values."""
    if isinstance(node, dict):
        ref = node.get("__redacted")
        if isinstance(ref, str):
            value = secrets.get(ref)
            if value is None:
                raise KeyError(
                    f"secret {ref} is not in the sidecar - replay needs the "
                    f"session-*.secrets.json written alongside the capture"
                )
            kind = node.get("t", "str")
            return json.loads(value) if kind in ("num", "json") else value
        return {key: rehydrate(value, secrets) for key, value in node.items()}
    if isinstance(node, list):
        return [rehydrate(item, secrets) for item in node]
    return node


def load_session(path: Path) -> tuple[list[dict[str, Any]], dict[str, str]]:
    flows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    sidecar = path.with_suffix("").with_suffix(".secrets.json")
    if not sidecar.exists():
        sidecar = Path(str(path)[: -len(".jsonl")] + ".secrets.json")
    secrets = json.loads(sidecar.read_text(encoding="utf-8")) if sidecar.exists() else {}
    return flows, secrets


def build_request(
    flow: dict[str, Any],
    secrets: dict[str, str],
    extra_headers: list[str],
    drop_headers: list[str],
) -> tuple[str, str, dict[str, str], bytes | None]:
    request = flow["request"]
    url = f"{request['scheme']}://{request['host']}{request['path']}"
    query = rehydrate(request.get("query") or {}, secrets)
    if query:
        url += "?" + urlencode({k: str(v) for k, v in query.items()})

    dropped = {name.lower() for name in drop_headers}
    headers: dict[str, str] = {}
    for name, value in rehydrate(request.get("headers") or {}, secrets).items():
        if name.lower() in SKIP_HEADERS or name.lower() in dropped or name.startswith(":"):
            continue
        headers[name] = value if isinstance(value, str) else json.dumps(value)
    for raw in extra_headers:
        name, _, value = raw.partition(":")
        headers[name.strip()] = value.strip()

    body_spec = request.get("body") or {}
    body: bytes | None = None
    if "json" in body_spec:
        body = json.dumps(rehydrate(body_spec["json"], secrets)).encode("utf-8")
        headers.setdefault("Content-Type", "application/json")
    elif "form" in body_spec:
        form = rehydrate(body_spec["form"], secrets)
        body = urlencode({k: str(v) for k, v in form.items()}).encode("utf-8")
        headers.setdefault("Content-Type", "application/x-www-form-urlencoded")
    elif "text" in body_spec:
        text = rehydrate(body_spec["text"], secrets)
        body = (text if isinstance(text, str) else json.dumps(text)).encode("utf-8")

    return request["method"], url, headers, body


def as_curl(method: str, url: str, headers: dict[str, str], body: bytes | None) -> str:
    parts = [f"curl -i -X {method} '{url}'"]
    parts += [f"  -H '{name}: {value}'" for name, value in headers.items()]
    if body is not None:
        parts.append("  --data-raw " + json.dumps(body.decode("utf-8", "replace")))
    return " \\\n".join(parts)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--session", help="capture .jsonl (default: newest in ./captures)")
    parser.add_argument("--index", type=int, help="flow number from --list")
    parser.add_argument("--list", action="store_true", help="list the flows in the session")
    parser.add_argument("--header", action="append", default=[], help="add/override a header")
    parser.add_argument("--drop-header", action="append", default=[], help="send without this header")
    parser.add_argument("--dry-run", action="store_true", help="print curl instead of sending")
    parser.add_argument("--timeout", type=float, default=30.0)
    args = parser.parse_args()

    if args.session:
        path = Path(args.session)
    else:
        candidates = sorted(glob.glob("captures/*.jsonl"))
        if not candidates:
            print("no capture files in ./captures", file=sys.stderr)
            return 1
        path = Path(candidates[-1])

    flows, secrets = load_session(path)
    print(f"session: {path} ({len(flows)} flows, {len(secrets)} secrets)\n", file=sys.stderr)

    if args.list or args.index is None:
        for index, flow in enumerate(flows):
            request, response = flow["request"], flow["response"]
            print(f"{index:4d}  {response['status']}  {request['method']:6s} {request['host']}{request['path']}")
        return 0

    if not 0 <= args.index < len(flows):
        print(f"index out of range (0..{len(flows) - 1})", file=sys.stderr)
        return 2

    try:
        method, url, headers, body = build_request(flows[args.index], secrets, args.header, args.drop_header)
    except KeyError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 3

    if args.dry_run:
        print(as_curl(method, url, headers, body))
        return 0

    request = urllib.request.Request(url=url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=args.timeout) as response:
            status, payload, response_headers = response.status, response.read(), dict(response.headers)
    except urllib.error.HTTPError as exc:
        status, payload, response_headers = exc.code, exc.read(), dict(exc.headers)
    except urllib.error.URLError as exc:
        print(f"request failed: {exc.reason}", file=sys.stderr)
        return 4

    print(f"HTTP {status}")
    for name, value in response_headers.items():
        print(f"{name}: {value}")
    print()
    text = payload.decode("utf-8", "replace")
    try:
        print(json.dumps(json.loads(text), indent=2, ensure_ascii=False))
    except ValueError:
        print(text[:4000])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
