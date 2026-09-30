#!/usr/bin/env python3
"""Pushes the Google Play store listing - texts and images, per language -
from fastlane/metadata/android/ with the service account, so the console is
only for the forms that have no API.

    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-listing.py            # everything
    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-listing.py --dry-run  # say what would go
    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-listing.py --texts    # no images
    OM_SIGNING_DIR=~/.om-signing python3 scripts/play-listing.py en-US cs-CZ

Texts live in the repo, in the layout fastlane's `supply` reads:

    fastlane/metadata/android/<locale>/title.txt              (30)
    fastlane/metadata/android/<locale>/short_description.txt  (80)
    fastlane/metadata/android/<locale>/full_description.txt   (4000)

Images are not committed; they are the captures under build/store, as the
screenshot scripts and scripts/store-cover.py leave them:

    build/store/play/icon-512.png                 -> icon
    build/store/play/feature-<lang>.png           -> featureGraphic
    build/store/android/<lang>/*.png              -> phoneScreenshots (card first)
    build/store/wear/<lang>/*.png                 -> wearScreenshots (code, then face)

Images of a type are replaced as a set: what is captured is what the listing
shows afterwards. Nothing is published by this - a listing edit on an app
with a live release goes live when committed, so look at --dry-run first; on
an app that is not yet published it only fills the console in.
"""
import json
import mimetypes
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
check = __import__("play-access-check")

ROOT = Path(__file__).resolve().parent.parent
META = ROOT / "fastlane" / "metadata" / "android"
PACKAGE = "app.openmultisport.android"
API = f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{PACKAGE}"
UPLOAD = f"https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/{PACKAGE}"
STORE = ROOT / "build" / "store"
LIMITS = {"title": 30, "short_description": 80, "full_description": 4000}
# Play locale -> the language folder the capture scripts write.
LANG = {"en-US": "en", "cs-CZ": "cs", "sk": "sk", "bg": "bg", "hr": "hr", "tr-TR": "tr"}
# Phone screenshots in listing order: the card is the one that sells it.
PHONE_ORDER = ["card.png", "card-on-watch.png", "alerts.png", "settings.png"]
WEAR_ORDER = ["card.png", "face.png"]


class EditLost(Exception):
    """Play deleted the edit under us: a commit on any other edit - the
    upload workflow's, say - discards every open one."""


def call(token, url, method="GET", data=None, content_type="application/json"):
    request = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": f"Bearer {token}", "Content-Type": content_type,
    })
    # Play answers the odd call with a 503; that is theirs, not ours, and a
    # few seconds later the same call goes through.
    for attempt in range(4):
        try:
            with urllib.request.urlopen(request) as response:
                raw = response.read()
            return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as error:
            body = error.read().decode()
            try:
                body = json.loads(body)["error"]["message"]
            except Exception:
                pass
            if "has been deleted" in body:
                raise EditLost(body)
            if error.code >= 500 and attempt < 3:
                time.sleep(3 * (attempt + 1))
                continue
            sys.exit(f"{method} {url.replace(API, '').replace(UPLOAD, '')}: HTTP {error.code} - {body}")


def read_text(locale, name):
    path = META / locale / f"{name}.txt"
    text = path.read_text().strip()
    if len(text) > LIMITS[name]:
        sys.exit(f"{path}: {len(text)} characters, Play allows {LIMITS[name]}")
    return text


def images_for(locale):
    """(imageType, [paths]) from the captures under build/store for this locale."""
    lang = LANG.get(locale)
    if lang is None:
        sys.exit(f"{locale}: no capture language mapped for it")
    found = []
    icon = STORE / "play" / "icon-512.png"
    if icon.exists():
        found.append(("icon", [icon]))
    feature = STORE / "play" / f"feature-{lang}.png"
    if feature.exists():
        found.append(("featureGraphic", [feature]))
    for image_type, folder, order in (("phoneScreenshots", STORE / "android" / lang, PHONE_ORDER), ("wearScreenshots", STORE / "wear" / lang, WEAR_ORDER)):
        if folder.is_dir():
            files = [folder / name for name in order if (folder / name).exists()]
            if files:
                found.append((image_type, files))
    return found


def main(argv):
    dry = "--dry-run" in argv
    texts_only = "--texts" in argv
    locales = [a for a in argv if not a.startswith("--")] or sorted(p.name for p in META.iterdir() if p.is_dir() and p.name != "whatsnew")
    if not locales:
        sys.exit(f"nothing under {META}")

    signing_dir = os.environ.get("OM_SIGNING_DIR") or sys.exit("export OM_SIGNING_DIR")
    with open(os.path.join(os.path.expanduser(signing_dir), "play", "service-account.json")) as handle:
        sa = json.load(handle)
    token = None if dry else check.access_token(sa)

    # An edit is all-or-nothing and another party's commit discards it, so
    # the whole listing is retried from a fresh edit when that happens -
    # typically because the Play workflow was uploading a bundle meanwhile.
    for attempt in range(3):
        try:
            push(token, locales, dry, texts_only)
            return
        except EditLost as lost:
            print(f"edit lost ({lost}); starting over ({attempt + 1}/3)")
    sys.exit("gave up: something keeps committing other edits - wait for the Play workflow to finish and rerun")


def push(token, locales, dry, texts_only):
    edit_id = None if dry else call(token, f"{API}/edits", "POST", b"{}")["id"]

    for locale in locales:
        listing = {
            "language": locale,
            "title": read_text(locale, "title"),
            "shortDescription": read_text(locale, "short_description"),
            "fullDescription": read_text(locale, "full_description"),
        }
        print(f"{locale}: title {len(listing['title'])}/30, short {len(listing['shortDescription'])}/80, full {len(listing['fullDescription'])}/4000")
        if not dry:
            call(token, f"{API}/edits/{edit_id}/listings/{locale}", "PUT", json.dumps(listing).encode())
        if texts_only:
            continue
        for image_type, files in images_for(locale):
            print(f"  {image_type}: {len(files)} file(s) - {', '.join(f.name for f in files)}")
            if dry:
                continue
            call(token, f"{API}/edits/{edit_id}/listings/{locale}/{image_type}", "DELETE")
            for path in files:
                mime = mimetypes.guess_type(path.name)[0] or "image/png"
                call(token, f"{UPLOAD}/edits/{edit_id}/listings/{locale}/{image_type}?uploadType=media", "POST", path.read_bytes(), mime)

    if dry:
        print("dry run: nothing sent")
        return
    call(token, f"{API}/edits/{edit_id}:commit", "POST", b"")
    print(f"committed edit {edit_id}: listing updated for {', '.join(locales)}")


if __name__ == "__main__":
    main(sys.argv[1:])
