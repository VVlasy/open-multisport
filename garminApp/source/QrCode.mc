import Toybox.Lang;

// A QR encoder in Monkey C, ported line for line from iosApp/Shared/QRCodeEncoder.swift
// so the three watch platforms draw byte-identical modules.
//
// Connect IQ ships no barcode library, and the MultiSport visit code changes
// with the clock, so a bitmap rendered on the phone would be stale within
// seconds of arriving. The watch has to encode its own. ISO/IEC 18004,
// numeric / alphanumeric / byte modes, versions 1-40. The visit code is digits,
// '.' and ':' only - all inside the alphanumeric alphabet - so a 150-character
// code packs into version 6 (41x41), which is what makes it scannable on a
// 260px round display.
//
// Memory is the constraint on a watch: the module grid is a ByteArray rather
// than an Array of Booleans, and the mask search works in place.
module QrCode {

    // Error-correction levels, in declaration order; formatBits() maps them to
    // the spec's numbering.
    const LEVEL_L = 0;
    const LEVEL_M = 1;
    const LEVEL_Q = 2;
    const LEVEL_H = 3;

    const ALPHANUMERICS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

    // Check bytes per block, indexed by [level][version].
    const ECC_PER_BLOCK = [
        [0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28,
         28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        [0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26,
         26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
        [0, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26,
         30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        [0, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26,
         28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
    ];

    // Error-correction blocks, indexed by [level][version].
    const BLOCKS = [
        [0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7,
         8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
        [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14,
         16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49],
        [0, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21,
         20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68],
        [0, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25,
         25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81]
    ];

    const MODE_NUMERIC = 1;
    const MODE_ALPHANUMERIC = 2;
    const MODE_BYTE = 4;

    // The two bits the format information carries - not the declaration order.
    function formatBits(level as Number) as Number {
        if (level == LEVEL_L) { return 1; }
        if (level == LEVEL_M) { return 0; }
        if (level == LEVEL_Q) { return 3; }
        return 2;
    }

    // A rendered symbol: side length in modules and the row-major grid, one
    // byte per module, 1 for dark.
    class Symbol {
        var size as Number;
        var modules as ByteArray;

        function initialize(size as Number, modules as ByteArray) {
            self.size = size;
            self.modules = modules;
        }

        function isDark(x as Number, y as Number) as Boolean {
            return modules[y * size + x] != 0;
        }
    }

    // Returns null only when the text cannot fit a version-40 symbol.
    function encode(text as String, level as Number) as Symbol? {
        var segment = new Segment(text);
        var version = smallestVersion(segment, level);
        if (version == null) { return null; }
        var data = dataCodewords(segment, version, level);
        var interleaved = withErrorCorrection(data, version, level);
        var canvas = new Canvas(version);
        canvas.drawFunctionPatterns(level);
        canvas.drawCodewords(interleaved);
        canvas.applyBestMask(level);
        return new Symbol(canvas.size, canvas.modules);
    }

    // ── Segments ───────────────────────────────────────────────────────

    // Bits appended most significant first into a growable byte array.
    class BitBuffer {
        var bytes as ByteArray;
        var length as Number;

        function initialize() {
            bytes = new [0]b;
            length = 0;
        }

        function append(value as Number, count as Number) as Void {
            for (var shift = count - 1; shift >= 0; shift--) {
                if (length % 8 == 0) { bytes.add(0); }
                if (((value >> shift) & 1) == 1) {
                    bytes[length / 8] = bytes[length / 8] | (0x80 >> (length % 8));
                }
                length++;
            }
        }

        function appendBits(other as BitBuffer) as Void {
            for (var i = 0; i < other.length; i++) {
                append(other.bit(i) ? 1 : 0, 1);
            }
        }

        function bit(index as Number) as Boolean {
            return (bytes[index / 8] & (0x80 >> (index % 8))) != 0;
        }
    }

    // One segment covering the whole payload, in the narrowest mode that fits.
    class Segment {
        var mode as Number;
        var count as Number;
        var bits as BitBuffer;

        function initialize(text as String) {
            bits = new BitBuffer();
            var chars = text.toCharArray();
            var n = chars.size();

            if (isNumeric(chars)) {
                var i = 0;
                while (i + 3 <= n) {
                    bits.append(digit(chars[i]) * 100 + digit(chars[i + 1]) * 10 + digit(chars[i + 2]), 10);
                    i += 3;
                }
                var rest = n - i;
                if (rest == 1) { bits.append(digit(chars[i]), 4); }
                else if (rest == 2) { bits.append(digit(chars[i]) * 10 + digit(chars[i + 1]), 7); }
                mode = MODE_NUMERIC;
                count = n;
                return;
            }

            var values = alphanumericValues(chars);
            if (values != null) {
                var i = 0;
                while (i + 2 <= n) {
                    bits.append(values[i] * 45 + values[i + 1], 11);
                    i += 2;
                }
                if (i < n) { bits.append(values[i], 6); }
                mode = MODE_ALPHANUMERIC;
                count = n;
                return;
            }

            var utf8 = text.toUtf8Array();
            for (var i = 0; i < utf8.size(); i++) {
                bits.append(utf8[i], 8);
            }
            mode = MODE_BYTE;
            count = utf8.size();
        }

        // Width of the character-count field, which widens at versions 10 and 27.
        function countBits(version as Number) as Number {
            var tier = version <= 9 ? 0 : (version <= 26 ? 1 : 2);
            if (mode == MODE_NUMERIC) { return [10, 12, 14][tier]; }
            if (mode == MODE_ALPHANUMERIC) { return [9, 11, 13][tier]; }
            return [8, 16, 16][tier];
        }

        private function isNumeric(chars as Array<Char>) as Boolean {
            for (var i = 0; i < chars.size(); i++) {
                var c = chars[i].toNumber();
                if (c < 48 || c > 57) { return false; }
            }
            return chars.size() > 0;
        }

        private function digit(c as Char) as Number {
            return c.toNumber() - 48;
        }

        private function alphanumericValues(chars as Array<Char>) as Array<Number>? {
            var values = new [chars.size()] as Array<Number>;
            for (var i = 0; i < chars.size(); i++) {
                var index = ALPHANUMERICS.find(chars[i].toString());
                if (index == null) { return null; }
                values[i] = index;
            }
            return values;
        }
    }

    // ── Capacity and codewords ─────────────────────────────────────────

    // Modules a symbol has left for data once the function patterns are out.
    function rawDataModules(version as Number) as Number {
        var result = (16 * version + 128) * version + 64;
        if (version >= 2) {
            var alignments = version / 7 + 2;
            result -= (25 * alignments - 10) * alignments - 55;
            if (version >= 7) { result -= 36; }
        }
        return result;
    }

    function totalCodewords(version as Number) as Number {
        return rawDataModules(version) / 8;
    }

    function dataCodewordCount(version as Number, level as Number) as Number {
        return totalCodewords(version) - ECC_PER_BLOCK[level][version] * BLOCKS[level][version];
    }

    function smallestVersion(segment as Segment, level as Number) as Number? {
        for (var version = 1; version <= 40; version++) {
            var capacity = dataCodewordCount(version, level) * 8;
            var needed = 4 + segment.countBits(version) + segment.bits.length;
            if (needed <= capacity) { return version; }
        }
        return null;
    }

    function dataCodewords(segment as Segment, version as Number, level as Number) as ByteArray {
        var capacity = dataCodewordCount(version, level) * 8;
        var buffer = new BitBuffer();
        buffer.append(segment.mode, 4);
        buffer.append(segment.count, segment.countBits(version));
        buffer.appendBits(segment.bits);

        // Terminator, then pad to a whole codeword, then alternating filler.
        var terminator = capacity - buffer.length;
        if (terminator > 4) { terminator = 4; }
        buffer.append(0, terminator);
        buffer.append(0, (8 - buffer.length % 8) % 8);

        var codewords = new [capacity / 8]b;
        var filled = buffer.length / 8;
        for (var i = 0; i < filled; i++) {
            codewords[i] = buffer.bytes[i];
        }
        var filler = 0xEC;
        for (var i = filled; i < codewords.size(); i++) {
            codewords[i] = filler;
            filler = filler ^ (0xEC ^ 0x11);
        }
        return codewords;
    }

    // Splits the data into blocks, appends each block's Reed-Solomon check
    // bytes, and interleaves them the way the spec lays them out.
    function withErrorCorrection(data as ByteArray, version as Number, level as Number) as ByteArray {
        var blocks = BLOCKS[level][version];
        var eccLength = ECC_PER_BLOCK[level][version];
        var raw = totalCodewords(version);
        var shortBlocks = blocks - raw % blocks;
        var shortLength = raw / blocks;

        var divisor = reedSolomonDivisor(eccLength);
        var padded = new [blocks] as Array<ByteArray>;
        var cursor = 0;
        for (var index = 0; index < blocks; index++) {
            var dataLength = shortLength - eccLength + (index < shortBlocks ? 0 : 1);
            var chunk = data.slice(cursor, cursor + dataLength);
            cursor += dataLength;
            // Every block is one byte wide so the interleave walks them in
            // lockstep; a short block carries a hole at `dataLength`.
            var block = new [shortLength + 1]b;
            for (var i = 0; i < dataLength; i++) { block[i] = chunk[i]; }
            var remainder = reedSolomonRemainder(chunk, divisor);
            for (var i = 0; i < eccLength; i++) { block[shortLength + 1 - eccLength + i] = remainder[i]; }
            padded[index] = block;
        }

        var result = new [raw]b;
        var out = 0;
        for (var index = 0; index <= shortLength; index++) {
            for (var b = 0; b < blocks; b++) {
                if (index == shortLength - eccLength && b < shortBlocks) { continue; }
                result[out] = padded[b][index];
                out++;
            }
        }
        return result;
    }

    // ── Reed-Solomon over GF(256) ──────────────────────────────────────

    // Exp and log tables for the field, built on first use. A product done
    // as eight shift-and-xor steps tripped the watchdog on a real watch
    // ("Code Executed Too Long"): the 26-byte check sequence over 108 data
    // bytes is 2800 products, and the divisor another 676. Two lookups each.
    var _exp as Array<Number>? = null;   // exp[i] = 2^i, doubled past 255 so a sum of logs needs no modulo
    var _log as Array<Number>? = null;

    function gfTables() as Void {
        if (_exp != null) { return; }
        var exp = new [512] as Array<Number>;
        var log = new [256] as Array<Number>;
        var x = 1;
        for (var i = 0; i < 255; i++) {
            exp[i] = x;
            log[x] = i;
            x = x << 1;
            if (x >= 256) { x = x ^ 0x11D; }
        }
        for (var i = 255; i < 512; i++) { exp[i] = exp[i - 255]; }
        log[0] = 0;
        _exp = exp;
        _log = log;
    }

    // The generator polynomial for [degree] check bytes. The same for every
    // symbol of one version and level, so it is kept between codes.
    var _divisorDegree as Number = -1;
    var _divisor as ByteArray? = null;

    function reedSolomonDivisor(degree as Number) as ByteArray {
        if (_divisorDegree == degree) { return _divisor as ByteArray; }
        gfTables();
        var exp = _exp as Array<Number>;
        var log = _log as Array<Number>;
        var result = new [degree]b;
        result[degree - 1] = 1;
        var root = 1;
        for (var i = 0; i < degree; i++) {
            var logRoot = log[root];
            for (var index = 0; index < degree; index++) {
                var r = result[index];
                var product = r == 0 ? 0 : exp[log[r] + logRoot];
                result[index] = index + 1 < degree ? product ^ result[index + 1] : product;
            }
            root = exp[log[root] + 1];
        }
        _divisorDegree = degree;
        _divisor = result;
        return result;
    }

    function reedSolomonRemainder(data as ByteArray, divisor as ByteArray) as ByteArray {
        gfTables();
        var exp = _exp as Array<Number>;
        var log = _log as Array<Number>;
        var n = divisor.size();
        var result = new [n]b;
        for (var d = 0; d < data.size(); d++) {
            var factor = data[d] ^ result[0];
            for (var i = 0; i < n - 1; i++) { result[i] = result[i + 1]; }
            result[n - 1] = 0;
            if (factor != 0) {
                var logFactor = log[factor];
                for (var index = 0; index < n; index++) {
                    var dv = divisor[index];
                    if (dv != 0) { result[index] = result[index] ^ exp[log[dv] + logFactor]; }
                }
            }
        }
        return result;
    }

    // Product in GF(2^8) modulo x^8+x^4+x^3+x^2+1.
    function gfMultiply(x as Number, y as Number) as Number {
        if (x == 0 || y == 0) { return 0; }
        gfTables();
        return (_exp as Array<Number>)[(_log as Array<Number>)[x] + (_log as Array<Number>)[y]];
    }

    // ── Module placement ───────────────────────────────────────────────

    class Canvas {
        var version as Number;
        var size as Number;
        var modules as ByteArray;
        // Cells the data stream must skip and the mask must not touch.
        var isFunction as ByteArray;

        function initialize(version as Number) {
            self.version = version;
            size = version * 4 + 17;
            modules = new [size * size]b;
            isFunction = new [size * size]b;
        }

        private function set(x as Number, y as Number, dark as Boolean) as Void {
            modules[y * size + x] = dark ? 1 : 0;
        }

        private function setFunction(x as Number, y as Number, dark as Boolean) as Void {
            modules[y * size + x] = dark ? 1 : 0;
            isFunction[y * size + x] = 1;
        }

        function drawFunctionPatterns(level as Number) as Void {
            for (var index = 0; index < size; index++) {
                setFunction(6, index, index % 2 == 0);
                setFunction(index, 6, index % 2 == 0);
            }
            drawFinder(3, 3);
            drawFinder(size - 4, 3);
            drawFinder(3, size - 4);

            var positions = alignmentPositions(version);
            var n = positions.size();
            for (var i = 0; i < n; i++) {
                for (var j = 0; j < n; j++) {
                    var underFinder = (i == 0 && j == 0) || (i == 0 && j == n - 1) || (i == n - 1 && j == 0);
                    if (!underFinder) { drawAlignment(positions[i], positions[j]); }
                }
            }
            drawFormatBits(level, 0);
            drawVersionBits();
        }

        private function drawFinder(x as Number, y as Number) as Void {
            for (var dy = -4; dy <= 4; dy++) {
                for (var dx = -4; dx <= 4; dx++) {
                    var xx = x + dx;
                    var yy = y + dy;
                    if (xx < 0 || xx >= size || yy < 0 || yy >= size) { continue; }
                    var ring = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
                    setFunction(xx, yy, ring != 2 && ring != 4);
                }
            }
        }

        private function drawAlignment(x as Number, y as Number) as Void {
            for (var dy = -2; dy <= 2; dy++) {
                for (var dx = -2; dx <= 2; dx++) {
                    var ring = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
                    setFunction(x + dx, y + dy, ring != 1);
                }
            }
        }

        function drawFormatBits(level as Number, mask as Number) as Void {
            putFormatBits(modules, level, mask, true);
        }

        // The 15 format bits, twice, into [target]; [mark] also records
        // them as function modules, which only the symbol itself needs.
        private function putFormatBits(target as ByteArray, level as Number, mask as Number, mark as Boolean) as Void {
            var data = (formatBits(level) << 3) | mask;
            var remainder = data;
            for (var i = 0; i < 10; i++) {
                remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537);
            }
            var bits = ((data << 10) | remainder) ^ 0x5412;

            for (var index = 0; index <= 5; index++) { put(target, 8, index, bit(bits, index), mark); }
            put(target, 8, 7, bit(bits, 6), mark);
            put(target, 8, 8, bit(bits, 7), mark);
            put(target, 7, 8, bit(bits, 8), mark);
            for (var index = 9; index <= 14; index++) { put(target, 14 - index, 8, bit(bits, index), mark); }

            for (var index = 0; index <= 7; index++) { put(target, size - 1 - index, 8, bit(bits, index), mark); }
            for (var index = 8; index <= 14; index++) { put(target, 8, size - 15 + index, bit(bits, index), mark); }
            put(target, 8, size - 8, true, mark);
        }

        private function put(target as ByteArray, x as Number, y as Number, dark as Boolean, mark as Boolean) as Void {
            target[y * size + x] = dark ? 1 : 0;
            if (mark) { isFunction[y * size + x] = 1; }
        }

        private function drawVersionBits() as Void {
            if (version < 7) { return; }
            var remainder = version;
            for (var i = 0; i < 12; i++) {
                remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25);
            }
            var bits = (version << 12) | remainder;
            for (var index = 0; index < 18; index++) {
                var dark = bit(bits, index);
                var far = size - 11 + index % 3;
                var near = index / 3;
                setFunction(far, near, dark);
                setFunction(near, far, dark);
            }
        }

        // Walks the two-module-wide zigzag from the bottom right.
        function drawCodewords(codewords as ByteArray) as Void {
            var index = 0;
            var total = codewords.size() * 8;
            var right = size - 1;
            while (right >= 1) {
                if (right == 6) { right = 5; }
                for (var step = 0; step < size; step++) {
                    for (var offset = 0; offset < 2; offset++) {
                        var x = right - offset;
                        var upward = ((right + 1) & 2) == 0;
                        var y = upward ? size - 1 - step : step;
                        if (isFunction[y * size + x] != 0 || index >= total) { continue; }
                        set(x, y, bit(codewords[index >> 3], 7 - (index & 7)));
                        index++;
                    }
                }
                right -= 2;
            }
        }

        // Tries all eight masks and keeps the one the spec's penalty rules
        // like best. Each candidate is written once into a scratch grid, with
        // its own format bits, and scored there; the symbol is touched only
        // for the winner. The first version applied, scored and undid each
        // mask in place, with a call per module and an eleven-step probe at
        // every position for the finder-like rule - which the watchdog on a
        // real watch does not allow in one screen update.
        function applyBestMask(level as Number) as Void {
            var scratch = new [size * size]b;
            var best = 0;
            var bestPenalty = 0x7FFFFFFF;
            for (var mask = 0; mask < 8; mask++) {
                maskInto(scratch, mask);
                putFormatBits(scratch, level, mask, false);
                var penalty = penaltyScoreOf(scratch);
                if (penalty < bestPenalty) {
                    bestPenalty = penalty;
                    best = mask;
                }
            }
            maskInto(modules, best);
            drawFormatBits(level, best);
        }

        // [target] becomes the symbol with [mask] applied. Reading each cell
        // before writing it is what lets the symbol be its own target.
        private function maskInto(target as ByteArray, mask as Number) as Void {
            var n = size;
            for (var y = 0; y < n; y++) {
                var row = y * n;
                for (var x = 0; x < n; x++) {
                    var i = row + x;
                    var v = modules[i];
                    if (isFunction[i] == 0) {
                        var flip = false;
                        switch (mask) {
                            case 0: flip = (x + y) % 2 == 0; break;
                            case 1: flip = y % 2 == 0; break;
                            case 2: flip = x % 3 == 0; break;
                            case 3: flip = (x + y) % 3 == 0; break;
                            case 4: flip = (y / 2 + x / 3) % 2 == 0; break;
                            case 5: flip = x * y % 2 + x * y % 3 == 0; break;
                            case 6: flip = (x * y % 2 + x * y % 3) % 2 == 0; break;
                            default: flip = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
                        }
                        if (flip) { v = v ^ 1; }
                    }
                    target[i] = v;
                }
            }
        }

        private function bit(value as Number, index as Number) as Boolean {
            return ((value >> index) & 1) == 1;
        }

        // The four penalty rules from the spec, with its weights, over [m]:
        // runs of five or more (1), 2x2 blocks (2), the 1:1:3:1:1 run with
        // four light modules on one side that a reader could take for a
        // finder (3), and the dark-module balance (4). One pass along the
        // rows does 1, 2, 3 and the count for 4; one along the columns does
        // 1 and 3 again. Rule 3 reads an eleven-module window kept as bits,
        // compared to the two patterns as numbers.
        private function penaltyScoreOf(m as ByteArray) as Number {
            var n = size;
            var result = 0;
            var dark = 0;

            for (var y = 0; y < n; y++) {
                var row = y * n;
                var above = row - n;
                var runColor = 0;
                var runLength = 0;
                var window = 0;
                for (var x = 0; x < n; x++) {
                    var v = m[row + x];
                    dark += v;
                    if (v == runColor) {
                        runLength++;
                        if (runLength == 5) { result += 3; }
                        else if (runLength > 5) { result += 1; }
                    } else {
                        runColor = v;
                        runLength = 1;
                    }
                    window = ((window << 1) | v) & 0x7FF;
                    if (x >= 10 && (window == 0x5D0 || window == 0x05D)) { result += 40; }
                    if (y > 0 && x > 0
                        && v == m[row + x - 1] && v == m[above + x] && v == m[above + x - 1]) {
                        result += 3;
                    }
                }
            }

            for (var x = 0; x < n; x++) {
                var runColor = 0;
                var runLength = 0;
                var window = 0;
                for (var y = 0; y < n; y++) {
                    var v = m[y * n + x];
                    if (v == runColor) {
                        runLength++;
                        if (runLength == 5) { result += 3; }
                        else if (runLength > 5) { result += 1; }
                    } else {
                        runColor = v;
                        runLength = 1;
                    }
                    window = ((window << 1) | v) & 0x7FF;
                    if (y >= 10 && (window == 0x5D0 || window == 0x05D)) { result += 40; }
                }
            }

            var total = n * n;
            var deviation = ((dark * 20 - total * 10).abs() + total - 1) / total - 1;
            result += deviation * 10;
            return result;
        }
    }

    // Row and column centres of the alignment patterns.
    function alignmentPositions(version as Number) as Array<Number> {
        if (version <= 1) { return []; }
        var count = version / 7 + 2;
        var step = version == 32 ? 26 : (version * 4 + count * 2 + 1) / (count * 2 - 2) * 2;
        var result = new [count] as Array<Number>;
        var position = version * 4 + 10;
        for (var i = count - 1; i >= 1; i--) {
            result[i] = position;
            position -= step;
        }
        result[0] = 6;
        return result;
    }
}
