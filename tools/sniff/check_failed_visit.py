#!/usr/bin/env python3
"""Log in with your own captured credentials and call GetFailedVisitError.

Run this yourself. It re-authenticates with the MultiSport credentials you
sniffed from your own account (captures/*.secrets.json), then posts the single
entry-related endpoint the API exposes:

    POST /api/v2/{cc}/{lang}/Notification/GetFailedVisitError

That endpoint normally answers 204 (nothing). A body only appears when you have a
recent *failed* check-in - e.g. a second tap at the same facility on the same
day. So an empty result here is expected and correct; to see a real payload,
run it shortly after a rejected entry.

    python tools/sniff/check_failed_visit.py

Nothing is written to disk; the fresh token lives only in memory for the two
calls. Reads from the newest capture session unless --session is given.
"""
from __future__ import annotations

import argparse
import glob
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import replay  # noqa: E402  (reuse load_session / build_request / rehydration)


def send(method: str, url: str, headers: dict[str, str], body: bytes | None, timeout: float = 30.0):
    req = urllib.request.Request(url=url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()
    except urllib.error.URLError as exc:
        print(f"request failed: {exc.reason}", file=sys.stderr)
        raise SystemExit(4)


def find_flow(flows, method: str, needle: str, status: int | None = None) -> int | None:
    for index, flow in enumerate(flows):
        request = flow["request"]
        if request["method"] != method or needle not in request["path"]:
            continue
        if status is not None and flow.get("response", {}).get("status") != status:
            continue
        return index
    return None


def newest_session_with_secrets() -> Path | None:
    """The most recent capture that has a (non-empty) secrets sidecar - the
    login can only be replayed where the password was actually recorded."""
    for jsonl in sorted(glob.glob("captures/*.jsonl"), reverse=True):
        sidecar = Path(jsonl[: -len(".jsonl")] + ".secrets.json")
        if sidecar.exists() and sidecar.stat().st_size > 2:
            return Path(jsonl)
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--session", help="capture .jsonl (default: newest in ./captures)")
    args = parser.parse_args()

    if args.session:
        path = Path(args.session)
    else:
        path = newest_session_with_secrets()
        if path is None:
            print("no capture session with a secrets sidecar in ./captures", file=sys.stderr)
            return 1

    flows, secrets = replay.load_session(path)
    print(f"session: {path} ({len(flows)} flows)\n", file=sys.stderr)

    # 1. Re-login (replays a *successful* captured password grant -> a fresh
    #    token; a session may also hold a failed 400 attempt, which we skip).
    token_index = find_flow(flows, "POST", "/connect/token", status=200)
    if token_index is None:
        token_index = find_flow(flows, "POST", "/connect/token")
    if token_index is None:
        print("no /connect/token flow in this session", file=sys.stderr)
        return 2
    method, url, headers, body = replay.build_request(flows[token_index], secrets, [], [])
    status, payload = send(method, url, headers, body)
    print(f"login  -> HTTP {status}")
    if status != 200:
        print(payload.decode("utf-8", "replace")[:400], file=sys.stderr)
        return 3
    token = json.loads(payload).get("access_token")
    if not token:
        print("login response carried no access_token", file=sys.stderr)
        return 3
    print("       got a fresh access token\n")

    # 2. Call GetFailedVisitError with the fresh token.
    visit_index = find_flow(flows, "POST", "GetFailedVisitError")
    if visit_index is None:
        print("no GetFailedVisitError flow in this session", file=sys.stderr)
        return 2
    method, url, headers, body = replay.build_request(
        flows[visit_index], secrets, [f"Authorization: Bearer {token}"], []
    )
    status, payload = send(method, url, headers, body)
    print(f"GetFailedVisitError -> HTTP {status}  {url}")
    text = payload.decode("utf-8", "replace").strip()
    if not text:
        print("(empty body - no failed visit right now; this is the normal answer)")
    else:
        try:
            print(json.dumps(json.loads(text), indent=2, ensure_ascii=False))
        except ValueError:
            print(text[:4000])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
