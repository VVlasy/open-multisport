#!/usr/bin/env python3
"""Report the *shape* of the check-in seed material without revealing it.

Reads deviceToken / offlineCode from a capture's gitignored .secrets.json
sidecar and prints only structural facts — length, character classes, and
whether each part decodes as base64url or hex. The secret value itself is
never printed, so the output is safe to paste back here.

    python tools/sniff/inspect_token.py                 # newest secrets file
    python tools/sniff/inspect_token.py <secrets.json>  # a specific one
"""
from __future__ import annotations

import base64
import glob
import json
import os
import sys


def charclasses(s: str) -> str:
    cls = []
    if any(c.isdigit() for c in s): cls.append("digits")
    if any(c.islower() for c in s): cls.append("lower")
    if any(c.isupper() for c in s): cls.append("upper")
    if any(c in "-_" for c in s): cls.append("-_")
    if any(c in "+/=" for c in s): cls.append("+/=")
    if any(c == "." for c in s): cls.append("dot")
    other = sorted({c for c in s if not (c.isalnum() or c in "-_+/=.")})
    if other: cls.append("other=" + "".join(other))
    return ",".join(cls) or "empty"


def try_b64url(s: str):
    t = s.replace("-", "+").replace("_", "/")
    t += "=" * (-len(t) % 4)
    try:
        raw = base64.b64decode(t, validate=True)
        return len(raw)
    except Exception:
        return None


def try_hex(s: str):
    try:
        return len(bytes.fromhex(s))
    except Exception:
        return None


def describe(name: str, value) -> None:
    if not isinstance(value, str):
        print(f"  {name}: (not a string: {type(value).__name__})")
        return
    print(f"  {name}:")
    print(f"    length        : {len(value)} chars")
    print(f"    char classes  : {charclasses(value)}")
    # JWTs and other compound tokens are dot-separated; report each segment.
    if "." in value:
        parts = value.split(".")
        print(f"    dot-segments  : {len(parts)} ({'.'.join(str(len(p)) for p in parts)} chars)")
        for i, p in enumerate(parts):
            b = try_b64url(p)
            note = f"b64url->{b}B" if b is not None else "not b64url"
            # a decoded JWT header/payload segment is JSON; say so without dumping it
            if b is not None and i < 2:
                try:
                    t = p.replace("-", "+").replace("_", "/"); t += "=" * (-len(t) % 4)
                    obj = json.loads(base64.b64decode(t))
                    note += f" json keys={sorted(obj.keys())}"
                except Exception:
                    pass
            print(f"      seg[{i}] {len(p):>4}c  {note}")
    else:
        b = try_b64url(value)
        h = try_hex(value)
        print(f"    base64url     : {'decodes to %d bytes' % b if b is not None else 'no'}")
        print(f"    hex           : {'decodes to %d bytes' % h if h is not None else 'no'}")


def main() -> int:
    if len(sys.argv) > 1:
        path = sys.argv[1]
    else:
        here = os.path.dirname(os.path.abspath(__file__))
        root = os.path.dirname(os.path.dirname(here))
        files = sorted(glob.glob(os.path.join(root, "captures", "*.secrets.json")))
        if not files:
            print("no *.secrets.json under captures/ — run a capture first", file=sys.stderr)
            return 1
        path = files[-1]

    print(f"secrets file : {os.path.basename(path)}")
    data = json.load(open(path, encoding="utf-8"))

    # The sidecar maps redaction-hash -> real value. Recover field names by
    # cross-referencing the redacted flow file that sits beside it.
    flow = path.replace(".secrets.json", ".jsonl")
    labels: dict[str, str] = {}
    if os.path.exists(flow):
        def walk(node):
            if isinstance(node, dict):
                if "__redacted" in node:
                    yield node["__redacted"], node
                else:
                    for v in node.values():
                        yield from walk(v)
            elif isinstance(node, list):
                for v in node:
                    yield from walk(v)
        # remember the JSON key each redaction hash appeared under
        def walk_keyed(node, key=None):
            if isinstance(node, dict):
                if "__redacted" in node and key:
                    labels.setdefault(node["__redacted"], key)
                else:
                    for k, v in node.items():
                        walk_keyed(v, k)
            elif isinstance(node, list):
                for v in node:
                    walk_keyed(v, key)
        for line in open(flow, encoding="utf-8"):
            line = line.strip()
            if line:
                walk_keyed(json.loads(line))

    interesting = ("devicetoken", "offlinecode", "cardnumber")
    shown = 0
    for h, value in data.items():
        label = labels.get(h, "").lower()
        if any(tok in label for tok in interesting):
            describe(labels.get(h, h[:12]), value)
            shown += 1
    if not shown:
        print("  (no deviceToken/offlineCode found by label; dumping shapes of all fields)")
        for h, value in data.items():
            describe(labels.get(h, h[:12]), value)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
