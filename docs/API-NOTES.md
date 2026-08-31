# API notes

Living record of what the MultiSport API actually does. `MultisportProvider` is
written against this file; when they disagree, this file is right and the code
needs fixing.

Fill it in from a capture session - see [SNIFFING.md](SNIFFING.md). Until then
every row below is a question, not an answer.

---

## Hosts

| Host | Role | Pinned? |
|------|------|---------|
| _(discovery run)_ | | |

## Authentication

- **Login endpoint:** `TBD`
- **Request shape:** `TBD` (JSON body? form? OAuth password grant?)
- **Token type:** `TBD` (JWT / opaque)
- **Token lifetime:** `TBD`
- **Refresh:** `TBD` (endpoint, and where the refresh token goes)
- **Device binding:** `TBD` (is a device id required, is the token bound to it?)
- **Expired-token response:** `TBD` (status + body)

## Check-in code

The answers here decide the watch architecture - see [WATCH.md](WATCH.md).

- **Endpoint:** `TBD`
- **Payload fields:** `TBD`
- **Shape:** `TBD` — static / rotating / server-issued
- **If rotating:** period `TBD`, digits `TBD`, algorithm `TBD`, seed delivered? `TBD`
- **Symbology:** `TBD` — QR / Code 128 / PDF417 / Aztec / EAN-13
- **Renders in Airplane Mode:** `TBD` ← capture step 5
- **Changes after a real check-in:** `TBD` ← capture step 9

## History and limits

- **Visits endpoint:** `TBD`
- **Pagination:** `TBD` (parameter names, page size, 0- or 1-based)
- **Visit fields:** `TBD`
- **Timestamp format:** `TBD` (epoch millis or ISO-8601 - `MultisportProvider`
  currently assumes millis and has a `TODO(sniff)` where it parses)
- **Usage/limits:** `TBD` (own endpoint, or embedded in the profile?)

## Request shaping

- **Required headers:** `TBD` (does the API reject an unexpected User-Agent?)
- **App version header:** `TBD`
- **Locale handling:** `TBD`
- **Rate limits:** `TBD`

---

## Change log

Record what changed when the API moves under you - that is the cost of building
on an undocumented interface, and having the history makes the next break
faster to diagnose.

| Date | What changed | How it was noticed |
|------|--------------|--------------------|
| | | |
