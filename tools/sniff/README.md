# Capture toolkit

Maps the MultiSport API from traffic on your own iPhone. The full walkthrough,
including what to tap and in which order, is in
[../../docs/SNIFFING.md](../../docs/SNIFFING.md) — this file is the reference
for the tools themselves.

| Tool | What it does |
|------|--------------|
| `setup.sh` | mitmproxy in a local venv, generates its CA |
| `capture.sh` | runs the proxy and prints the iPhone settings to enter |
| `mitm_addon.py` | the addon: host filtering, redaction, capture files |
| `rvi-capture.sh` | macOS: raw phone traffic over a Remote Virtual Interface |
| `analyze.py` | captures → endpoint inventory, OpenAPI, Kotlin constants |
| `replay.py` | re-issues a captured request to confirm how it behaves |

## Files a session produces

```
captures/
  session-20260831-120000.jsonl          redacted flows        (gitignored)
  session-20260831-120000.secrets.json   real values           (gitignored)
  session-20260831-120000.summary.json   hosts + failures      (gitignored)
```

## How redaction works

Sensitive header values and JSON fields are replaced in place by a descriptor:

```json
"code": { "__redacted": "9f2a1c4b7e08", "t": "str", "len": 6, "shape": "digits" }
```

You keep what you need for analysis — the value's length, its character class,
and a hash that is equal exactly when the underlying values are equal, so you
can tell that the token in this request is the one from that login response.
You do not keep the value. The real ones go to the `.secrets.json` sidecar,
which `replay.py` reads to rebuild a request faithfully, and which is
gitignored along with everything else in `captures/`.

The check-in code is deliberately on the redaction list. It is the value you
most want to understand and least want in a repository — and `shape` and `len`
already tell you it is, say, six digits, which is what the renderer needs.

`--raw` turns redaction off for a specific investigation. Delete the result
afterwards.

## Common invocations

```bash
# which hosts does the app use? (no bodies recorded at all)
./capture.sh --discover

# capture one host, on a non-default port
./capture.sh --hosts 'api\.example\.tld' --port 9090

# analyse every capture so far
python3 analyze.py

# analyse specific ones, writing elsewhere
python3 analyze.py ../../captures/session-2026*.jsonl --out /tmp/observed

# confirm an endpoint really requires its auth header
python3 replay.py --index 4 --drop-header Authorization

# does the code rotate? run twice, a minute apart
python3 replay.py --index 4
```

## Detecting certificate pinning

`capture.sh` prints a summary on exit. Connection failures concentrated on one
host, while Safari loads that host fine through the same proxy, means the app
is validating the certificate itself. `docs/SNIFFING.md` §7 covers what you can
still learn — the host list via `rvi-capture.sh`, and whether the pinning is
partial — without trying to defeat it.
