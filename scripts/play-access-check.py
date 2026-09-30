#!/usr/bin/env python3
"""Asks the Google Play Developer API whether the service account can reach
the app - the two things the console has to be told by hand before the
first upload can work: the API enabled in the Cloud project, and the account
invited to the app in Play Console. Says which one is missing.

    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-access-check.py

Reads $OM_SIGNING_DIR/play/service-account.json, opens an edit on the app
and discards it again; nothing is changed on Play. No dependencies beyond
Python and openssl.
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

PACKAGE = "app.openmultisport.android"
API = f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{PACKAGE}"


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=")


def access_token(sa):
    now = int(time.time())
    header = b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    claims = b64(json.dumps({
        "iss": sa["client_email"],
        "scope": "https://www.googleapis.com/auth/androidpublisher",
        "aud": sa["token_uri"], "iat": now, "exp": now + 600,
    }).encode())
    signing_input = header + b"." + claims
    with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as key:
        key.write(sa["private_key"])
    try:
        signature = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key.name],
            input=signing_input, capture_output=True, check=True,
        ).stdout
    finally:
        os.unlink(key.name)
    assertion = (signing_input + b"." + b64(signature)).decode()
    body = urllib.parse.urlencode({
        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": assertion,
    }).encode()
    return json.load(urllib.request.urlopen(urllib.request.Request(sa["token_uri"], data=body)))["access_token"]


def call(token, path, method="GET", data=None):
    request = urllib.request.Request(
        API + path, data=data, method=method,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request) as response:
        raw = response.read()
    return json.loads(raw) if raw else {}


def main():
    signing_dir = os.environ.get("OM_SIGNING_DIR")
    if not signing_dir:
        sys.exit("export OM_SIGNING_DIR to the directory that holds play/service-account.json")
    with open(os.path.join(os.path.expanduser(signing_dir), "play", "service-account.json")) as handle:
        sa = json.load(handle)
    print(f"service account: {sa['client_email']}")
    try:
        token = access_token(sa)
    except urllib.error.HTTPError as error:
        sys.exit(f"the key itself is refused: {error.code} {error.read().decode()[:300]}")
    print("key: valid")
    try:
        edit = call(token, "/edits", "POST", b"{}")
        tracks = call(token, f"/edits/{edit['id']}/tracks").get("tracks", [])
        call(token, f"/edits/{edit['id']}", "DELETE")
    except urllib.error.HTTPError as error:
        try:
            message = json.loads(error.read().decode())["error"]["message"]
        except Exception:
            message = "(no detail)"
        if "has not been used in project" in message or "is disabled" in message:
            sys.exit(f"the Google Play Android Developer API is off in the Cloud project - enable it:\n  {message}")
        if error.code in (401, 403):
            sys.exit(f"Play refuses this account ({error.code}): invite it in Play Console > Users and permissions with "
                     f"release access to {PACKAGE}, and check the app record exists.\n  {message}")
        if error.code == 404:
            sys.exit(f"no app record for {PACKAGE} - create the app in Play Console first.\n  {message}")
        sys.exit(f"HTTP {error.code}: {message}")
    print(f"play access: ok - {PACKAGE} is reachable")
    print("tracks:", ", ".join(t["track"] for t in tracks) or "none yet", "- a wear:internal entry means the Wear OS form factor is on")


if __name__ == "__main__":
    main()
