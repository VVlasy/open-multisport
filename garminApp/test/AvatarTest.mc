import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Test;

// The photo's pixel format and the painter. Run with build.sh --test.
(:test)
module AvatarTest {

    (:test)
    function rgb332StretchesEachChannel(logger as Logger) as Boolean {
        Test.assertEqual(Avatar.colorOf(0x00), 0x000000);
        Test.assertEqual(Avatar.colorOf(0xFF), 0xFFFFFF);
        Test.assertEqual(Avatar.colorOf(0xE0), 0xFF0000);
        Test.assertEqual(Avatar.colorOf(0x1C), 0x00FF00);
        Test.assertEqual(Avatar.colorOf(0x03), 0x0000FF);
        Test.assertEqual(Avatar.colorOf(0x24), 0x242400);
        return true;
    }

    (:test)
    function theArtIsPaintedWhole(logger as Logger) as Boolean {
        if (!Avatar.supported()) { return true; }
        var builder = new Avatar.Builder(new [30 * 20]b, 30, 20, false);
        while (!builder.step()) {}
        var surface = (builder.bitmap as Graphics.BufferedBitmapReference).get() as Graphics.BufferedBitmap;
        Test.assertEqual(surface.getWidth(), 30);
        Test.assertEqual(surface.getHeight(), 20);
        return true;
    }

    (:test)
    function theBuilderPaintsInSteps(logger as Logger) as Boolean {
        if (!Avatar.supported()) {
            logger.warning("no buffered bitmaps on this device");
            return true;
        }
        var side = 20;
        var bytes = new [side * side]b;
        for (var i = 0; i < bytes.size(); i++) { bytes[i] = 0xE0; }
        var builder = new Avatar.Builder(bytes, side, side, true);
        var steps = 0;
        while (!builder.step()) { steps++; Test.assert(steps < 10); }
        Test.assertMessage(steps == 2, "20 rows at 8 a step is three calls, the last returning true: " + steps);
        Test.assert(builder.bitmap != null);
        var surface = (builder.bitmap as Graphics.BufferedBitmapReference).get();
        Test.assert(surface != null);
        Test.assertEqual((surface as Graphics.BufferedBitmap).getWidth(), side);
        return true;
    }
}
