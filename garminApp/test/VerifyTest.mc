import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// What the server's answers mean to the watch's own check. The request
// itself needs Garmin Connect; its outcomes do not. Run with build.sh --test.
(:test)
module VerifyTest {

    const ID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
    const T0 = 1788000000000l;

    function holding() as Void {
        Storage.clearValues();
        Custody.applyCustody({
            "custody" => "WATCH", "custodyAt" => (T0 + 1000l).toString(),
            "credential" => { "cardServiceId" => 1, "installationId" => ID, "countryCode" => "cz", "countryWindId" => 1 },
            "card" => { "number" => "1", "plan" => "", "holder" => "", "active" => true, "cardServiceId" => 1, "countryCode" => "cz", "countryWindId" => 1 },
            "verifiedAt" => T0.toString(), "fingerprint" => "x"
        });
        Custody.storeVerifyRecipe({ "url" => "https://h/x", "headers" => {}, "idField" => "currentVAPhoneInstallationId" });
    }

    (:test)
    function aMatchingAnswerRenewsTheLease(logger as Logger) as Boolean {
        holding();
        var outcome = Verify.apply(200, { "currentVAPhoneInstallationId" => ID.toUpper(), "other" => 1 }, T0 + 10l * 3600000l);
        Test.assertEqual(outcome, Verify.OUTCOME_VERIFIED);
        Test.assert(Custody.verifiedAt() == T0 + 10l * 3600000l);
        Test.assertEqual(Custody.verifyStatus(), 200);
        Test.assert(Custody.canShowCode(T0 + 50l * 3600000l));
        return true;
    }

    (:test)
    function anotherIdIsDrift(logger as Logger) as Boolean {
        holding();
        Test.assertEqual(Verify.apply(200, { "currentVAPhoneInstallationId" => "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb" }, T0 + 1000l), Verify.OUTCOME_DRIFT);
        Test.assert(Custody.hasDrifted());
        Test.assert(!Custody.canShowCode(T0 + 2000l));
        Test.assertEqual(Verify.apply(200, { "currentVAPhoneInstallationId" => ID }, T0 + 3000l), Verify.OUTCOME_VERIFIED);
        Test.assert(!Custody.hasDrifted());
        return true;
    }

    (:test)
    function anExpiredTokenIsReportedNotActedOn(logger as Logger) as Boolean {
        holding();
        Test.assertEqual(Verify.apply(401, null, T0 + 1000l), Verify.OUTCOME_STALE_TOKEN);
        Test.assertEqual(Custody.verifyStatus(), 401);
        Test.assertMessage(Custody.verifiedAt() == T0, "the lease is untouched");
        Test.assert(!Custody.hasDrifted());
        return true;
    }

    (:test)
    function noAnswerChangesNothing(logger as Logger) as Boolean {
        holding();
        Test.assertEqual(Verify.apply(-104, null, T0 + 1000l), Verify.OUTCOME_NO_ANSWER);
        Test.assertEqual(Verify.apply(500, "oops", T0 + 1000l), Verify.OUTCOME_NO_ANSWER);
        Test.assertEqual(Verify.apply(200, "not json", T0 + 1000l), Verify.OUTCOME_UNUSABLE);
        Test.assertEqual(Verify.apply(200, { "somethingElse" => ID }, T0 + 1000l), Verify.OUTCOME_UNUSABLE);
        Test.assertMessage(Custody.verifiedAt() == T0, "the lease is untouched");
        Test.assertEqual(Custody.verifyStatus(), 0);
        return true;
    }
}
