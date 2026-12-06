import Toybox.Graphics;
import Toybox.Lang;

// The member's photo on the wrist, and the card's art.
//
// Connect IQ gives a watch app no image decoder, and the phone SDKs carry
// byte arrays, so the phone sends the photo as raw pixels: one byte each,
// RGB332 (three bits of red and green, two of blue), a square of SIDE a
// side. 96x96 is 9 KB - under Storage's 32 KB per value, and a few seconds
// across Garmin Connect. Painting it is 9216 points, which the watchdog
// does not allow in one call, so Builder puts a few rows per call into an
// off-screen bitmap; from then on the card page is one scaled draw.
module Avatar {

    const SIDE = 96;
    const ROWS_PER_STEP = 8;

    function supported() as Boolean {
        return Graphics has :createBufferedBitmap;
    }

    // A cheap fingerprint of an image's bytes - its size and a sample of
    // its pixels - so a painted bitmap is kept across phone messages and
    // repainted only when the phone sent a different picture.
    function signature(bytes as ByteArray) as Number {
        var n = bytes.size();
        var h = n;
        if (n > 0) {
            var step = n / 32;
            if (step < 1) { step = 1; }
            for (var i = 0; i < n; i += step) { h = (h * 31 + bytes[i]) & 0xFFFFFF; }
        }
        return h;
    }

    // 0xRRGGBB for an RGB332 byte, each channel stretched to eight bits.
    function colorOf(b as Number) as Number {
        var r = ((b >> 5) & 7) * 255 / 7;
        var g = ((b >> 2) & 7) * 255 / 7;
        var bl = (b & 3) * 255 / 3;
        return (r << 16) | (g << 8) | bl;
    }

    class Builder {
        // The painted bitmap; complete once step() has returned true.
        var bitmap as Graphics.BufferedBitmapReference?;
        // Of the bytes it was painted from, so a change can be told.
        var signature as Number = 0;

        private var _bytes as ByteArray;
        private var _width as Number;
        private var _height as Number;
        private var _row as Number = 0;
        private var _circular as Boolean;

        // [circular] keeps the corners the background, for a face; the
        // card's art is painted whole.
        function initialize(bytes as ByteArray, width as Number, height as Number, circular as Boolean) {
            _bytes = bytes;
            _width = width;
            _height = height;
            _circular = circular;
            signature = Avatar.signature(bytes);
            var reference = Graphics.createBufferedBitmap({ :width => width, :height => height });
            var surface = reference.get();
            if (surface != null) {
                var dc = (surface as Graphics.BufferedBitmap).getDc();
                dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
                dc.clear();
            }
            bitmap = reference;
        }

        // A few rows, clipped to the inscribed circle: the corners stay the
        // background, so the face is round on the page without a mask.
        function step() as Boolean {
            var reference = bitmap;
            var surface = reference != null ? reference.get() : null;
            if (surface == null) { return true; }
            var dc = (surface as Graphics.BufferedBitmap).getDc();
            var end = _row + ROWS_PER_STEP;
            if (end > _height) { end = _height; }
            var cx = _width / 2;
            var cy = _height / 2;
            var radius = _width < _height ? cx : cy;
            var r2 = radius * radius;
            var bytes = _bytes;
            for (var y = _row; y < end; y++) {
                var dy = y - cy;
                var row = y * _width;
                for (var x = 0; x < _width; x++) {
                    var dx = x - cx;
                    if (_circular && dx * dx + dy * dy > r2) { continue; }
                    var i = row + x;
                    if (i >= bytes.size()) { break; }
                    dc.setColor(colorOf(bytes[i]), Graphics.COLOR_TRANSPARENT);
                    dc.drawPoint(x, y);
                }
            }
            _row = end;
            return _row >= _height;
        }
    }
}
