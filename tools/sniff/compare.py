#!/usr/bin/env python3
"""Diff the same endpoint as this app sends it against as the official app does.

The intended use is one capture per app, taken minutes apart against the same
account, and one question: what does theirs carry that ours does not?

    ./tools/sniff/compare.py --ours captures/session-A.jsonl \
                             --theirs captures/session-B.jsonl \
                             --path ConfirmSmsVerificationCode

Prints, per matched pair: the URL, every header only one side sends or where
the values differ, and a field-by-field diff of the JSON bodies. Redacted
values compare by descriptor, so `{"__redacted": ...}` on both sides with the
same shape and length reads as "same shape", and a hash that matches reads as
"the same value" - which is the whole point of the redaction format.

With no --path it lists every endpoint each capture touched and which are in
one but not the other. That listing is often the answer on its own: a call the
official app makes and ours never does is exactly the shape of a server that
faults on a record nothing created.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

# Headers that differ on every request by design and say nothing about the API.
NOISE_HEADERS = {
    "content-length",
    "date",
    "host",
    "connection",
    "keep-alive",
    "postman-token",
    "x-request-id",
    "traceparent",
}


def load(path: Path) -> list[dict[str, Any]]:
    records = []
    with path.open(encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return records


def endpoint(record: dict[str, Any]) -> str:
    return f"{record['request']['method']} {record['request']['path']}"


def describe(value: Any) -> str:
    """A redacted value's descriptor, or the value itself."""
    if isinstance(value, dict) and "__redacted" in value:
        bits = [f"<{value.get('t', '?')}"]
        if "len" in value:
            bits.append(f"len={value['len']}")
        if "shape" in value:
            bits.append(f"shape={value['shape']}")
        bits.append(f"#{str(value['__redacted'])[:8]}>")
        return " ".join(bits)
    if isinstance(value, (dict, list)):
        return json.dumps(value, ensure_ascii=False, sort_keys=True)
    return json.dumps(value, ensure_ascii=False)


def flatten(node: Any, prefix: str = "") -> dict[str, Any]:
    """JSON to dotted paths, so two bodies can be compared key by key."""
    if isinstance(node, dict) and "__redacted" not in node:
        out: dict[str, Any] = {}
        for key, value in node.items():
            out.update(flatten(value, f"{prefix}.{key}" if prefix else key))
        return out
    if isinstance(node, list):
        out = {}
        for index, value in enumerate(node):
            out.update(flatten(value, f"{prefix}[{index}]"))
        return out or {prefix or "<root>": "[]"}
    return {prefix or "<root>": node}


def header_map(headers: Any) -> dict[str, Any]:
    if isinstance(headers, dict):
        return {k.lower(): v for k, v in headers.items() if k.lower() not in NOISE_HEADERS}
    if isinstance(headers, list):
        out = {}
        for item in headers:
            if isinstance(item, (list, tuple)) and len(item) == 2:
                name = str(item[0]).lower()
                if name not in NOISE_HEADERS:
                    out[name] = item[1]
        return out
    return {}


def diff_maps(ours: dict[str, Any], theirs: dict[str, Any], label: str) -> None:
    only_theirs = [k for k in theirs if k not in ours]
    only_ours = [k for k in ours if k not in theirs]
    differing = [k for k in ours if k in theirs and describe(ours[k]) != describe(theirs[k])]

    if not (only_theirs or only_ours or differing):
        print(f"    {label}: identical")
        return

    print(f"    {label}:")
    for key in sorted(only_theirs):
        print(f"      + only theirs  {key} = {describe(theirs[key])}")
    for key in sorted(only_ours):
        print(f"      - only ours    {key} = {describe(ours[key])}")
    for key in sorted(differing):
        print(f"      ~ {key}")
        print(f"          ours   {describe(ours[key])}")
        print(f"          theirs {describe(theirs[key])}")


def inventory(ours: list[dict], theirs: list[dict]) -> None:
    ours_eps = {endpoint(r) for r in ours}
    theirs_eps = {endpoint(r) for r in theirs}

    print("Endpoints the official app calls and this one never does:")
    missing = sorted(theirs_eps - ours_eps)
    for ep in missing:
        statuses = sorted({str(r["response"]["status"]) for r in theirs if endpoint(r) == ep})
        print(f"  + {ep}   [{', '.join(statuses)}]")
    if not missing:
        print("  (none)")

    print("\nEndpoints only this app calls:")
    extra = sorted(ours_eps - theirs_eps)
    for ep in extra:
        statuses = sorted({str(r["response"]["status"]) for r in ours if endpoint(r) == ep})
        print(f"  - {ep}   [{', '.join(statuses)}]")
    if not extra:
        print("  (none)")

    print("\nIn both:")
    for ep in sorted(ours_eps & theirs_eps):
        ours_st = sorted({str(r["response"]["status"]) for r in ours if endpoint(r) == ep})
        theirs_st = sorted({str(r["response"]["status"]) for r in theirs if endpoint(r) == ep})
        flag = "  <-- differs" if ours_st != theirs_st else ""
        print(f"    {ep}   ours [{', '.join(ours_st)}]  theirs [{', '.join(theirs_st)}]{flag}")


def compare(ours: list[dict], theirs: list[dict], needle: str) -> int:
    def matching(records: list[dict]) -> list[dict]:
        return [r for r in records if needle.lower() in r["request"]["path"].lower()]

    ours_hits, theirs_hits = matching(ours), matching(theirs)
    if not ours_hits and not theirs_hits:
        print(f"No request matching {needle!r} in either capture.", file=sys.stderr)
        return 1
    if not ours_hits:
        print(f"Only the official app called {needle!r} - this app never did. "
              f"That is itself the finding.", file=sys.stderr)
    if not theirs_hits:
        print(f"Only this app called {needle!r}.", file=sys.stderr)

    # Chronological, so attempt N lines up with attempt N.
    ours_hits.sort(key=lambda r: r.get("started_at", 0))
    theirs_hits.sort(key=lambda r: r.get("started_at", 0))

    for index in range(max(len(ours_hits), len(theirs_hits))):
        ours_rec = ours_hits[index] if index < len(ours_hits) else None
        theirs_rec = theirs_hits[index] if index < len(theirs_hits) else None
        print(f"\n{'=' * 70}\nattempt {index + 1}")

        for name, rec in (("ours", ours_rec), ("theirs", theirs_rec)):
            if rec is None:
                print(f"  {name}: (no {index + 1}th attempt)")
                continue
            req, resp = rec["request"], rec["response"]
            query = req.get("query") or {}
            suffix = f"?{json.dumps(query, ensure_ascii=False)}" if query else ""
            print(f"  {name}: {req['method']} {req['scheme']}://{req['host']}{req['path']}{suffix}")
            print(f"        -> {resp['status']} {resp.get('reason', '')}")

        if ours_rec is None or theirs_rec is None:
            continue

        diff_maps(
            header_map(ours_rec["request"].get("headers")),
            header_map(theirs_rec["request"].get("headers")),
            "request headers",
        )
        diff_maps(
            flatten(ours_rec["request"].get("body")),
            flatten(theirs_rec["request"].get("body")),
            "request body",
        )
        diff_maps(
            flatten(ours_rec["response"].get("body")),
            flatten(theirs_rec["response"].get("body")),
            "response body",
        )

    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--ours", required=True, help="capture .jsonl from this app")
    parser.add_argument("--theirs", required=True, help="capture .jsonl from the official app")
    parser.add_argument(
        "--path",
        help="substring of the request path to compare; omit to list endpoints instead",
    )
    args = parser.parse_args()

    ours = load(Path(args.ours))
    theirs = load(Path(args.theirs))
    if not ours:
        print(f"{args.ours} has no flows", file=sys.stderr)
        return 1
    if not theirs:
        print(f"{args.theirs} has no flows", file=sys.stderr)
        return 1

    print(f"ours   {args.ours}  ({len(ours)} flows)")
    print(f"theirs {args.theirs}  ({len(theirs)} flows)\n")

    if not args.path:
        inventory(ours, theirs)
        return 0
    return compare(ours, theirs, args.path)


if __name__ == "__main__":
    raise SystemExit(main())
