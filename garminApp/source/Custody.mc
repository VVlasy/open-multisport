import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.System;
import Toybox.StringUtil;
import Toybox.Time;

// The watch's copy of everything, and the rules it lives by.
//
// The Garmin side of the custody contract in shared/.../sync/WatchSync.kt,
// kept deliberately close to the Apple and Wear OS receivers: stamped custody
// instructions applied forward-only, a 48-hour lease renewed by the phone's
// attestation, the installation id handed back through an outbox on reclaim.
// Everything lives in Application.Storage, which survives the app being
// closed and the watch rebooting - the card has to be on screen at a
// turnstile before the phone is anywhere near.
//
// A Garmin has no internet of its own and only reaches the phone through
// Garmin Connect Mobile, which is exactly why the phone's attestation exists:
// this watch can never ask the server itself whether the registration is
// still the pair's, so the phone sends the fingerprint and the watch compares.
module Custody {

    const PROTOCOL_VERSION = 3;
    const LEASE_MILLIS = 48l * 3600l * 1000l;

    // Storage keys. Short, because Storage keys count against the app's
    // memory budget on older watches.
    const K_CUSTODY = "custody";          // "PHONE" | "WATCH" | "REVOKED" | "SIGNED_OUT"
    const K_CUSTODY_AT = "custodyAt";     // String of epoch millis
    const K_CARD = "card";                // Dictionary: see Card below
    const K_INSTALLATION_ID = "installId"; // the id, held only while transferred
    const K_VERIFIED_AT = "verifiedAt";   // String of epoch millis
    const K_DRIFT = "drift";              // Boolean
    const K_RETURN_OUTBOX = "returnId";   // the id on its way back to the phone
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
    const K_VERIFY = "verify";            // Dictionary: url, headers, idField - see Verify.mc
    const K_VERIFY_STATUS = "verifyStatus"; // the HTTP status the last check got, 0 for none
    const K_VERIFY_ATTEMPT = "verifyAt";  // String of epoch millis, the last attempt
    const K_LOGIN = "login";              // Dictionary: url, headers, form, tokenField - the watch's own sign-in, see Verify.mc
    const K_LOGIN_ATTEMPT = "loginAt";    // String of epoch millis, the last sign-in attempt
    const K_DEVELOPER = "developer";      // Boolean: the phone's developer mode, as last sent
    const K_MIRROR_ID = "mirrorId";       // the id while the phone holds the card and this watch mirrors it
    const K_PHONE_CONTACT = "phoneAt";    // String of epoch millis: the last message from the phone

    // ── Reading ───────────────────────────────────────────────────────

    function custody() as String {
        var value = Storage.getValue(K_CUSTODY);
        return value == null ? "PHONE" : value as String;
    }

    function isTransferred() as Boolean { return custody().equals("WATCH"); }
    function isRevoked() as Boolean { return custody().equals("REVOKED"); }
    function isSignedOut() as Boolean { return custody().equals("SIGNED_OUT"); }

    function custodyAt() as Long { return readLong(K_CUSTODY_AT); }

    // The card's public fields, as the phone sent them: number, plan, holder,
    // active, and the credential's cardServiceId, countryCode, countryWindId.
    function card() as Dictionary? {
        var value = Storage.getValue(K_CARD);
        return value instanceof Dictionary ? value as Dictionary : null;
    }

    // The installation id this watch holds. Null unless transferred.
    function installationId() as String? {
        var value = Storage.getValue(K_INSTALLATION_ID);
        return value instanceof String ? value as String : null;
    }

    function verifiedAt() as Long? {
        var value = Storage.getValue(K_VERIFIED_AT);
        return value instanceof String ? (value as String).toLong() : null;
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

    // ── The watch's own check (Verify.mc) ─────────────────────────────

    function verifyRecipe() as Dictionary? {
        var value = Storage.getValue(K_VERIFY);
        return value instanceof Dictionary ? value as Dictionary : null;
    }

    // A fresh request from the phone; whatever status the old token earned
    // is forgotten with it.
    function storeVerifyRecipe(recipe as Dictionary) as Void {
        Storage.setValue(K_VERIFY, recipe as Dictionary<Storage.KeyType, Storage.ValueType>);
        Storage.deleteValue(K_VERIFY_STATUS);
    }

    function clearVerifyRecipe() as Void {
        Storage.deleteValue(K_VERIFY);
        Storage.deleteValue(K_VERIFY_STATUS);
        Storage.deleteValue(K_VERIFY_ATTEMPT);
    }

    function verifyStatus() as Number { return readNumber(K_VERIFY_STATUS); }

    // The sign-in the watch makes itself when the check's token has expired:
    // the member's credentials, in this watch's plain storage, by the
    // member's choice.
    function loginRecipe() as Dictionary? {
        var value = Storage.getValue(K_LOGIN);
        return value instanceof Dictionary ? value as Dictionary : null;
    }
    function storeLoginRecipe(recipe as Dictionary) as Void {
        Storage.setValue(K_LOGIN, recipe as Dictionary<Storage.KeyType, Storage.ValueType>);
    }
    function clearLoginRecipe() as Void {
        Storage.deleteValue(K_LOGIN);
        Storage.deleteValue(K_LOGIN_ATTEMPT);
    }
    function lastSignInAttempt() as Long? {
        var value = Storage.getValue(K_LOGIN_ATTEMPT);
        return value instanceof String ? (value as String).toLong() : null;
    }
    function noteSignInAttempt(nowMillis as Long) as Void { Storage.setValue(K_LOGIN_ATTEMPT, nowMillis.toString()); }

    // A token the watch signed in for, into the check's headers.
    function setVerifyToken(authorization as String) as Void {
        var recipe = verifyRecipe();
        if (recipe == null) { return; }
        var headers = recipe.get("headers");
        if (!(headers instanceof Dictionary)) { return; }
        (headers as Dictionary).put("Authorization", authorization);
        storeVerifyRecipe(recipe);
        setVerifyStatus(0);
    }

    // The phone's developer mode, as last sent: the gate for the menu's
    // developer page.
    function isDeveloper() as Boolean { return readBool(K_DEVELOPER); }
    function setDeveloper(on as Boolean) as Void { Storage.setValue(K_DEVELOPER, on); }
    function setVerifyStatus(code as Number) as Void { Storage.setValue(K_VERIFY_STATUS, code); }

    function lastVerifyAttempt() as Long? {
        var value = Storage.getValue(K_VERIFY_ATTEMPT);
        return value instanceof String ? (value as String).toLong() : null;
    }
    function noteVerifyAttempt(nowMillis as Long) as Void { Storage.setValue(K_VERIFY_ATTEMPT, nowMillis.toString()); }

    // The server, asked by this watch, named the id it holds: the lease
    // runs from now, forward only, and any drift is over.
    function recordVerification(nowMillis as Long) as Void {
        var current = verifiedAt();
        if (current == null || nowMillis > current) { Storage.setValue(K_VERIFIED_AT, nowMillis.toString()); }
        Storage.setValue(K_DRIFT, false);
    }

    // The server named another id: the code is withheld until a match.
    function recordDrift() as Void {
        Storage.setValue(K_DRIFT, true);
    }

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

    function hasDrifted() as Boolean {
        return readBool(K_DRIFT);
    }

    function returnOutbox() as String? {
        var value = Storage.getValue(K_RETURN_OUTBOX);
        return value instanceof String ? value as String : null;
    }

    function revokeReason() as String? {
        var value = Storage.getValue(K_REVOKE_REASON);
        return value instanceof String ? value as String : null;
    }

    function isRevokeAcknowledged() as Boolean {
        return readBool(K_REVOKE_ACK);
    }

    // This watch's own id, minted once per install, so a card handed to one
    // watch is not picked up by another paired to the same phone.
    function deviceId() as String {
        var value = Storage.getValue(K_DEVICE_ID);
        if (value instanceof String) { return value as String; }
        var minted = mintDeviceId();
        Storage.setValue(K_DEVICE_ID, minted);
        return minted;
    }

    // Whether the lease is running: a verification within 48 hours and no
    // drift seen since. A clock set back never expires it early.
    function isLeaseValid(nowMillis as Long) as Boolean {
        var at = verifiedAt();
        if (at == null) { return false; }
        if (hasDrifted()) { return false; }
        return nowMillis - at < LEASE_MILLIS;
    }

    function leaseExpiresAt() as Long? {
        var at = verifiedAt();
        return at == null ? null : at + LEASE_MILLIS;
    }

    // The id the phone sent for the mirror: with the card on the phone, the
    // watch may draw the code from it while the phone is in reach, as the
    // Apple Watch and Wear OS do. Never the id this watch holds in custody.
    function mirrorId() as String? {
        var value = Storage.getValue(K_MIRROR_ID);
        return value instanceof String ? value as String : null;
    }

    // A mirror: the card is on the phone and the phone has sent the id for it.
    function isMirroring() as Boolean {
        return custody().equals("PHONE") && mirrorId() != null && card() != null;
    }

    // A mirror draws only with the phone answering: Bluetooth says connected
    // for a while after the phone has gone quiet, so the word of the link
    // is not enough. The phone's last message must be this recent, and the
    // card page asks for one every MIRROR_PING_MILLIS while it mirrors.
    const MIRROR_FRESH_MILLIS = 3l * 60l * 1000l;
    const MIRROR_PING_MILLIS = 60l * 1000l;

    function lastPhoneContact() as Long? {
        var value = Storage.getValue(K_PHONE_CONTACT);
        return value instanceof String ? (value as String).toLong() : null;
    }
    function notePhoneContact(nowMillis as Long) as Void { Storage.setValue(K_PHONE_CONTACT, nowMillis.toString()); }
    function isPhoneAnswering(nowMillis as Long) as Boolean {
        var last = lastPhoneContact();
        return last != null && nowMillis - last < MIRROR_FRESH_MILLIS;
    }

    // The id a code is minted from: the one held, else the mirror's.
    function codeId() as String? {
        var held = installationId();
        return held != null ? held : mirrorId();
    }

    // Whether a code may be drawn right now. A transferred watch holds the id
    // and could mint codes for ever; the lease is what makes it stop and ask.
    // A mirror draws only with the phone in reach: the phone is the holder,
    // and a code here with the phone gone is the duplicate custody exists to
    // prevent.
    function canShowCode(nowMillis as Long) as Boolean {
        if (isPhotoRejected() || isPhotoPending()) { return false; }
        if (isMirroring()) { return System.getDeviceSettings().phoneConnected && isPhoneAnswering(nowMillis); }
        if (!isTransferred()) { return false; }
        if (installationId() == null || card() == null) { return false; }
        return isLeaseValid(nowMillis);
    }

    // ── Applying what the phone says ──────────────────────────────────

    // Applies a custody instruction if it is newer than the last one applied.
    // Returns whether it was. Stale or absent custody is ignored, and the
    // retained-order problem the other platforms have does not arise here -
    // Connect IQ delivers messages in order - but a phone can still resend.
    function applyCustody(message as Dictionary) as Boolean {
        var custodyValue = message.get("custody");
        var stampText = message.get("custodyAt");
        if (!(custodyValue instanceof String) || !(stampText instanceof String)) { return false; }
        var stamp = (stampText as String).toLong();
        if (stamp == null) { return false; }
        if (stamp <= custodyAt()) {
            // Not an instruction - the stamp was applied already - but a sync
            // while the phone holds the card is also the mirror's state: the
            // card afresh, and the credential, or its absence, which ends the
            // mirror. The stamp does not move for those, so they are taken
            // here, and acknowledged as nothing new.
            if (custodyValue.equals("PHONE") && custody().equals("PHONE")) { applyMirror(message); }
            return false;
        }

        // The stamp first, so a death between the two writes cannot come back
        // with stamp zero and let an old instruction reapply.
        Storage.setValue(K_CUSTODY_AT, stampText);

        var next = custodyValue as String;
        if (next.equals("WATCH")) {
            var credential = message.get("credential");
            var cardValue = message.get("card");
            if (credential instanceof Dictionary) {
                var id = (credential as Dictionary).get("installationId");
                if (id instanceof String) { Storage.setValue(K_INSTALLATION_ID, (id as String).toLower()); }
            }
            if (cardValue instanceof Dictionary) { Storage.setValue(K_CARD, cardValue as Dictionary<Storage.KeyType, Storage.ValueType>); }
            // The hand-off itself is the first verification: the phone
            // confirmed the registration when it built the card it is handing
            // over. The lease runs from that refresh, not from arrival.
            var verified = message.get("verifiedAt");
            Storage.setValue(K_VERIFIED_AT, verified instanceof String ? verified : stampText);
            Storage.setValue(K_DRIFT, false);
            Storage.deleteValue(K_RETURN_OUTBOX);
            Storage.deleteValue(K_REVOKE_REASON);
            Storage.deleteValue(K_REVOKE_ACK);
            Storage.deleteValue(K_MIRROR_ID);
        } else if (next.equals("REVOKED")) {
            // The id is lost with this watch, by the phone's decision: the
            // phone mints a new one at its next setup. The card's public
            // fields stay so the screen can explain itself.
            Storage.deleteValue(K_INSTALLATION_ID);
            Storage.deleteValue(K_MIRROR_ID);
            Storage.deleteValue(K_VERIFIED_AT);
            Storage.deleteValue(K_RETURN_OUTBOX);
            var reason = message.get("reason");
            if (reason instanceof String) { Storage.setValue(K_REVOKE_REASON, reason); }
            if (!isRevoked()) { Storage.deleteValue(K_REVOKE_ACK); }
        } else if (next.equals("SIGNED_OUT")) {
            // Nothing survives: there is no account for any of it to belong to.
            Storage.deleteValue(K_INSTALLATION_ID);
            Storage.deleteValue(K_MIRROR_ID);
            Storage.deleteValue(K_CARD);
            Storage.deleteValue(K_VERIFIED_AT);
            Storage.deleteValue(K_RETURN_OUTBOX);
            Storage.deleteValue(K_REVOKE_REASON);
            Storage.deleteValue(K_REVOKE_ACK);
            Storage.deleteValue(K_DRIFT);
            clearPhoto();
            clearArt();
            clearCardDetails();
            clearVerifyRecipe();
            clearLoginRecipe();
        } else {
            // PHONE: the reclaim, or a mirror's refresh. A held id goes back -
            // into the outbox first, so a death between here and the
            // acknowledgement loses nothing. What the watch may draw from
            // afterwards is only what the phone sends for the mirror: the
            // credential when the phone holds the card, nothing when the card
            // went elsewhere - and a sync without one ends the mirror.
            var held = installationId();
            if (held != null) { Storage.setValue(K_RETURN_OUTBOX, held); }
            Storage.deleteValue(K_INSTALLATION_ID);
            Storage.deleteValue(K_VERIFIED_AT);
            applyMirror(message);
        }
        Storage.setValue(K_CUSTODY, next);
        return true;
    }

    // What a sync says for the mirror: the card as the phone has it, and the
    // credential to draw a code from while the phone is in reach - or none,
    // when the card went elsewhere, which ends the mirror.
    function applyMirror(message as Dictionary) as Void {
        var cardValue = message.get("card");
        if (cardValue instanceof Dictionary) { Storage.setValue(K_CARD, cardValue as Dictionary<Storage.KeyType, Storage.ValueType>); }
        var credential = message.get("credential");
        var mirror = credential instanceof Dictionary ? (credential as Dictionary).get("installationId") : null;
        if (mirror instanceof String) {
            Storage.setValue(K_MIRROR_ID, (mirror as String).toLower());
        } else {
            Storage.deleteValue(K_MIRROR_ID);
        }
    }

    // What the phone's fingerprint says about the id this watch holds. A
    // match renews the lease from the phone's verification time; a mismatch
    // means the registration moved on without this watch. Nothing when the
    // message carries no fingerprint or this watch holds no id.
    function applyAttestation(message as Dictionary) as Boolean {
        var fingerprint = message.get("fingerprint");
        var held = installationId();
        if (!(fingerprint instanceof String) || held == null) { return false; }
        if (fingerprintMatches(fingerprint as String, held)) {
            var verified = message.get("verifiedAt");
            var verifiedMillis = verified instanceof String ? (verified as String).toLong() : null;
            if (verifiedMillis == null) { verifiedMillis = nowMillis(); }
            // Forward only: a replayed older attestation must not shorten a
            // lease a newer one has already extended.
            var current = verifiedAt();
            if (current == null || verifiedMillis > current) {
                Storage.setValue(K_VERIFIED_AT, verifiedMillis.toString());
            }
            Storage.setValue(K_DRIFT, false);
        } else {
            Storage.setValue(K_DRIFT, true);
        }
        return true;
    }

    // The phone showing the card whole with custody on the phone is the phone
    // saying it has the id again: the copy kept for the reclaim answer can go.
    function clearReturnOutbox() as Void {
        Storage.deleteValue(K_RETURN_OUTBOX);
    }

    function acknowledgeRevoke() as Void {
        Storage.setValue(K_REVOKE_ACK, true);
    }

    // ── The fingerprint ───────────────────────────────────────────────

    // SHA-256 of the canonical (lowercase, trimmed) GUID text, lowercase hex -
    // byte for byte what DeviceFingerprint.of produces in the shared core.
    function fingerprintOf(installationId as String) as String {
        var hash = new Cryptography.Hash({ :algorithm => Cryptography.HASH_SHA256 });
        hash.update(utf8Bytes(installationId.toLower()));
        var digest = hash.digest();
        return (StringUtil.convertEncodedString(digest, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_HEX
        }) as String).toLower();
    }

    function fingerprintMatches(fingerprint as String, installationId as String) as Boolean {
        return fingerprint.toLower().equals(fingerprintOf(installationId));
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

    // String.toUtf8Array() is an Array of Numbers and Hash.update takes a
    // ByteArray; a cast between the two is compile-time only, so the bytes
    // are copied. The id is a GUID, so this is 36 bytes.
    function utf8Bytes(text as String) as ByteArray {
        var numbers = text.toUtf8Array();
        var bytes = new [numbers.size()]b;
        for (var i = 0; i < numbers.size(); i++) { bytes[i] = numbers[i]; }
        return bytes;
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
