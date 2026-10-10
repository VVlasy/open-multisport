import Toybox.Lang;
import Toybox.Test;

// The QR encoder against the Swift one it was ported from. The expected
// numbers come from iosApp/Shared/QRCodeEncoder.swift run on the same
// payloads with the mask forced to QrCode.MASK, the one mask the watch
// draws: the symbol's side, its count of dark modules, and a digest of the
// whole grid in row-major order, h = (h * 31 + dark) & 0xFFFFFF. Three
// numbers agreeing across 1369 modules is, for practical purposes, the same
// symbol - and the same symbol is the point: the watch must draw what the
// phone would, mask aside.
(:test)
module QrCodeTest {

    const VISIT_CODE = "0112345678.63923596800.051034017000085068119102136153170187204221238255"
        + ".099122.1.077121074097052079120066113071054073109101070098100100103120057119061061:";

    // [size, dark modules, digest]
    function digest(symbol as QrCode.Symbol) as Array<Number> {
        var h = 0;
        var dark = 0;
        for (var y = 0; y < symbol.size; y++) {
            for (var x = 0; x < symbol.size; x++) {
                var d = symbol.isDark(x, y) ? 1 : 0;
                dark += d;
                h = (h * 31 + d) & 0xFFFFFF;
            }
        }
        return [symbol.size, dark, h];
    }

    function expectSymbol(logger as Logger, text as String, level as Number, size as Number, dark as Number, hash as Number) as Void {
        var symbol = QrCode.encode(text, level);
        Test.assertMessage(symbol != null, "no symbol for " + text);
        var got = digest(symbol as QrCode.Symbol);
        if (got[0] != size || got[1] != dark || got[2] != hash) {
            logger.error("expected size " + size + " dark " + dark + " digest " + hash
                + ", got size " + got[0] + " dark " + got[1] + " digest " + got[2]);
            Test.assert(false);
        }
    }

    (:test)
    function theVisitCodeAtLevelLMatchesTheSwiftEncoder(logger as Logger) as Boolean {
        // What CardView draws: version 5, 37 modules a side.
        expectSymbol(logger, VISIT_CODE, QrCode.LEVEL_L, 37, 726, 11312954);
        return true;
    }

    (:test)
    function theVisitCodeAtLevelMMatchesTheSwiftEncoder(logger as Logger) as Boolean {
        // What the Apple screens draw: version 6, 41 a side.
        expectSymbol(logger, VISIT_CODE, QrCode.LEVEL_M, 41, 838, 4154588);
        return true;
    }

    (:test)
    function alphanumericModeMatchesTheSwiftEncoder(logger as Logger) as Boolean {
        expectSymbol(logger, "HELLO WORLD", QrCode.LEVEL_M, 21, 222, 14049520);
        return true;
    }

    (:test)
    function numericModeMatchesTheSwiftEncoder(logger as Logger) as Boolean {
        expectSymbol(logger, "0123456789", QrCode.LEVEL_L, 21, 218, 6344474);
        return true;
    }

    (:test)
    function byteModeMatchesTheSwiftEncoder(logger as Logger) as Boolean {
        expectSymbol(logger, "hello, world", QrCode.LEVEL_Q, 25, 320, 537628);
        return true;
    }

    (:test)
    function aVersionWithVersionBitsMatchesTheSwiftEncoder(logger as Logger) as Boolean {
        // 180 characters at level H: version 11, which carries the version
        // information blocks that versions below 7 do not.
        var text = "";
        for (var i = 0; i < 18; i++) { text += "ABCDEFGHIJ"; }
        expectSymbol(logger, text, QrCode.LEVEL_H, 61, 1844, 11823940);
        return true;
    }

    (:test)
    function theJobStepsToTheSameSymbolInBoundedSteps(logger as Logger) as Boolean {
        // What CardView does from its timer: one step per tick. The visit
        // code takes a dozen or so; a single step is the unit the watchdog
        // budget is spent in, so the count is pinned too.
        var job = new QrCode.Job(VISIT_CODE, QrCode.LEVEL_L);
        var steps = 0;
        while (!job.step()) { steps++; Test.assertMessage(steps < 60, "the job does not finish"); }
        Test.assertMessage(steps >= 5 && steps <= 25, "unexpected step count " + steps);
        Test.assertEqual(job.steps, steps + 1);
        var symbol = job.symbol as QrCode.Symbol;
        var got = digest(symbol);
        Test.assertMessage(got[0] == 37 && got[1] == 726 && got[2] == 11312954, "stepped symbol differs from encode()");
        return true;
    }

    (:test)
    function theRunsAreTheGrid(logger as Logger) as Boolean {
        // The screen draws runs, not modules; rebuilt from them, the grid
        // must be the grid.
        var symbol = QrCode.encode(VISIT_CODE, QrCode.LEVEL_L) as QrCode.Symbol;
        var rebuilt = new [symbol.size * symbol.size]b;
        var runs = symbol.runs;
        Test.assertEqual(runs.size() % 3, 0);
        for (var k = 0; k < runs.size(); k += 3) {
            var x = runs[k]; var y = runs[k + 1]; var len = runs[k + 2];
            Test.assert(len > 0 && x + len <= symbol.size);
            for (var i = 0; i < len; i++) { rebuilt[y * symbol.size + x + i] = 1; }
        }
        for (var i = 0; i < rebuilt.size(); i++) {
            Test.assertMessage(rebuilt[i] == symbol.modules[i], "module " + i + " differs");
        }
        return true;
    }

    (:test)
    function tooMuchTextIsNullNotACrash(logger as Logger) as Boolean {
        var text = "";
        for (var i = 0; i < 800; i++) { text += "0123456789"; }
        Test.assert(QrCode.encode(text, QrCode.LEVEL_H) == null);
        return true;
    }
}
