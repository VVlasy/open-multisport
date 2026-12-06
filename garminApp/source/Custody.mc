import Toybox.Application;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// The watch's copy of the card, and the rules it lives by.
//
// The Garmin side of the contract in shared/.../sync/GarminSync.kt, kept
// close to the Apple Watch and Wear OS receivers. The card never leaves the
// phone: this watch is a mirror. Every sync from the phone carries the card
// and the installation id it was registered with, and the watch draws the
// visit code from that id and its own clock, with or without the phone in
// reach. The phone can say the card is not usable here (REVOKED: the card was
// activated on another phone, or is not set up) or that the account is gone
// (SIGNED_OUT); stamped instructions apply forward only.
//
// Everything lives in Application.Storage, which survives the app being
// closed and the watch rebooting - the card has to be on screen at a
// turnstile with the phone in a locker.
module Custody {

    const PROTOCOL_VERSION = 4;

    // Storage keys. Short, because Storage keys count against the app's
    // memory budget on older watches.
    const K_CUSTODY = "custody";          // "PHONE" | "REVOKED" | "SIGNED_OUT"
    const K_CUSTODY_AT = "custodyAt";     // String of epoch millis
    const K_CARD = "card";                // Dictionary: see card() below
    const K_INSTALLATION_ID = "installId"; // the id the phone registered, the code's source
    const K_MAX_MEMBER = "maxMember";     // String: a Max Fitness member id, the code's source instead
    const K_REVOKE_REASON = "revokeReason";
    const K_REVOKE_ACK = "revokeAck";
    const K_DEVICE_ID = "deviceId";       // this watch's own id, per install
    const K_LANGUAGE = "lang";
    const K_PHOTO = "photo";              // ByteArray: RGB332 pixels, see Avatar.mc
    const K_PHOTO_W = "photoW";
    const K_PHOTO_H = "photoH";
    const K_ART = "art";                  // ByteArray: the card's art, RGB332
    const K_ART_W = "artW";
    const K_ART_H = "artH";
    const K_CARD_STATUS = "cardStatus";   // "ACTIVE" | "SUSPENDED" | "EXPIRED" | "UNKNOWN"
    const K_VISITS_USED = "visitsUsed";
    const K_VISITS_LEFT = "visitsLeft";
    const K_PHOTO_STATUS = "photoStatus"; // "VERIFIED" | "UNVERIFIED" | "REVERIFICATION" | "REJECTED", as the phone last said
    const K_DEVELOPER = "developer";      // Boolean: the phone's developer mode, as last sent
    const K_PHONE_CONTACT = "phoneAt";    // String of epoch millis: the last message from the phone

    // Keys 1.3 development builds wrote and this build no longer reads: the
    // lease, the watch's own server check and its sign-in. Dropped at start.
    const RETIRED_KEYS = ["verifiedAt", "drift", "returnId", "verify", "verifyStatus",
                          "verifyAt", "login", "loginAt", "mirrorId"];

    // ── Reading ───────────────────────────────────────────────────────

    function custody() as String {
        var value = Storage.getValue(K_CUSTODY);
        return value == null ? "PHONE" : value as String;
    }

    function isRevoked() as Boolean { return custody().equals("REVOKED"); }
    function isSignedOut() as Boolean { return custody().equals("SIGNED_OUT"); }

    function custodyAt() as Long { return readLong(K_CUSTODY_AT); }

    // The card's public fields, as the phone sent them: number, plan, holder,
    // active, and the credential's cardServiceId, countryCode, countryWindId.
    function card() as Dictionary? {
        var value = Storage.getValue(K_CARD);
        return value instanceof Dictionary ? value as Dictionary : null;
    }

    // The installation id the phone sent with the card: what codes are drawn from.
    function installationId() as String? {
        var value = Storage.getValue(K_INSTALLATION_ID);
        return value instanceof String ? value as String : null;
    }

    // A Max Fitness card's member id: its codes are drawn from that instead
    // of an installation id. See MaxFitnessQr.
    function maxFitnessMemberId() as String? {
        var value = Storage.getValue(K_MAX_MEMBER);
        return value instanceof String ? value as String : null;
    }

    // The member's photo as the phone sent it, or null.
    function photo() as ByteArray? {
        var value = Storage.getValue(K_PHOTO);
        return value instanceof ByteArray ? value as ByteArray : null;
    }

    function photoWidth() as Number { return readNumber(K_PHOTO_W); }
    function photoHeight() as Number { return readNumber(K_PHOTO_H); }

    function storePhoto(bytes as ByteArray, width as Number, height as Number) as Void {
        Storage.setValue(K_PHOTO, bytes);
        Storage.setValue(K_PHOTO_W, width);
        Storage.setValue(K_PHOTO_H, height);
    }

    function clearPhoto() as Void {
        Storage.deleteValue(K_PHOTO);
        Storage.deleteValue(K_PHOTO_W);
        Storage.deleteValue(K_PHOTO_H);
    }

    // The card's art, as the phone sent it, or null.
    function art() as ByteArray? {
        var value = Storage.getValue(K_ART);
        return value instanceof ByteArray ? value as ByteArray : null;
    }

    function artWidth() as Number { return readNumber(K_ART_W); }
    function artHeight() as Number { return readNumber(K_ART_H); }

    function storeArt(bytes as ByteArray, width as Number, height as Number) as Void {
        Storage.setValue(K_ART, bytes);
        Storage.setValue(K_ART_W, width);
        Storage.setValue(K_ART_H, height);
    }

    function clearArt() as Void {
        Storage.deleteValue(K_ART);
        Storage.deleteValue(K_ART_W);
        Storage.deleteValue(K_ART_H);
    }

    // The phone's developer mode, as last sent: the gate for the menu's
    // developer page.
    function isDeveloper() as Boolean { return readBool(K_DEVELOPER); }
    function setDeveloper(on as Boolean) as Void { Storage.setValue(K_DEVELOPER, on); }

    function lastPhoneContact() as Long? {
        var value = Storage.getValue(K_PHONE_CONTACT);
        return value instanceof String ? (value as String).toLong() : null;
    }
    function notePhoneContact(nowMillis as Long) as Void { Storage.setValue(K_PHONE_CONTACT, nowMillis.toString()); }

    // The card's status by name, as the phone last said; null until it has.
    function cardStatus() as String? {
        var value = Storage.getValue(K_CARD_STATUS);
        return value instanceof String ? value as String : null;
    }

    // Visits used this period, and left; -1 for either the phone did not say.
    function visitsUsed() as Number { return readNumberOr(K_VISITS_USED, -1); }
    function visitsLeft() as Number { return readNumberOr(K_VISITS_LEFT, -1); }

    function storeCardDetails(status as String, used as Number, left as Number, photoStatus as String?) as Void {
        Storage.setValue(K_CARD_STATUS, status);
        Storage.setValue(K_VISITS_USED, used);
        Storage.setValue(K_VISITS_LEFT, left);
        if (photoStatus != null) { Storage.setValue(K_PHOTO_STATUS, photoStatus); } else { Storage.deleteValue(K_PHOTO_STATUS); }
    }

    // The photo's standing with MultiSport, as the phone last said: a
    // rejected or unchecked photo withholds the code, as it does on the
    // other watches.
    function photoStatus() as String? {
        var value = Storage.getValue(K_PHOTO_STATUS);
        return value instanceof String ? value as String : null;
    }
    function isPhotoRejected() as Boolean {
        var status = photoStatus();
        return status != null && status.equals("REJECTED");
    }
    function isPhotoPending() as Boolean {
        var status = photoStatus();
        return status != null && (status.equals("UNVERIFIED") || status.equals("REVERIFICATION"));
    }

    function clearCardDetails() as Void {
        Storage.deleteValue(K_CARD_STATUS);
        Storage.deleteValue(K_VISITS_USED);
        Storage.deleteValue(K_VISITS_LEFT);
        Storage.deleteValue(K_PHOTO_STATUS);
    }

    function revokeReason() as String? {
        var value = Storage.getValue(K_REVOKE_REASON);
        return value instanceof String ? value as String : null;
    }

    function isRevokeAcknowledged() as Boolean {
        return readBool(K_REVOKE_ACK);
    }

    // This watch's own id, minted once per install, so the phone can tell
    // two Garmins paired to it apart.
    function deviceId() as String {
        var value = Storage.getValue(K_DEVICE_ID);
        if (value instanceof String) { return value as String; }
        var minted = mintDeviceId();
        Storage.setValue(K_DEVICE_ID, minted);
        return minted;
    }

    // Whether a code may be drawn right now: a card and its id from the
    // phone, the card not revoked, and the photo not held up. Nothing about
    // the phone being in reach - a mirror stands on its own.
    function canShowCode(nowMillis as Long) as Boolean {
        if (isPhotoRejected() || isPhotoPending()) { return false; }
        if (!custody().equals("PHONE")) { return false; }
        return (installationId() != null || maxFitnessMemberId() != null) && card() != null;
    }

    // ── Applying what the phone says ──────────────────────────────────

    // Applies what the phone says. A sync carries the phone's stored stamp,
    // so a PHONE message with a stamp already applied is still the card
    // afresh and is taken; a state change applies only with a newer stamp,
    // which keeps a resent old revoke from undoing a newer sync. Returns
    // whether the state changed. A 1.2-era WATCH (the card handed to one
    // watch) is read as PHONE: this build only mirrors.
    function applyCustody(message as Dictionary) as Boolean {
        var custodyValue = message.get("custody");
        var stampText = message.get("custodyAt");
        if (!(custodyValue instanceof String) || !(stampText instanceof String)) { return false; }
        var stamp = (stampText as String).toLong();
        if (stamp == null) { return false; }
        var next = custodyValue as String;
        if (next.equals("WATCH")) { next = "PHONE"; }

        if (stamp <= custodyAt()) {
            if (next.equals("PHONE") && custody().equals("PHONE")) { applyCard(message); }
            return false;
        }

        // The stamp first, so a death between the two writes cannot come back
        // with stamp zero and let an old instruction reapply.
        Storage.setValue(K_CUSTODY_AT, stampText);

        if (next.equals("REVOKED")) {
            // The card is not usable here; the face stays so the screen can
            // explain itself.
            Storage.deleteValue(K_INSTALLATION_ID);
            Storage.deleteValue(K_MAX_MEMBER);
            var reason = message.get("reason");
            if (reason instanceof String) { Storage.setValue(K_REVOKE_REASON, reason); }
            if (!isRevoked()) { Storage.deleteValue(K_REVOKE_ACK); }
        } else if (next.equals("SIGNED_OUT")) {
            // Nothing survives: there is no account for any of it to belong to.
            Storage.deleteValue(K_INSTALLATION_ID);
            Storage.deleteValue(K_MAX_MEMBER);
            Storage.deleteValue(K_CARD);
            Storage.deleteValue(K_REVOKE_REASON);
            Storage.deleteValue(K_REVOKE_ACK);
            clearPhoto();
            clearArt();
            clearCardDetails();
        } else {
            next = "PHONE";
            Storage.deleteValue(K_REVOKE_REASON);
            Storage.deleteValue(K_REVOKE_ACK);
            applyCard(message);
        }
        Storage.setValue(K_CUSTODY, next);
        return true;
    }

    // The card as the phone has it, and the id to draw codes from. A sync
    // without a credential leaves no id: nothing to draw from.
    function applyCard(message as Dictionary) as Void {
        var cardValue = message.get("card");
        if (cardValue instanceof Dictionary) { Storage.setValue(K_CARD, cardValue as Dictionary<Storage.KeyType, Storage.ValueType>); }
        var credential = message.get("credential");
        var id = credential instanceof Dictionary ? (credential as Dictionary).get("installationId") : null;
        var member = credential instanceof Dictionary ? (credential as Dictionary).get("memberId") : null;
        if (id instanceof String) {
            Storage.setValue(K_INSTALLATION_ID, (id as String).toLower());
        } else {
            Storage.deleteValue(K_INSTALLATION_ID);
        }
        if (member instanceof String) {
            Storage.setValue(K_MAX_MEMBER, member as String);
        } else {
            Storage.deleteValue(K_MAX_MEMBER);
        }
    }

    function acknowledgeRevoke() as Void {
        Storage.setValue(K_REVOKE_ACK, true);
    }

    // Storage written by earlier development builds that this one does not use.
    function dropRetiredKeys() as Void {
        for (var i = 0; i < RETIRED_KEYS.size(); i++) { Storage.deleteValue(RETIRED_KEYS[i]); }
    }

    // ── Plumbing ──────────────────────────────────────────────────────

    function nowMillis() as Long {
        return Time.now().value().toLong() * 1000l;
    }

    function readNumber(key as String) as Number {
        return readNumberOr(key, 0);
    }

    function readNumberOr(key as String, fallback as Number) as Number {
        var value = Storage.getValue(key);
        return value instanceof Number ? value as Number : fallback;
    }

    function readBool(key as String) as Boolean {
        var value = Storage.getValue(key);
        return value instanceof Boolean && (value as Boolean);
    }

    function readLong(key as String) as Long {
        var value = Storage.getValue(key);
        if (value instanceof String) {
            var parsed = (value as String).toLong();
            if (parsed != null) { return parsed; }
        }
        return 0l;
    }

    // A random hex id. Not a GUID - nothing here derives from it - just a
    // name this watch answers to, stable per install.
    function mintDeviceId() as String {
        var out = "garmin-";
        var hex = "0123456789abcdef";
        var seed = Time.now().value();
        for (var i = 0; i < 24; i++) {
            var r = Toybox.Math.rand();
            out += hex.substring((r ^ seed) & 0xF, ((r ^ seed) & 0xF) + 1);
            seed = seed >> 1;
        }
        return out;
    }
}
