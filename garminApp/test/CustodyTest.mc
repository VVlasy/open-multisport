import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// The mirror's rules, driven the way PhoneLink drives them: dictionaries of
// the shape GarminSync builds, applied to a cleared Storage. Covers the sync
// that carries the card and its id, the stamp guard, the revoke, the
// sign-out, and a 1.2-era hand-off read as a sync. Run with build.sh --test.
(:test)
module CustodyTest {

    const ID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
    const T0 = 1788000000000l;
    const DAY = 24l * 3600000l;

    function fresh() as Void {
        Storage.clearValues();
    }

    function card() as Dictionary {
        return {
            "number" => "•••• 4821", "plan" => "Plus", "holder" => "Ada Lovelace", "active" => true,
            "cardServiceId" => 12345678, "countryCode" => "cz", "countryWindId" => 1
        };
    }

    function credential() as Dictionary {
        return {
            "cardServiceId" => 12345678, "installationId" => ID.toUpper(),
            "countryCode" => "cz", "countryWindId" => 1
        };
    }

    // What the phone sends on every sync: its stored stamp, the card, the id.
    function sync(stamp as Long) as Dictionary {
        return {
            "protocol" => 4, "custody" => "PHONE", "custodyAt" => stamp.toString(),
            "card" => card(), "credential" => credential(), "lang" => "en"
        };
    }

    (:test)
    function aFreshWatchHoldsNothing(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.custody().equals("PHONE"));
        Test.assertEqual(Custody.custodyAt(), 0l);
        Test.assert(Custody.card() == null);
        Test.assert(Custody.installationId() == null);
        Test.assert(!Custody.isRevokeAcknowledged());
        Test.assert(!Custody.canShowCode(T0));
        return true;
    }

    (:test)
    function aSyncBringsTheCardAndTheId(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.applyCustody(sync(T0 + 1000l)));
        Test.assertEqual(Custody.custodyAt(), T0 + 1000l);
        Test.assertMessage(ID.equals(Custody.installationId()), "the id is stored lowercase");
        var stored = Custody.card();
        Test.assert(stored != null && (stored as Dictionary).get("cardServiceId") == 12345678);
        Test.assert(Custody.canShowCode(T0 + 1000l));
        Test.assertMessage(Custody.canShowCode(T0 + 30l * DAY), "a mirror needs neither the phone nor a recent sync");
        return true;
    }

    (:test)
    function theSameStampStillRefreshesTheCard(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(sync(T0 + 1000l));
        var again = sync(T0 + 1000l);
        var newer = card();
        newer.put("plan", "Max");
        again.put("card", newer);
        Test.assertMessage(!Custody.applyCustody(again), "the phone's stored stamp is no state change");
        Test.assertMessage("Max".equals((Custody.card() as Dictionary).get("plan")), "but the card is taken afresh");
        return true;
    }

    (:test)
    function aSyncWithoutACredentialLeavesNothingToDrawFrom(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(sync(T0 + 1000l));
        var bare = sync(T0 + 1000l);
        bare.remove("credential");
        Custody.applyCustody(bare);
        Test.assert(Custody.installationId() == null);
        Test.assert(!Custody.canShowCode(T0 + 1000l));
        return true;
    }

    (:test)
    function anOlderRevokeIsIgnored(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(sync(T0 + 2000l));
        Test.assertMessage(!Custody.applyCustody({
            "custody" => "REVOKED", "custodyAt" => (T0 + 1000l).toString(), "reason" => "CARD_ELSEWHERE"
        }), "a resent old revoke does not undo a newer sync");
        Test.assert(Custody.custody().equals("PHONE"));
        Test.assert(Custody.canShowCode(T0 + 2000l));
        return true;
    }

    (:test)
    function aRevokeDropsTheIdAndKeepsTheReason(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(sync(T0 + 1000l));
        Test.assert(Custody.applyCustody({
            "custody" => "REVOKED", "custodyAt" => (T0 + 2000l).toString(), "reason" => "CARD_ELSEWHERE"
        }));
        Test.assert(Custody.isRevoked());
        Test.assert(Custody.installationId() == null);
        Test.assert("CARD_ELSEWHERE".equals(Custody.revokeReason()));
        Test.assert(!Custody.isRevokeAcknowledged());
        Test.assertMessage(Custody.card() != null, "the public fields stay so the screen can explain itself");
        Test.assertMessage(!Custody.applyCustody(sync(T0 + 2000l)), "a sync at the old stamp does not lift a revoke");
        Test.assert(Custody.isRevoked());
        Custody.acknowledgeRevoke();
        Test.assert(Custody.isRevokeAcknowledged());
        Test.assertMessage(Custody.applyCustody(sync(T0 + 3000l)), "a newer sync brings the card back");
        Test.assert(!Custody.isRevokeAcknowledged());
        Test.assert(Custody.revokeReason() == null);
        Test.assert(Custody.canShowCode(T0 + 3000l));
        return true;
    }

    (:test)
    function aSignOutClearsEverything(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(sync(T0 + 1000l));
        Test.assert(Custody.applyCustody({ "custody" => "SIGNED_OUT", "custodyAt" => (T0 + 2000l).toString() }));
        Test.assert(Custody.isSignedOut());
        Test.assert(Custody.card() == null);
        Test.assert(Custody.installationId() == null);
        Test.assert(!Custody.canShowCode(T0 + 2000l));
        Test.assertMessage(Custody.custodyAt() == T0 + 2000l, "the stamp survives, so an old sync cannot replay");
        Test.assertMessage(!Custody.applyCustody(sync(T0 + 1500l)), "and it does not");
        Test.assert(Custody.card() == null);
        return true;
    }

    (:test)
    function aHandOffFromA12PhoneIsReadAsASync(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.applyCustody({
            "protocol" => 3, "custody" => "WATCH", "custodyAt" => (T0 + 1000l).toString(), "transfer" => "WATCH",
            "credential" => credential(), "card" => card(), "verifiedAt" => T0.toString()
        }));
        Test.assert(Custody.custody().equals("PHONE"));
        Test.assert(ID.equals(Custody.installationId()));
        Test.assert(Custody.canShowCode(T0 + 1000l));
        return true;
    }

    (:test)
    function aHeldPhotoWithholdsTheCode(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(sync(T0 + 1000l));
        Custody.storeCardDetails("ACTIVE", 1, 7, "REJECTED");
        Test.assert(!Custody.canShowCode(T0 + 1000l));
        Custody.storeCardDetails("ACTIVE", 1, 7, "UNVERIFIED");
        Test.assert(!Custody.canShowCode(T0 + 1000l));
        Custody.storeCardDetails("ACTIVE", 1, 7, "VERIFIED");
        Test.assert(Custody.canShowCode(T0 + 1000l));
        return true;
    }

    (:test)
    function thePhotoIsKeptUntilSignOut(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.photo() == null);
        Custody.storePhoto([1, 2, 3, 4]b, 2, 2);
        Test.assertEqual((Custody.photo() as ByteArray).size(), 4);
        Test.assertEqual(Custody.photoWidth(), 2);
        Test.assertEqual(Custody.photoHeight(), 2);
        Custody.applyCustody(sync(T0 + 1000l));
        Test.assertMessage(Custody.photo() != null, "a sync without a photo keeps the one held");
        Custody.applyCustody({ "custody" => "REVOKED", "custodyAt" => (T0 + 2000l).toString(), "reason" => "NOT_SET_UP" });
        Test.assertMessage(Custody.photo() != null, "a revoke keeps the face, as it keeps the card's fields");
        Custody.applyCustody({ "custody" => "SIGNED_OUT", "custodyAt" => (T0 + 3000l).toString() });
        Test.assert(Custody.photo() == null);
        Test.assertEqual(Custody.photoWidth(), 0);
        return true;
    }

    (:test)
    function theArtAndTheDetailsLiveLikeThePhoto(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.art() == null);
        Test.assert(Custody.cardStatus() == null);
        Test.assertEqual(Custody.visitsLeft(), -1);
        Custody.storeArt([1, 2, 3, 4, 5, 6]b, 3, 2);
        Custody.storeCardDetails("ACTIVE", 4, 6, null);
        Test.assertEqual(Custody.artWidth(), 3);
        Test.assertEqual(Custody.artHeight(), 2);
        Test.assert("ACTIVE".equals(Custody.cardStatus()));
        Test.assertEqual(Custody.visitsUsed(), 4);
        Test.assertEqual(Custody.visitsLeft(), 6);
        Custody.applyCustody({ "custody" => "SIGNED_OUT", "custodyAt" => (T0 + 3000l).toString() });
        Test.assert(Custody.art() == null);
        Test.assert(Custody.cardStatus() == null);
        Test.assertEqual(Custody.visitsUsed(), -1);
        return true;
    }

    (:test)
    function retiredKeysAreDropped(logger as Logger) as Boolean {
        fresh();
        Storage.setValue("login", { "url" => "https://h/token" });
        Storage.setValue("verifiedAt", T0.toString());
        Custody.dropRetiredKeys();
        Test.assert(Storage.getValue("login") == null);
        Test.assert(Storage.getValue("verifiedAt") == null);
        return true;
    }

    (:test)
    function theDeviceIdIsMintedOnceAndKept(logger as Logger) as Boolean {
        fresh();
        var first = Custody.deviceId();
        Test.assert(first.find("garmin-") == 0);
        Test.assertEqual(first.length(), 7 + 24);
        Test.assert(first.equals(Custody.deviceId()));
        return true;
    }
}
