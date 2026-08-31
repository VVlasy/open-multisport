"""mitmproxy addon for mapping the MultiSport mobile API.

Two modes:

  discovery  - record only which hosts the phone talks to (no bodies at all).
               Use this first, to find out which domains the app actually uses.
  capture    - record full request/response pairs for hosts matching --set
               om_hosts=<regex>, with secrets redacted.

Redaction keeps analysis useful: a secret is replaced by a descriptor holding
its length, character shape and a truncated SHA-256, so you can still tell
"this is the same token as the one from the login response" and "this code is
16 hex chars" without the value ever landing in the repo. Real values go to a
gitignored sidecar (<session>.secrets.json) that replay.py reads.

Usage:
  mitmdump -s tools/sniff/mitm_addon.py --set om_mode=discovery
  mitmdump -s tools/sniff/mitm_addon.py --set om_hosts='(benefitsystems|multisport)'
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import string
import time
from collections import Counter
from pathlib import Path
from typing import Any

from mitmproxy import ctx, http

# Header names whose values never get written in the clear.
SENSITIVE_HEADERS = {
    "authorization",
    "proxy-authorization",
    "cookie",
    "set-cookie",
    "x-api-key",
    "x-auth-token",
    "x-access-token",
    "x-session-id",
    "x-csrf-token",
    "x-device-id",
    "x-installation-id",
}

# JSON keys (matched case-insensitively, as substrings) whose values are secret
# or personal. The check-in code itself is deliberately in here: it is the one
# value we most want to understand and least want to commit.
SENSITIVE_KEY_PATTERNS = (
    "password",
    "passwd",
    "token",
    "secret",
    "authorization",
    "cookie",
    "apikey",
    "api_key",
    "signature",
    "otp",
    "pin",
    "seed",
    "qr",
    "barcode",
    "code",
    "cardnumber",
    "card_number",
    "cardno",
    "pesel",
    "ssn",
    "email",
    # The OAuth password grant sends the account address as "username", which
    # matched none of the patterns above and landed in a capture in the clear.
    "username",
    "user_name",
    "login",
    "phone",
    "msisdn",
    "firstname",
    "lastname",
    "first_name",
    "last_name",
    "birth",
    "avatar",
    "photo",
    "latitude",
    "longitude",
)

MAX_BODY_BYTES = 256 * 1024


def _shape(value: str) -> str:
    """Coarse character class of a secret - enough to guess its encoding."""
    if not value:
        return "empty"
    if re.fullmatch(r"[0-9]+", value):
        return "digits"
    if re.fullmatch(r"[0-9a-f]+", value, re.I):
        return "hex"
    if re.fullmatch(r"[A-Za-z0-9_-]+={0,2}", value) and len(value) % 4 in (0, 2, 3):
        return "base64url"
    if value.count(".") == 2 and value.startswith("ey"):
        return "jwt"
    if re.fullmatch(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", value, re.I):
        return "uuid"
    if all(c in string.printable for c in value):
        return "text"
    return "binary"


class Sniffer:
    def __init__(self) -> None:
        self.session_id = time.strftime("%Y%m%d-%H%M%S")
        self.out_dir = Path("captures")
        self.flow_path: Path | None = None
        self.secrets_path: Path | None = None
        self.secrets: dict[str, str] = {}
        self.hosts: Counter[str] = Counter()
        self.tls_failures: Counter[str] = Counter()
        self.recorded = 0
        self._host_re: re.Pattern[str] | None = None

    # ---------------------------------------------------------------- options
    def load(self, loader) -> None:
        loader.add_option(
            "om_mode", str, "capture",
            "discovery = hosts only, capture = full flows for matching hosts.",
        )
        loader.add_option(
            "om_hosts", str, r"(benefitsystems|multisport|kartamultisport)",
            "Case-insensitive regex matched against the request host.",
        )
        loader.add_option(
            "om_out", str, "captures",
            "Directory for capture files.",
        )
        loader.add_option(
            "om_raw", bool, False,
            "Write unredacted bodies. Never commit the result.",
        )

    def running(self) -> None:
        self.out_dir = Path(ctx.options.om_out)
        self.out_dir.mkdir(parents=True, exist_ok=True)
        self.flow_path = self.out_dir / f"session-{self.session_id}.jsonl"
        self.secrets_path = self.out_dir / f"session-{self.session_id}.secrets.json"
        self._host_re = re.compile(ctx.options.om_hosts, re.I)
        ctx.log.info(
            f"[open-multisport] mode={ctx.options.om_mode} "
            f"hosts=/{ctx.options.om_hosts}/ raw={ctx.options.om_raw} -> {self.flow_path}"
        )
        if ctx.options.om_raw:
            ctx.log.warn("[open-multisport] RAW MODE: bodies are stored unredacted.")

    # ------------------------------------------------------------- redaction
    def _stash(self, value: str, kind: str = "str") -> dict[str, Any]:
        digest = hashlib.sha256(value.encode("utf-8", "replace")).hexdigest()
        ref = digest[:12]
        self.secrets[ref] = value
        # "t" records the original JSON type so replay.py can restore it exactly.
        return {"__redacted": ref, "t": kind, "len": len(value), "shape": _shape(value)}

    def _redact_value(self, value: Any) -> Any:
        if ctx.options.om_raw:
            return value
        if isinstance(value, str):
            return self._stash(value)
        if value is None or isinstance(value, bool):
            return value
        if isinstance(value, (int, float)):
            return self._stash(json.dumps(value), "num")
        return self._stash(json.dumps(value, ensure_ascii=False), "json")

    def _redact_json(self, node: Any) -> Any:
        if isinstance(node, dict):
            out = {}
            for key, value in node.items():
                low = str(key).lower()
                if any(p in low for p in SENSITIVE_KEY_PATTERNS):
                    out[key] = self._redact_value(value)
                else:
                    out[key] = self._redact_json(value)
            return out
        if isinstance(node, list):
            return [self._redact_json(item) for item in node]
        return node

    def _headers(self, headers) -> dict[str, Any]:
        out: dict[str, Any] = {}
        for key, value in headers.items(multi=True):
            if key.lower() in SENSITIVE_HEADERS and not ctx.options.om_raw:
                out[key] = self._stash(value)
            else:
                out[key] = value
        return out

    def _body(self, message) -> dict[str, Any]:
        raw = message.raw_content or b""
        info: dict[str, Any] = {"bytes": len(raw)}
        if not raw:
            return info
        content_type = message.headers.get("content-type", "")
        info["content_type"] = content_type
        if len(raw) > MAX_BODY_BYTES:
            info["truncated"] = True
            return info
        text = message.get_text(strict=False)
        if text is None:
            info["encoding"] = "binary"
            info["sha256_8"] = hashlib.sha256(raw).hexdigest()[:8]
            return info
        if "json" in content_type or text.lstrip()[:1] in ("{", "["):
            try:
                info["json"] = self._redact_json(json.loads(text))
                return info
            except (ValueError, TypeError):
                pass
        if "x-www-form-urlencoded" in content_type:
            from urllib.parse import parse_qsl

            info["form"] = self._redact_json(dict(parse_qsl(text)))
            return info
        info["text"] = text if ctx.options.om_raw else self._stash(text)
        return info

    def _query(self, request) -> dict[str, Any]:
        return self._redact_json({k: v for k, v in request.query.items(multi=True)})

    # ----------------------------------------------------------------- hooks
    def response(self, flow: http.HTTPFlow) -> None:
        host = flow.request.pretty_host
        self.hosts[host] += 1
        if ctx.options.om_mode == "discovery":
            return
        if not (self._host_re and self._host_re.search(host)):
            return

        record = {
            "session": self.session_id,
            "started_at": round(flow.request.timestamp_start or 0, 3),
            "duration_ms": round(
                ((flow.response.timestamp_end or 0) - (flow.request.timestamp_start or 0)) * 1000, 1
            ),
            "request": {
                "method": flow.request.method,
                "scheme": flow.request.scheme,
                "host": host,
                "path": flow.request.path.split("?", 1)[0],
                "query": self._query(flow.request),
                "http_version": flow.request.http_version,
                "headers": self._headers(flow.request.headers),
                "body": self._body(flow.request),
            },
            "response": {
                "status": flow.response.status_code,
                "reason": flow.response.reason,
                "headers": self._headers(flow.response.headers),
                "body": self._body(flow.response),
            },
        }
        assert self.flow_path is not None
        with self.flow_path.open("a", encoding="utf-8") as handle:
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")
        self.recorded += 1
        ctx.log.info(
            f"[open-multisport] {flow.response.status_code} "
            f"{flow.request.method} {host}{record['request']['path']}"
        )

    def error(self, flow: http.HTTPFlow) -> None:
        if isinstance(flow, http.HTTPFlow) and flow.request:
            self.tls_failures[flow.request.pretty_host] += 1

    def tls_failed_client(self, data) -> None:
        host = getattr(getattr(data, "context", None), "server", None)
        name = getattr(host, "address", ("unknown", 0))
        self.tls_failures[str(name[0] if isinstance(name, tuple) else name)] += 1

    def done(self) -> None:
        if self.secrets and self.secrets_path:
            self.secrets_path.write_text(
                json.dumps(self.secrets, ensure_ascii=False, indent=2), encoding="utf-8"
            )
        summary = {
            "session": self.session_id,
            "recorded_flows": self.recorded,
            "hosts_seen": dict(self.hosts.most_common()),
            "connection_failures": dict(self.tls_failures.most_common()),
        }
        (self.out_dir / f"session-{self.session_id}.summary.json").write_text(
            json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8"
        )
        print("\n=== open-multisport capture summary ===")
        print(f"flows recorded : {self.recorded} -> {self.flow_path}")
        print(f"hosts seen     : {len(self.hosts)}")
        for host, count in self.hosts.most_common(25):
            marker = "*" if self._host_re and self._host_re.search(host) else " "
            print(f"  {marker} {count:5d}  {host}")
        if self.tls_failures:
            print("\nconnections that failed (candidate certificate pinning):")
            for host, count in self.tls_failures.most_common(15):
                print(f"    {count:5d}  {host}")
            print("  -> see docs/SNIFFING.md, section 'When the app pins its certificate'")
        if self.secrets:
            print(f"\nsecrets sidecar: {self.secrets_path} (gitignored, needed by replay.py)")


addons = [Sniffer()]
