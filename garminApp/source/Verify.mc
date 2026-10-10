import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// The watch's own check that the registration is still the pair's.
//
// A Garmin has no client of its own, but it can make an HTTP request through
// Garmin Connect Mobile on the phone - the phone is the bridge - and the
// phone hands it the request to make, written down by the shared core's
// provider: the URL, the headers with the bearer token, and the name of the
// field in the answer that carries the registered installation id (see
// WatchVerificationRequest in the core). The watch performs it whenever the
// phone is in reach - at launch, on the menu key - and compares the id with
// the one it holds: a match renews the 48-hour lease from the watch's own
// clock, as the Apple Watch's and Wear OS's own checks do; a mismatch is
// drift. The phone app need not be running for any of this, only Garmin
// Connect. A 401 means the token has expired: the watch says so in its next
// statement, and the phone signs in again and sends a fresh request.
module Verify {

    const OUTCOME_VERIFIED = 1;
    const OUTCOME_DRIFT = 2;
    const OUTCOME_STALE_TOKEN = 3;
    const OUTCOME_NO_ANSWER = 4;
    const OUTCOME_UNUSABLE = 5;

    // At most one check per this long: the lease is 48 hours, and the API
    // is not the watch's to hammer.
    const MIN_INTERVAL_MILLIS = 15l * 60l * 1000l;

    // The last check's answer, for the developer page: the HTTP code, the
    // outcome, when, and the round trip; and whether one is under way.
    var lastCode as Number = 0;
    var lastOutcome as Number = 0;
    var lastAtMillis as Long = 0l;
    var lastElapsedMillis as Number = 0;
    var running as Boolean = false;

    // Why a check cannot run right now: 0 when it can, else 1 with no card
    // held here, 2 with no request from the phone, 3 with the phone out of
    // reach.
    function blocker() as Number {
        if (!Custody.isTransferred() || Custody.installationId() == null) { return 1; }
        var recipe = Custody.verifyRecipe();
        if (recipe == null || !(recipe.get("url") instanceof String) || !(recipe.get("headers") instanceof Dictionary)) { return 2; }
        if (!System.getDeviceSettings().phoneConnected) { return 3; }
        return 0;
    }

    // What [code] and [data] from the server mean for the card this watch
    // holds, and the effect on Custody. Pure enough to test with dictionaries.
    function apply(code as Number, data as Object?, nowMillis as Long) as Number {
        if (code == 401 || code == 403) {
            Custody.setVerifyStatus(code);
            return OUTCOME_STALE_TOKEN;
        }
        if (code != 200) {
            // Not reachable, timed out, too large, or the server's own error:
            // nothing learned, the attestation still covers the lease.
            return OUTCOME_NO_ANSWER;
        }
        var recipe = Custody.verifyRecipe();
        var field = recipe != null ? recipe.get("idField") : null;
        if (!(data instanceof Dictionary) || !(field instanceof String)) { return OUTCOME_UNUSABLE; }
        var reported = (data as Dictionary).get(field as String);
        var held = Custody.installationId();
        if (!(reported instanceof String) || held == null) { return OUTCOME_UNUSABLE; }
        Custody.setVerifyStatus(200);
        if ((reported as String).toLower().equals(held)) {
            Custody.recordVerification(nowMillis);
            return OUTCOME_VERIFIED;
        }
        Custody.recordDrift();
        return OUTCOME_DRIFT;
    }

    // One check, asynchronous; [onDone] runs after an answer that changed
    // anything on screen.
    class Check {
        private var _onDone as Method() as Void;
        private var _running as Boolean = false;
        private var _startedAt as Number = 0;

        function initialize(onDone as Method() as Void) {
            _onDone = onDone;
        }

        // Starts a check if there is something to check and a way to ask:
        // the card is here with its id, a request to make, the phone in
        // reach, and the last check not too recent.
        function run(force as Boolean) as Boolean {
            if (_running) { return false; }
            if (!Custody.isTransferred() || Custody.installationId() == null) { return false; }
            var recipe = Custody.verifyRecipe();
            if (recipe == null) { return false; }
            var url = recipe.get("url");
            var headers = recipe.get("headers");
            if (!(url instanceof String) || !(headers instanceof Dictionary)) { return false; }
            if (!System.getDeviceSettings().phoneConnected) { return false; }
            var now = Custody.nowMillis();
            if (!force) {
                var last = Custody.lastVerifyAttempt();
                if (last != null && now - last < MIN_INTERVAL_MILLIS) { return false; }
            }
            Custody.noteVerifyAttempt(now);
            _running = true;
            Verify.running = true;
            _startedAt = System.getTimer();
            Communications.makeWebRequest(url as String, null, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => headers as Dictionary,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResponse));
            return true;
        }

        function onResponse(code as Number, data as Dictionary or String or Null) as Void {
            _running = false;
            var outcome = apply(code, data, Custody.nowMillis());
            System.println("verify: http " + code + " -> " + outcome);
            Verify.running = false;
            Verify.lastCode = code;
            Verify.lastOutcome = outcome;
            Verify.lastAtMillis = Custody.nowMillis();
            Verify.lastElapsedMillis = System.getTimer() - _startedAt;
            if (outcome == OUTCOME_VERIFIED || outcome == OUTCOME_DRIFT || outcome == OUTCOME_STALE_TOKEN) {
                _onDone.invoke();
            }
            // The developer page, if it is up, shows the answer.
            WatchUi.requestUpdate();
        }
    }
}
