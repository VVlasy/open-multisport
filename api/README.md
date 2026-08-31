# api/

`api/observed/` is where `tools/sniff/analyze.py` writes what it reconstructed
from captured traffic:

| File | Contents |
|------|----------|
| `inventory.md` | one row per endpoint - calls, statuses, auth, latency, inferred schemas |
| `openapi.json` | OpenAPI 3.1 draft (`.yaml` too, if PyYAML is installed) |
| `endpoints.kt.txt` | path constants to paste into `MultisportEndpoints.kt` |

The directory is gitignored. Generated output is derived from your own account's
traffic and, even redacted, describes an interface that is not yours to publish.
Keep the conclusions in `docs/API-NOTES.md` instead - that file is meant to be
committed, and it is what `MultisportProvider` is written against.
