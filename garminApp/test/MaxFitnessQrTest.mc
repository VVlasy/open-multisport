import Toybox.Lang;
import Toybox.Test;

// The Max Fitness code, against the OpenSSL reference vector that
// shared/.../code/MaxFitnessQrTest.kt holds: with the same IV the watch must
// produce the phone's bytes exactly. Run with build.sh --test.
(:test)
module MaxFitnessQrTest {

    (:test)
    function spellsThePayloadAsJson(logger as Logger) as Boolean {
        Test.assertEqual(MaxFitnessQr.payload("123456", 1700000000000l), "{\"memberId\":123456,\"time\":1700000000000}");
        Test.assertEqual(MaxFitnessQr.payload("ab-12", 42l), "{\"memberId\":\"ab-12\",\"time\":42}");
        return true;
    }

    (:test)
    function encryptsToTheReferenceVector(logger as Logger) as Boolean {
        var iv = new [16]b;
        for (var i = 0; i < 16; i++) { iv[i] = i; }
        var qr = MaxFitnessQr.encrypt(MaxFitnessQr.payload("123456", 1700000000000l), iv);
        var expected = "AAECAwQFBgcICQoLDA0OD7QxIawwp1/kJmEpMRKcoT1ncwJigou9uGaTJ4tE7eu6N5a/I3R/pDTkngtBHmYzgXEcKH3tLcT1e69BrjfN9Gk=";
        if (!qr.equals(expected)) {
            logger.error("expected " + expected + " got " + qr);
            Test.assert(false);
        }
        return true;
    }

    (:test)
    function aFreshIvEveryCode(logger as Logger) as Boolean {
        var a = MaxFitnessQr.generate("123456", 1700000000000l);
        var b = MaxFitnessQr.generate("123456", 1700000000000l);
        Test.assert(!a.equals(b));
        Test.assertEqual(a.length(), 108);
        return true;
    }
}
