import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// The custody rules, driven the way PhoneLink drives them: dictionaries of
// the shape GarminSync builds, applied to a cleared Storage. Covers the
// stamp guard, the 48-hour lease, the attestation, the reclaim outbox, the
// revoke and the sign-out. Run with build.sh --test.
(:test)
module CustodyTest {

    const ID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
    // SHA-256 of the canonical id, as DeviceFingerprint.of computes it.
    const FINGERPRINT = "4242a3bcf13673bba791a95451c6edd9463f3d678a6dba4953a59d2d8112feae";
    const T0 = 1788000000000l;
    const HOUR = 3600000l;

    function fresh() as Void {
        Storage.clearValues();
    }

    function card() as Dictionary {
        return {
            "number" => "•••• 4821", "plan" => "Plus", "holder" => "Ada Lovelace", "active" => true,
            "cardServiceId" => 12345678, "countryCode" => "cz", "countryWindId" => 1
        };
    }

    function transfer(stamp as Long) as Dictionary {
        return {
            "protocol" => 3, "custody" => "WATCH", "custodyAt" => stamp.toString(), "transfer" => "WATCH",
            "credential" => {
                "cardServiceId" => 12345678, "installationId" => ID.toUpper(),
                "countryCode" => "cz", "countryWindId" => 1
            },
            "card" => card(), "verifiedAt" => T0.toString(), "fingerprint" => FINGERPRINT, "lang" => "en"
        };
    }

    function sync(stamp as Long, hasId as Boolean) as Dictionary {
        return { "protocol" => 3, "custody" => "PHONE", "custodyAt" => stamp.toString(), "card" => card(), "hasInstallationId" => hasId };
    }

    function attest(fingerprint as String, verifiedAt as Long) as Dictionary {
        return { "protocol" => 3, "attest" => "WATCH", "custody" => "WATCH", "custodyAt" => "1", "fingerprint" => fingerprint, "verifiedAt" => verifiedAt.toString() };
    }

    (:test)
    function theFingerprintIsTheSharedCores(logger as Logger) as Boolean {
        Test.assertMessage(Custody.fingerprintOf(ID).equals(FINGERPRINT), "lowercase id: " + Custody.fingerprintOf(ID));
        Test.assertMessage(Custody.fingerprintOf(ID.toUpper()).equals(FINGERPRINT), "the id is canonicalised before hashing");
        Test.assert(Custody.fingerprintMatches(FINGERPRINT.toUpper(), ID));
        Test.assert(!Custody.fingerprintMatches("ffff", ID));
        return true;
    }

    (:test)
    function aFreshWatchHoldsNothing(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.custody().equals("PHONE"));
        Test.assertEqual(Custody.custodyAt(), 0l);
        Test.assert(Custody.card() == null);
        Test.assert(Custody.installationId() == null);
        Test.assert(!Custody.hasDrifted());
        Test.assert(!Custody.isRevokeAcknowledged());
        Test.assert(!Custody.canShowCode(T0));
        return true;
    }

    (:test)
    function theTransferBringsTheIdAndStartsTheLease(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.applyCustody(transfer(T0 + 1000l)));
        Test.assert(Custody.isTransferred());
        Test.assertEqual(Custody.custodyAt(), T0 + 1000l);
        Test.assertMessage(ID.equals(Custody.installationId()), "the id is stored lowercase");
        Test.assertMessage(Custody.verifiedAt() == T0, "the lease runs from the phone's refresh time");
        Test.assertMessage(Custody.leaseExpiresAt() == T0 + 48l * HOUR, "48 hours from it");
        Test.assert(Custody.canShowCode(T0 + 47l * HOUR));
        Test.assertMessage(!Custody.canShowCode(T0 + 48l * HOUR), "the lease is 48 hours from the phone's refresh, not from arrival");
        var stored = Custody.card();
        Test.assert(stored != null && (stored as Dictionary).get("cardServiceId") == 12345678);
        return true;
    }

    (:test)
    function anOlderStampIsIgnored(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.applyCustody(transfer(T0 + 1000l)));
        Test.assertMessage(!Custody.applyCustody(sync(T0 + 500l, true)), "a stale reclaim does not take the card back");
        Test.assert(Custody.isTransferred());
        Test.assert(Custody.installationId() != null);
        Test.assertMessage(!Custody.applyCustody(transfer(T0 + 1000l)), "the same stamp again is a resend, not news");
        Test.assertMessage(!Custody.applyCustody({ "custody" => "PHONE" }), "no stamp, no instruction");
        return true;
    }

    (:test)
    function aMatchingAttestationRenewsTheLeaseForwardOnly(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(transfer(T0 + 1000l));
        Test.assert(Custody.applyAttestation(attest(FINGERPRINT, T0 + 30l * HOUR)));
        Test.assertMessage(Custody.verifiedAt() == T0 + 30l * HOUR, "a newer attestation moves the lease forward");
        Test.assert(Custody.canShowCode(T0 + 70l * HOUR));
        Test.assert(Custody.applyAttestation(attest(FINGERPRINT.toUpper(), T0 + 10l * HOUR)));
        Test.assertMessage(Custody.verifiedAt() == T0 + 30l * HOUR, "a replayed older attestation does not shorten the lease");
        return true;
    }

    (:test)
    function aForeignFingerprintIsDriftUntilAMatch(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(transfer(T0 + 1000l));
        Test.assert(Custody.applyAttestation(attest("0000000000000000000000000000000000000000000000000000000000000000", T0 + 2l * HOUR)));
        Test.assert(Custody.hasDrifted());
        Test.assertMessage(!Custody.canShowCode(T0 + 3l * HOUR), "no code while the registration is elsewhere");
        Test.assertMessage(Custody.verifiedAt() == T0, "a mismatch does not touch the lease time");
        Test.assert(Custody.applyAttestation(attest(FINGERPRINT, T0 + 4l * HOUR)));
        Test.assert(!Custody.hasDrifted());
        Test.assert(Custody.canShowCode(T0 + 5l * HOUR));
        return true;
    }

    (:test)
    function anAttestationWithoutAnIdHeldIsNothing(logger as Logger) as Boolean {
        fresh();
        Test.assert(!Custody.applyAttestation(attest(FINGERPRINT, T0)));
        Test.assert(!Custody.applyAttestation({ "attest" => "WATCH" }));
        return true;
    }

    (:test)
    function theReclaimMovesTheIdIntoTheOutbox(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(transfer(T0 + 1000l));
        Test.assert(Custody.applyCustody(sync(T0 + 2000l, false)));
        Test.assert(!Custody.isTransferred());
        Test.assert(Custody.custody().equals("PHONE"));
        Test.assertMessage(Custody.installationId() == null, "nothing left that draws a code");
        Test.assert(Custody.verifiedAt() == null);
        Test.assert(!Custody.canShowCode(T0 + 2000l));
        Test.assertMessage(ID.equals(Custody.returnOutbox()), "the id waits for the phone to accept it");
        Test.assertMessage(Custody.card() != null, "the card's face stays");
        Custody.clearReturnOutbox();
        Test.assert(Custody.returnOutbox() == null);
        return true;
    }

    (:test)
    function aRevokeLosesTheIdAndKeepsTheReason(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(transfer(T0 + 1000l));
        Test.assert(Custody.applyCustody({
            "custody" => "REVOKED", "custodyAt" => (T0 + 2000l).toString(),
            "reason" => "CARD_ELSEWHERE", "fingerprint" => "ffff"
        }));
        Test.assert(Custody.isRevoked());
        Test.assert(Custody.installationId() == null);
        Test.assert(Custody.returnOutbox() == null);
        Test.assert("CARD_ELSEWHERE".equals(Custody.revokeReason()));
        Test.assert(!Custody.isRevokeAcknowledged());
        Test.assertMessage(Custody.card() != null, "the public fields stay so the screen can explain itself");
        Custody.acknowledgeRevoke();
        Test.assert(Custody.isRevokeAcknowledged());
        Test.assertMessage(Custody.applyCustody(transfer(T0 + 3000l)), "a later transfer takes the card back");
        Test.assert(!Custody.isRevokeAcknowledged());
        Test.assert(Custody.revokeReason() == null);
        Test.assert(Custody.canShowCode(T0 + 3000l));
        return true;
    }

    (:test)
    function aSignOutClearsEverything(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(transfer(T0 + 1000l));
        Test.assert(Custody.applyCustody({ "custody" => "SIGNED_OUT", "custodyAt" => (T0 + 2000l).toString() }));
        Test.assert(Custody.isSignedOut());
        Test.assert(Custody.card() == null);
        Test.assert(Custody.installationId() == null);
        Test.assert(Custody.verifiedAt() == null);
        Test.assert(Custody.returnOutbox() == null);
        Test.assert(!Custody.hasDrifted());
        Test.assertMessage(Custody.custodyAt() == T0 + 2000l, "the stamp survives, so the old transfer cannot replay");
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
        Custody.applyCustody(transfer(T0 + 1000l));
        Test.assertMessage(Custody.photo() != null, "a transfer without a photo keeps the one held");
        Custody.applyCustody({ "custody" => "REVOKED", "custodyAt" => (T0 + 2000l).toString(), "reason" => "WITHDRAWN" });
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
        Custody.storeCardDetails("ACTIVE", 4, 6);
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
    function theWatchesOwnCheckRenewsTheLeaseForwardOnly(logger as Logger) as Boolean {
        fresh();
        Custody.applyCustody(transfer(T0 + 1000l));
        Custody.recordDrift();
        Test.assert(Custody.hasDrifted());
        Custody.recordVerification(T0 + 5l * HOUR);
        Test.assert(!Custody.hasDrifted());
        Test.assertMessage(Custody.verifiedAt() == T0 + 5l * HOUR, "the lease runs from the watch's own check");
        Custody.recordVerification(T0 + 2l * HOUR);
        Test.assertMessage(Custody.verifiedAt() == T0 + 5l * HOUR, "never backwards");
        return true;
    }

    (:test)
    function theVerifyRequestLivesUntilSignOut(logger as Logger) as Boolean {
        fresh();
        Test.assert(Custody.verifyRecipe() == null);
        Custody.storeVerifyRecipe({ "url" => "https://h/x", "headers" => { "Authorization" => "Bearer t" }, "idField" => "currentVAPhoneInstallationId" });
        Custody.setVerifyStatus(401);
        Test.assertEqual(Custody.verifyStatus(), 401);
        Custody.storeVerifyRecipe({ "url" => "https://h/y", "headers" => {}, "idField" => "f" });
        Test.assertMessage(Custody.verifyStatus() == 0, "a fresh request forgets the old token's status");
        Test.assert("https://h/y".equals((Custody.verifyRecipe() as Dictionary).get("url")));
        Custody.applyCustody({ "custody" => "SIGNED_OUT", "custodyAt" => (T0 + 3000l).toString() });
        Test.assert(Custody.verifyRecipe() == null);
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
