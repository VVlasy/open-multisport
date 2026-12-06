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
//   { protocol: 4, custody: "PHONE", custodyAt, card: { number, plan, holder, active,
//     cardServiceId, countryCode, countryWindId },
//     credential: { cardServiceId, installationId, countryCode, countryWindId }, lang }
//     - every sync, with the phone's stored stamp
//   { protocol: 4, custody: "REVOKED", custodyAt, reason }
//   { protocol: 4, custody: "SIGNED_OUT", custodyAt }
// Watch → phone:
//   { protocol, request: "checkin" | "ack" | "snapshot", device, custody, custodyAt,
//     hasPhoto, hasArt }
// Phone → watch, on hasPhoto or hasArt false: { protocol, photo?, photoW?, photoH?, art?, artW?, artH? }
// Any phone → watch message may add cardStatus, visitsUsed, visitsRemaining,
// photoStatus and developer.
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
        // Any word from the phone, for the profile's "last synced" line.
        Custody.notePhoneContact(Custody.nowMillis());

        var lang = payload.get("lang");
        if (lang instanceof String) { Toybox.Application.Storage.setValue(Custody.K_LANGUAGE, lang); }
        // The phone's developer mode rides with every message.
        var developer = payload.get("developer");
        if (developer instanceof Boolean) { Custody.setDeveloper(developer as Boolean); }

        // The member's photo rides along with a sync when the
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
        // The card's status and the visits, with every sync: the profile's
        // small print, fresh with each refresh.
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

        // A message with no instruction in it - a picture, the small print -
        // changes the page and nothing else: no acknowledgement, which the
        // phone would read as a fresh request for whatever is still on its way.
        if (payload.get("custody") == null) {
            _onChange.invoke();
            return;
        }

        var applied = Custody.applyCustody(payload);
        _onChange.invoke();
        acknowledge("ack", applied);
    }

    // "I am still here, and this is what I believe." Sent on every launch;
    // the phone answers with a sync.
    function checkIn() as Void {
        acknowledge("checkin", false);
    }

    // Asks the phone for the card afresh: the menu key's refresh.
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
            "hasArt" => Custody.art() != null
        } as Dictionary<Communications.TransmitKeyType, Communications.TransmitType>;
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
