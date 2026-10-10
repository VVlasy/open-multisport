import Toybox.Communications;
import Toybox.Lang;
import Toybox.WatchUi;

// The link to the phone, over Garmin Connect Mobile.
//
// Connect IQ messages are dictionaries delivered in order while the phone app
// and Garmin Connect Mobile are both alive; a message sent with the phone out
// of range is queued by Garmin Connect and delivered later. Nothing here
// assumes a live link: every inbound message goes through Custody and lands
// in Storage, and every outbound one is a statement of what this watch
// believes, safe to send again.
//
// Message shapes, phone → watch (all stamps are strings of epoch millis, so
// nothing depends on how the bridge handles 64-bit numbers):
//   { protocol: 3, custody: "WATCH",  custodyAt, transfer: "WATCH",
//     credential: { cardServiceId, installationId, countryCode, countryWindId },
//     card: { number, plan, holder, active }, verifiedAt, fingerprint, lang }
//   { protocol: 3, custody: "PHONE",  custodyAt, card: {...} }        reclaim / plain sync
//   ... and either of those two may carry photo (ByteArray), photoW, photoH
//   { protocol: 3, custody: "REVOKED", custodyAt, reason, fingerprint }
//   { protocol: 3, custody: "SIGNED_OUT", custodyAt }
//   { protocol: 3, attest: "WATCH", custodyAt, fingerprint, verifiedAt } lease renewal
// Watch → phone:
//   { request: "checkin" | "ack" | "snapshot", device, custody, custodyAt,
//     hasPhoto, hasArt, returnedInstallationId? }
// Phone → watch, on hasPhoto or hasArt false: { protocol, photo?, photoW?, photoH?, art?, artW?, artH? }
// Any phone → watch message may add cardStatus, visitsUsed, visitsRemaining,
// and verify: { url, headers, idField } - the watch's own check (Verify.mc).
class PhoneLink {

    private var _onChange as Method() as Void;

    function initialize(onChange as Method() as Void) {
        _onChange = onChange;
        Communications.registerForPhoneAppMessages(method(:onPhoneMessage));
    }

    function onPhoneMessage(message as Communications.PhoneAppMessage) as Void {
        var data = message.data;
        if (!(data instanceof Dictionary)) { return; }
        var payload = data as Dictionary;

        var protocol = payload.get("protocol");
        if (protocol instanceof Number && (protocol as Number) > Custody.PROTOCOL_VERSION) {
            // A newer phone build: keep what we have rather than half-read it.
            return;
        }
        // Any word from the phone is the phone answering: what a mirror
        // needs to keep drawing.
        Custody.notePhoneContact(Custody.nowMillis());

        var lang = payload.get("lang");
        if (lang instanceof String) { Toybox.Application.Storage.setValue(Custody.K_LANGUAGE, lang); }
        // The phone's developer mode rides with every message.
        var developer = payload.get("developer");
        if (developer instanceof Boolean) { Custody.setDeveloper(developer as Boolean); }

        // The member's photo rides along with a transfer or a sync when the
        // phone has one: raw pixels, kept as they are (Avatar.mc).
        var photo = payload.get("photo");
        var photoW = payload.get("photoW");
        var photoH = payload.get("photoH");
        if (photo instanceof ByteArray && photoW instanceof Number && photoH instanceof Number
            && (photoW as Number) > 0 && (photoH as Number) > 0
            && (photoW as Number) * (photoH as Number) <= (photo as ByteArray).size()) {
            Custody.storePhoto(photo as ByteArray, photoW as Number, photoH as Number);
        }
        var art = payload.get("art");
        var artW = payload.get("artW");
        var artH = payload.get("artH");
        if (art instanceof ByteArray && artW instanceof Number && artH instanceof Number
            && (artW as Number) > 0 && (artH as Number) > 0
            && (artW as Number) * (artH as Number) <= (art as ByteArray).size()) {
            Custody.storeArt(art as ByteArray, artW as Number, artH as Number);
        }
        // The request this watch may make itself to check the registration,
        // with every transfer, sync and attestation (Verify.mc).
        var verify = payload.get("verify");
        if (verify instanceof Dictionary && (verify as Dictionary).get("url") instanceof String) {
            Custody.storeVerifyRecipe(verify as Dictionary);
        }
        // And the sign-in the watch may make itself when that token expires.
        var login = payload.get("login");
        if (login instanceof Dictionary && (login as Dictionary).get("url") instanceof String) {
            Custody.storeLoginRecipe(login as Dictionary);
        }
        // The card's status and the visits, with every transfer, sync and
        // attestation: the profile's small print, fresh with each refresh.
        var status = payload.get("cardStatus");
        if (status instanceof String) {
            var used = payload.get("visitsUsed");
            var left = payload.get("visitsRemaining");
            var photoStatus = payload.get("photoStatus");
            Custody.storeCardDetails(status as String,
                used instanceof Number ? used as Number : -1,
                left instanceof Number ? left as Number : -1,
                photoStatus instanceof String ? photoStatus as String : null);
        }

        // A message with no instruction in it - a picture, the recipe, the
        // small print - changes the page and nothing else: no acknowledgement,
        // which the phone would read as a fresh request for whatever is
        // still on its way.
        if (payload.get("custody") == null && payload.get("attest") == null) {
            _onChange.invoke();
            return;
        }

        var attest = payload.get("attest");
        if (attest instanceof String) {
            // Not a custody instruction - it carries the stored stamp, which
            // the guard would ignore - and not a card either.
            Custody.applyAttestation(payload);
            _onChange.invoke();
            acknowledge("ack", false);
            return;
        }

        var applied = Custody.applyCustody(payload);
        // A revoke for "card elsewhere" carries the fingerprint of whoever
        // took over; recording the drift lets the screen say so even if the
        // custody stamp itself turned out stale.
        if (payload.get("fingerprint") instanceof String && Custody.installationId() != null) {
            Custody.applyAttestation(payload);
        }
        // Custody on the phone with the card sent whole again: the phone has
        // the id, and the copy kept for the reclaim answer can go.
        var hasId = payload.get("hasInstallationId");
        if (Custody.custody().equals("PHONE") && payload.get("card") instanceof Dictionary
            && hasId instanceof Boolean && (hasId as Boolean)) {
            Custody.clearReturnOutbox();
        }
        _onChange.invoke();
        // Every instruction is acknowledged with the stamp now applied; the
        // phone matches a pending hand-off against it, and the reclaim's
        // answer carries the id home.
        acknowledge("ack", applied);
    }

    // "I am still here, and this is what I believe." Sent on every launch,
    // so the phone's 48-hour revoke window stays honest, and an id still
    // owed to the phone is owed again.
    function checkIn() as Void {
        acknowledge("checkin", false);
    }

    // Asks the phone for the card afresh - after a lease has expired with the
    // phone back in range, say.
    function requestSnapshot() as Void {
        acknowledge("snapshot", false);
    }

    private function acknowledge(kind as String, custodyChanged as Boolean) as Void {
        var body = {
            "protocol" => Custody.PROTOCOL_VERSION,
            "request" => kind,
            "device" => Custody.deviceId(),
            "custody" => Custody.custody(),
            "custodyAt" => Custody.custodyAt().toString(),
            "custodyChanged" => custodyChanged,
            // Whether the card page has a face to show; the phone sends one
            // when this is false and it has one.
            "hasPhoto" => Custody.photo() != null,
            "hasArt" => Custody.art() != null,
            // What the last check of our own got from the server; 401 asks
            // the phone for a fresh request.
            "verifyStatus" => Custody.verifyStatus()
        } as Dictionary<Communications.TransmitKeyType, Communications.TransmitType>;
        var returning = Custody.returnOutbox();
        if (returning != null) {
            // The one time after a transfer that the id crosses the link.
            body.put("returnedInstallationId", returning);
        }
        Communications.transmit(body, null, new TransmitListener());
    }

    class TransmitListener extends Communications.ConnectionListener {
        function initialize() { ConnectionListener.initialize(); }
        function onComplete() as Void {}
        function onError() as Void {
            // Garmin Connect queues what it could not deliver; the next
            // launch sends the same statement again. Nothing to do.
        }
    }
}
