import Toybox.Lang;
import Toybox.Test;

// The visit code, against the vectors shared/.../code/VisitCodeTest.kt holds.
// Those were produced by a Python reimplementation checked byte for byte
// against codes read off the official app, so a match here means the Monkey C
// port draws the same code the phone would. Run with build.sh --test.
(:test)
module VisitCodeTest {

    const GUID = "00112233-4455-6677-8899-aabbccddeeff";

    function expectEqual(logger as Logger, actual as String, expected as String, what as String) as Void {
        if (!actual.equals(expected)) {
            logger.error(what + ": expected " + expected + " got " + actual);
            Test.assert(false);
        }
    }

    (:test)
    function matchesTheCzServerTimeVector(logger as Logger) as Boolean {
        var payload = VisitCode.generate(12345678, GUID, "cz", 1, 1788000000, true);
        expectEqual(logger, payload,
            "0112345678.63923596800.051034017000085068119102136153170187204221238255"
            + ".099122.1.077121074097052079120066113071054073109101070098100100103120057119061061:",
            "cz, server time");
        return true;
    }

    (:test)
    function matchesTheCzDeviceTimeVector(logger as Logger) as Boolean {
        var payload = VisitCode.generate(12345678, GUID, "cz", 1, 1788000005, false);
        expectEqual(logger, payload,
            "0112345678.63923596805.051034017000085068119102136153170187204221238255"
            + ".099122.0.115057074085052043120066113071052073097101057089100100103120057119061061:",
            "cz, device time");
        return true;
    }

    (:test)
    function matchesTheSkAllFfVector(logger as Logger) as Boolean {
        var payload = VisitCode.generate(99, "ffffffff-ffff-ffff-ffff-ffffffffffff", "sk", 2, 1000000000, true);
        expectEqual(logger, payload,
            "0299.63135596800.255255255255255255255255255255255255255255255255"
            + ".115107.1.047051043074109066102053080080102047102052109089070047107056057119061061:",
            "sk, all-ff guid");
        return true;
    }

    (:test)
    function theGuidBytesAreInDotNetOrder(logger as Logger) as Boolean {
        var bytes = VisitCode.netGuidBytes(GUID);
        var expected = [51, 34, 17, 0, 85, 68, 119, 102, 136, 153, 170, 187, 204, 221, 238, 255];
        Test.assertEqual(bytes.size(), 16);
        for (var i = 0; i < 16; i++) {
            Test.assertEqualMessage(bytes[i] & 0xFF, expected[i], "byte " + i);
        }
        return true;
    }

    (:test)
    function theCounterIsDotNetSeconds(logger as Logger) as Boolean {
        Test.assertEqual(VisitCode.counterFor(0), VisitCode.NET_EPOCH_OFFSET_SECONDS);
        return true;
    }

    (:test)
    function theCodeIsAlphanumericOnly(logger as Logger) as Boolean {
        // Digits, '.' and ':' only: what lets the symbol pack at 5.5 bits a
        // character and stay at version 6 on a 260px face.
        var payload = VisitCode.generate(12345678, GUID, "cz", 1, 1788000000, false);
        var chars = payload.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i].toNumber();
            Test.assertMessage((c >= 48 && c <= 57) || c == 46 || c == 58, "unexpected character " + chars[i]);
        }
        Test.assertEqual(chars[chars.size() - 1], ':');
        return true;
    }
}
