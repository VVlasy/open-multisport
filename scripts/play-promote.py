#!/usr/bin/env python3
"""Promotes the build on Play's internal tracks to production - phone and
watch - exactly as tested, with the release notes from
fastlane/metadata/android/whatsnew/. No rebuild: the version codes on
`internal` and `wear:internal` are written to `production` and
`wear:production`.

    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-promote.py            # shows the plan
    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-promote.py --go       # does it
    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-promote.py --go --rollout 0.2   # staged, to a fifth of users

Production wants its countries chosen in the console first (Production >
Countries / regions); the API can read that but not set it, and the script
refuses to promote to a track with none. A first production release then
goes through Google's review before it is live.
"""
import json
import os
import sys
import urllib.error
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
check = __import__("play-access-check")

ROOT = Path(__file__).resolve().parent.parent
WHATSNEW = ROOT / "fastlane" / "metadata" / "android" / "whatsnew"
PAIRS = (("internal", "production"), ("wear:internal", "wear:production"))


def release_notes():
    notes = []
    for path in sorted(WHATSNEW.glob("whatsnew-*")):
        notes.append({"language": path.name.removeprefix("whatsnew-"), "text": path.read_text().strip()})
    return notes


def main(argv):
    go = "--go" in argv
    rollout = None
    if "--rollout" in argv:
        rollout = float(argv[argv.index("--rollout") + 1])
        if not 0 < rollout < 1:
            sys.exit("--rollout wants a fraction strictly between 0 and 1")

    signing_dir = os.environ.get("OM_SIGNING_DIR") or sys.exit("export OM_SIGNING_DIR")
    with open(os.path.join(os.path.expanduser(signing_dir), "play", "service-account.json")) as handle:
        sa = json.load(handle)
    token = check.access_token(sa)
    edit = check.call(token, "/edits", "POST", b"{}")["id"]

    tracks = {t["track"]: t for t in check.call(token, f"/edits/{edit}/tracks").get("tracks", [])}
    notes = release_notes()
    plan = []
    for source, target in PAIRS:
        releases = tracks.get(source, {}).get("releases", [])
        live = [r for r in releases if r.get("status") == "completed"]
        if not live:
            sys.exit(f"{source}: no completed release to promote")
        codes = live[-1]["versionCodes"]
        countries = check.call(token, f"/edits/{edit}/countryAvailability/{target}")
        if not countries.get("countries") and not countries.get("restOfWorld") and not countries.get("syncWithProduction"):
            sys.exit(f"{target}: no countries selected - choose them in Play Console (Production > Countries / regions) first")
        plan.append((target, codes, live[-1].get("name", "")))
        print(f"{source} -> {target}: version code(s) {', '.join(codes)} ({live[-1].get('name', '')}), "
              f"{len(countries.get('countries', []))} countries" + (", rest of world" if countries.get("restOfWorld") else "")
              + (", synced with production" if countries.get("syncWithProduction") else ""))
    print(f"release notes: {', '.join(n['language'] for n in notes)}")
    print("status: " + (f"inProgress, {rollout:.0%} of users" if rollout else "completed, everyone"))

    if not go:
        check.call(token, f"/edits/{edit}", "DELETE")
        print("plan only - add --go to promote")
        return
    def write(status):
        for target, codes, name in plan:
            release = {"name": name, "versionCodes": codes, "releaseNotes": notes, "status": status}
            if status == "inProgress":
                release["userFraction"] = rollout
            check.call(token, f"/edits/{edit}/tracks/{target}", "PUT", json.dumps({"track": target, "releases": [release]}).encode())
        check.call(token, f"/edits/{edit}:commit", "POST", b"")

    def refusal(error):
        body = error.read().decode()
        try:
            return json.loads(body)["error"]["message"]
        except Exception:
            return body

    status = "inProgress" if rollout else "completed"
    try:
        write(status)
    except urllib.error.HTTPError as error:
        message = refusal(error)
        # An app that has never been in production is a "draft app" to Play,
        # and its first production release can only be created as a draft;
        # the console does the final review and rollout of that one.
        if "draft app" not in message:
            sys.exit(f"Play refused ({error.code}): {message}")
        print(f"Play: {message}")
        edit = check.call(token, "/edits", "POST", b"{}")["id"]
        try:
            write("draft")
        except urllib.error.HTTPError as again:
            sys.exit(f"Play refused the draft too ({again.code}): {refusal(again)}")
        print(f"committed edit {edit}: DRAFT production releases created on both form factors.")
        print("Finish in Play Console: Production > the draft release > Review release > Start rollout,")
        print("and the same under the Wear OS form factor. Later releases can be completed from here.")
        return
    print(f"committed edit {edit}: production releases created on both form factors")


if __name__ == "__main__":
    main(sys.argv[1:])
