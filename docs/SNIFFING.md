# Mapping the MultiSport API from your own iPhone

The goal of this exercise is not "capture some traffic" — it is to answer a
specific list of questions (§6) that decide how the watch app can work. Read §6
first, then run the captures that answer it.

Everything here assumes you are using **your own device and your own account**,
to build a client for data that is already yours. Keep it to that: don't probe
endpoints that aren't part of normal app use, don't automate against the API at
a rate a person couldn't produce, and don't publish captures.

---

## 1. One-time setup (on the Mac)

```bash
./tools/sniff/setup.sh          # mitmproxy in a local venv + CA generation
```

Then put the phone behind the proxy:

```bash
./tools/sniff/capture.sh --discover
```

It prints the Mac's LAN IP and port. On the iPhone:

1. **Settings → Wi-Fi → ⓘ** next to your network → **Configure Proxy → Manual**
2. Server = the printed IP, Port = `8080`, Authentication off.
3. Open Safari → `http://mitm.it` → download the **iOS** profile.
4. **Settings → General → VPN & Device Management** → install the profile.
5. **Settings → General → About → Certificate Trust Settings** → enable full
   trust for `mitmproxy`.

Step 5 is the one everyone forgets; without it every HTTPS request fails.

Mac and iPhone must be on the same network, and the Mac's firewall must allow
incoming connections on the port.

---

## 2. Discovery run — which hosts does the app use?

Keep `--discover` running (it records hostnames only, no bodies), open the
MultiSport app, and tap through: log in, open the card, open history. Then
`Ctrl-C`. The summary lists every host with a hit count:

```
hosts seen     : 12
    * 143  api.example-host.tld
      27  cdn.example-host.tld
       9  firebaseinstallations.googleapis.com
```

Hosts marked `*` matched the default filter. Pick out the API host(s) — ignore
analytics, crash reporting and Firebase. Everything is also written to
`captures/session-*.summary.json`.

---

## 3. Capture run

Now record real flows, narrowed to the hosts you found:

```bash
./tools/sniff/capture.sh --hosts 'api\.example-host\.tld'
```

Captures are **redacted by default**: tokens, codes and personal fields are
replaced by a descriptor holding the value's length, character shape and a
short hash — enough to see that two values are equal, or that a code is "6
digits", without the value itself ever landing on disk in the clear. The real
values go to `captures/session-*.secrets.json`, which is gitignored and which
`replay.py` reads back when you need to re-send a request.

`--raw` disables redaction. It exists for the moment you genuinely need to see a
payload byte-for-byte; never commit the result.

---

## 4. The tap sequence that actually answers the questions

Run this whole sequence in one capture session. Each step exists to answer a
question in §6.

| # | Do this on the phone | What it tells you |
|---|----------------------|-------------------|
| 1 | Force-quit the app, reopen, log in | login endpoint, token shape, token lifetime |
| 2 | Open the check-in / card screen | the endpoint that issues the code, and its symbology |
| 3 | **Stay on the card screen for 3 minutes** | is the code static, or does it rotate — and on what period |
| 4 | Lock the phone 1 min, unlock, back to the card | does it re-fetch on foreground, or reuse a cached code |
| 5 | Turn on **Airplane Mode**, open the card screen | **the key one** — does the code still render offline? |
| 6 | Airplane Mode off, open visit history, scroll to page 2 | history endpoint + pagination |
| 7 | Look at the monthly usage / limit display | whether limits are their own endpoint or part of the profile |
| 8 | Leave the app backgrounded 15 min, then foreground | refresh cadence and whether the token auto-renews |
| 9 | If you're at a gym: actually check in | what a *used* code looks like versus an unused one |

Step 5 decides the entire watch architecture. If the code renders in Airplane
Mode, the phone holds everything needed to produce it, so the watch can be sent
that material and work standalone. If it does not, the watch must receive a
freshly-issued code from the phone, and "phone unreachable" becomes a state the
watch UI has to handle.

---

## 5. Analyse and verify

```bash
python3 tools/sniff/analyze.py
```

Writes to `api/observed/`:

- `inventory.md` — one row per endpoint: calls, statuses, whether an auth header
  was present, median latency, plus inferred request/response schemas
- `openapi.json` (and `.yaml` if PyYAML is installed) — an OpenAPI 3.1 draft
- `endpoints.kt.txt` — path constants ready to paste into
  `MultisportEndpoints.kt`

Then confirm behaviour by re-sending captured calls:

```bash
python3 tools/sniff/replay.py --list
python3 tools/sniff/replay.py --index 4 --dry-run              # equivalent curl
python3 tools/sniff/replay.py --index 4                        # send it
python3 tools/sniff/replay.py --index 4 --drop-header Authorization
```

Two calls a minute apart to the code endpoint tell you whether the code rotates.
Dropping the `Authorization` header tells you whether it is really enforced.

Record what you learn in `docs/API-NOTES.md` — that file is the contract the
Kotlin provider is written against.

---

## 6. The questions the capture must answer

Copy these into `docs/API-NOTES.md` and fill them in.

**Authentication**
- [ ] Login endpoint, request shape, and response token shape (JWT? opaque?)
- [ ] Token lifetime; is there a refresh token, and what renews it?
- [ ] Is a device id / installation id required, and is it bound to the token?
- [ ] What does an expired token return (401 with a body? 403?)

**Check-in code — this drives the watch design**
- [ ] Which endpoint issues it, and what does the payload contain?
- [ ] **Static, rotating, or one-shot?** (step 3 + two replays a minute apart)
- [ ] If rotating: what period, and is it derivable from a seed the phone holds
      (a TOTP-style secret) or only issuable by the server?
- [ ] Symbology: QR, Code 128, PDF417, Aztec, EAN-13?
- [ ] Does it render in Airplane Mode (step 5)?
- [ ] Does the code change after an actual check-in (step 9)?

**History and limits**
- [ ] Visits endpoint, pagination style, page size
- [ ] Fields per visit: facility, timestamp, status, service type
- [ ] Are monthly usage and limits separate, or embedded in the profile?

**Operational**
- [ ] Required headers (User-Agent, app version, locale) — does the API reject
      requests without them?
- [ ] Rate limits or throttling responses
- [ ] Does the app pin its certificate? (see below)

---

## 7. When the app pins its certificate

If the app shows network errors while everything else on the phone works, and
the capture summary lists connection failures:

```
connections that failed (candidate certificate pinning):
      14  api.example-host.tld
```

then the app validates the server certificate itself and rejects mitmproxy's.
Sanity-check first — Safari loading `https://api.example-host.tld` through the
same proxy proves the CA is trusted and the problem is the app.

Your options, in order of how much trouble they are:

1. **Confirm the host list anyway.** `./tools/sniff/rvi-capture.sh` captures the
   phone's traffic over a Remote Virtual Interface (Xcode command line tools,
   phone plugged in). You get hosts and TLS SNI but no payloads — enough to know
   what you're up against.
2. **Check whether pinning is partial.** Apps commonly pin the main API but not
   the CDN, config or auth host. The discovery run tells you which hosts still
   come through.
3. **An older app version.** Pinning often arrives in a specific release.
4. **A jailbroken device** with SSL Kill Switch or a Frida hook. This is the
   usual route for a device you own, and it is also the most invasive — a
   dedicated test device rather than your daily phone.

Do not ship a workaround for pinning into the app itself. Pinning is the
server's stance about who may talk to it; the point of capturing is to
understand the protocol, not to defeat a control on someone else's service.

---

## 8. Safety rules

- Captures never get committed. `captures/` is gitignored, and so is
  `*.secrets.json`. Check with `git status` before every commit.
- Turn the iPhone proxy **off** when you're done — with it on and mitmproxy
  stopped, the phone has no working network.
- Redaction is on by default. Keep it that way except for a specific
  investigation, and delete raw captures afterwards.
- Only your own account and your own data.
