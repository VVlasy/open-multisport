#!/usr/bin/env python3
"""Decode the rotating check-in QR from photos of the phone screen.

The app blanks the QR on a screenshot, so these are expected to be photos taken
with a second camera. Give the files in time order; add a --time per image (or
name the files so they sort by capture time) and the tool tabulates
(timestamp, payload) pairs — the raw material for cracking the rotation.

    python tools/sniff/decode_qr.py shot1.jpg shot2.jpg shot3.jpg
    python tools/sniff/decode_qr.py --times 21:24:03,21:24:08 a.jpg b.jpg

It prints each decoded payload in full. That payload is the live check-in token;
treat the output like a secret and don't commit it.
"""
from __future__ import annotations

import argparse
import base64
import json
import sys

import cv2
import numpy as np

try:
    from pyzbar import pyzbar
    HAVE_ZBAR = True
except Exception:
    HAVE_ZBAR = False


def _variants(img):
    """Yield progressively harder-to-read renderings for a stubborn photo."""
    yield img
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY) if img.ndim == 3 else img
    yield gray
    for scale in (2.0, 0.5, 3.0):
        h, w = gray.shape[:2]
        yield cv2.resize(gray, (int(w * scale), int(h * scale)), interpolation=cv2.INTER_CUBIC)
    yield cv2.threshold(gray, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)[1]
    yield cv2.adaptiveThreshold(gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
                                cv2.THRESH_BINARY, 31, 5)


def decode(path: str) -> list[str]:
    img = cv2.imread(path)
    if img is None:
        # imread fails on some paths/encodings; fall back through numpy
        data = np.fromfile(path, dtype=np.uint8)
        img = cv2.imdecode(data, cv2.IMREAD_COLOR)
    if img is None:
        print(f"  !! could not read {path}", file=sys.stderr)
        return []

    found: list[str] = []
    if HAVE_ZBAR:
        for v in _variants(img):
            for sym in pyzbar.decode(v):
                s = sym.data.decode("utf-8", "replace")
                if s not in found:
                    found.append(s)
            if found:
                break
    if not found:
        det = cv2.QRCodeDetector()
        for v in _variants(img):
            try:
                ok, decoded, _, _ = det.detectAndDecodeMulti(v)
            except cv2.error:
                ok, decoded = False, []
            if ok:
                for s in decoded:
                    if s and s not in found:
                        found.append(s)
            if found:
                break
    return found


def analyse(payload: str) -> str:
    """Best-effort structural read of a decoded payload — no crypto claims."""
    notes = []
    if payload.startswith(("http://", "https://")):
        notes.append("URL")
        if "?" in payload:
            q = payload.split("?", 1)[1]
            notes.append("params=" + ",".join(p.split("=")[0] for p in q.split("&")))
    elif payload.startswith("{") and payload.endswith("}"):
        try:
            notes.append("JSON keys=" + ",".join(sorted(json.loads(payload))))
        except Exception:
            notes.append("brace-wrapped, not valid JSON")
    else:
        for sep in ("|", ":", ".", ";", ","):
            if sep in payload:
                parts = payload.split(sep)
                notes.append(f"split '{sep}' -> {len(parts)} parts ({','.join(str(len(p)) for p in parts)}c)")
                break
        if payload.isdigit():
            notes.append(f"all digits, {len(payload)} long")
    return "; ".join(notes) or "opaque"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("images", nargs="+")
    ap.add_argument("--times", default="", help="comma-separated clock times, one per image")
    args = ap.parse_args()

    times = [t.strip() for t in args.times.split(",")] if args.times else []
    rows = []
    for i, path in enumerate(args.images):
        payloads = decode(path)
        clock = times[i] if i < len(times) else ""
        print("=" * 72)
        print(f"[{i}] {path}" + (f"   t={clock}" if clock else ""))
        if not payloads:
            print("  (no QR decoded — try a sharper, straight-on, well-lit photo)")
            continue
        for p in payloads:
            print(f"  payload ({len(p)} chars): {p}")
            print(f"  structure : {analyse(p)}")
            rows.append((clock, p))

    if len(rows) >= 2:
        print("\n" + "=" * 72)
        print("pairs for cracking (time -> payload):")
        for clock, p in rows:
            print(f"  {clock or '?':10s}  {p}")
        distinct = len({p for _, p in rows})
        print(f"\n{len(rows)} reads, {distinct} distinct payloads "
              f"-> {'ROTATES' if distinct > 1 else 'identical across these shots'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
