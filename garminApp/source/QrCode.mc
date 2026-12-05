import Toybox.Lang;

// A QR encoder in Monkey C, ported from iosApp/Shared/QRCodeEncoder.swift:
// ISO/IEC 18004, numeric / alphanumeric / byte modes, versions 1-40.
//
// Connect IQ ships no barcode library, and the MultiSport visit code changes
// with the clock, so a bitmap rendered on the phone would be stale within
// seconds of arriving. The watch has to encode its own. The visit code is
// digits, '.' and ':' only - all inside the alphanumeric alphabet - so a
// 150-character code packs into version 5 (37x37) at level L, which is what
// makes it scannable on a 260px round display.
//
// Two things about a real watch shape this file, neither of which the
// simulator enforces:
//
// - The watchdog. A callback that runs too long is killed ("Code Executed
//   Too Long"), and the budget is a fraction of a whole symbol: an epix 2
//   died twice drawing the first code, once in the field arithmetic and once
//   in the Reed-Solomon remainder after that was table-driven. So the encode
//   is a Job that does one bounded step per call - a few hundred cells or a
//   few dozen data bytes - and CardView drives it from a timer, drawing the
//   last finished symbol meanwhile. encode() runs the steps back to back for
//   the tests and the simulator.
// - One mask. The spec's search tries all eight masks and scores each, which
//   is most of an encode and far beyond the budget. The watch draws mask 0,
//   the checkerboard: over 400 synthetic visit codes it had the lowest mean
//   and worst penalty of the eight and was the search's own choice in half
//   of them. Any mask decodes; the format bits say which. The Swift encoder
//   takes a forced mask so QrCodeTest can still hold it to the same modules.
//
// Memory is the other constraint: the module grid is a ByteArray rather than
// an Array of Booleans, and bits are packed through an integer accumulator
// rather than appended one at a time.
module QrCode {

    // Error-correction levels, in declaration order; formatBits() maps them to
    // the spec's numbering.
    const LEVEL_L = 0;
    const LEVEL_M = 1;
    const LEVEL_Q = 2;
    const LEVEL_H = 3;

    // The mask every symbol gets. See the note above.
    const MASK = 0;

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

    // Work per step, chosen so each stays well inside the watchdog: data bytes
    // of Reed-Solomon (each is one pass over the check sequence), column
    // pairs of placement (each two columns of modules) and rows of masking.
    const RS_BYTES_PER_STEP = 36;
    const COLUMN_PAIRS_PER_STEP = 6;
    const ROWS_PER_STEP = 13;

    // The two bits the format information carries - not the declaration order.
    function formatBits(level as Number) as Number {
        if (level == LEVEL_L) { return 1; }
        if (level == LEVEL_M) { return 0; }
        if (level == LEVEL_Q) { return 3; }
        return 2;
    }

    // A rendered symbol: side length in modules, the row-major grid with one
    // byte per module (1 for dark), and the dark runs of every row as
    // (x, y, length) triplets - what the screen draws, one rectangle each.
    class Symbol {
        var size as Number;
        var modules as ByteArray;
        var runs as Array<Number>;

        function initialize(size as Number, modules as ByteArray, runs as Array<Number>) {
            self.size = size;
            self.modules = modules;
            self.runs = runs;
        }

        function isDark(x as Number, y as Number) as Boolean {
            return modules[y * size + x] != 0;
        }
    }

    // Every step at once. Null only when the text cannot fit a version-40
    // symbol. For tests and the simulator; a watch uses a Job directly.
    function encode(text as String, level as Number) as Symbol? {
        var job = new Job(text, level);
        while (!job.step()) {}
        return job.symbol;
    }

    // ── Capacity ───────────────────────────────────────────────────────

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

    // The alphanumeric alphabet's value for a character, or -1. By character
    // code rather than a search of the alphabet string: this runs once per
    // character of the payload.
    function alphanumericValue(c as Char) as Number {
        var code = c.toNumber();
        if (code >= 48 && code <= 57) { return code - 48; }
        if (code >= 65 && code <= 90) { return code - 55; }
        switch (code) {
            case 32: return 36;
            case 36: return 37;
            case 37: return 38;
            case 42: return 39;
            case 43: return 40;
            case 45: return 41;
            case 46: return 42;
            case 47: return 43;
            case 58: return 44;
            default: return -1;
        }
    }

    // Row and column centres of the alignment patterns.
    function alignmentPositions(version as Number) as Array<Number> {
        if (version <= 1) { return [] as Array<Number>; }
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

    // ── Reed-Solomon over GF(256) ──────────────────────────────────────

    // Exp and log tables for the field, built on first use: a product is two
    // lookups. exp is doubled past 255 so a sum of logs needs no modulo.
    var _exp as Array<Number>? = null;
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

    // Product in GF(2^8) modulo x^8+x^4+x^3+x^2+1.
    function gfMultiply(x as Number, y as Number) as Number {
        if (x == 0 || y == 0) { return 0; }
        gfTables();
        return (_exp as Array<Number>)[(_log as Array<Number>)[x] + (_log as Array<Number>)[y]];
    }

    // The generator polynomial for [degree] check bytes, highest power first
    // with the leading 1 left out. The same for every symbol of one version
    // and level, so it is kept between codes.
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

    // The check bytes for [data]: synthetic division of data·x^n by the
    // generator, in one pass, for the tests. A Job does the same division a
    // few data bytes at a time.
    function reedSolomonRemainder(data as ByteArray, divisor as ByteArray) as ByteArray {
        var n = divisor.size();
        var ext = new [data.size() + n]b;
        for (var i = 0; i < data.size(); i++) { ext[i] = data[i]; }
        divideInto(ext, divisor, 0, data.size());
        return ext.slice(data.size(), data.size() + n);
    }

    // Data bytes [from, to) of the synthetic division over [ext], whose tail
    // of divisor.size() bytes ends up as the remainder once every data byte
    // has been through.
    function divideInto(ext as ByteArray, divisor as ByteArray, from as Number, to as Number) as Void {
        gfTables();
        var exp = _exp as Array<Number>;
        var log = _log as Array<Number>;
        var n = divisor.size();
        for (var i = from; i < to; i++) {
            var factor = ext[i];
            if (factor == 0) { continue; }
            var logFactor = log[factor];
            var base = i + 1;
            for (var j = 0; j < n; j++) {
                var dv = divisor[j];
                if (dv != 0) { ext[base + j] = ext[base + j] ^ exp[log[dv] + logFactor]; }
            }
        }
    }

    // ── The job ────────────────────────────────────────────────────────

    const PHASE_DATA = 0;
    const PHASE_ECC_SETUP = 1;
    const PHASE_ECC = 2;
    const PHASE_INTERLEAVE = 3;
    const PHASE_PATTERNS = 4;
    const PHASE_PLACE = 5;
    const PHASE_MASK = 6;
    const PHASE_DONE = 7;

    class Job {
        // The result, once step() has returned true; null then means the
        // text does not fit a version-40 symbol.
        var symbol as Symbol?;
        // How many steps it took, for the log.
        var steps as Number = 0;

        private var _text as String;
        private var _level as Number;
        private var _phase as Number = PHASE_DATA;

        private var _version as Number = 0;
        private var _size as Number = 0;
        private var _data as ByteArray?;        // the data codewords
        private var _codewords as ByteArray?;   // data and check bytes, interleaved

        // Reed-Solomon, block by block.
        private var _blocks as Number = 0;
        private var _eccLength as Number = 0;
        private var _shortBlocks as Number = 0;
        private var _shortLength as Number = 0;
        private var _padded as Array<ByteArray>?;
        private var _block as Number = 0;
        private var _cursor as Number = 0;      // into _data
        private var _ext as ByteArray?;         // the block under division
        private var _blockLength as Number = 0; // its data bytes
        private var _rsIndex as Number = 0;

        // The grid.
        private var _modules as ByteArray?;
        private var _isFunction as ByteArray?;
        private var _right as Number = 0;       // placement: the column pair in hand
        private var _bitIndex as Number = 0;
        private var _row as Number = 0;         // masking
        private var _runs as Array<Number>?;

        function initialize(text as String, level as Number) {
            _text = text;
            _level = level;
        }

        // One bounded piece of the encode. True once there is nothing left.
        function step() as Boolean {
            steps++;
            switch (_phase) {
                case PHASE_DATA: return stepData();
                case PHASE_ECC_SETUP: return stepEccSetup();
                case PHASE_ECC: return stepEcc();
                case PHASE_INTERLEAVE: return stepInterleave();
                case PHASE_PATTERNS: return stepPatterns();
                case PHASE_PLACE: return stepPlace();
                case PHASE_MASK: return stepMask();
                default: return true;
            }
        }

        // ── Data codewords ─────────────────────────────────────────

        private var _out as ByteArray?;
        private var _outPos as Number = 0;
        private var _acc as Number = 0;
        private var _accBits as Number = 0;

        // Appends [count] bits of [value], most significant first, to the
        // codewords through an integer accumulator: whole bytes leave it as
        // they fill. count is at most 16 and the accumulator holds under 8
        // bits between calls, so nothing nears the sign bit.
        private function push(value as Number, count as Number) as Void {
            _acc = (_acc << count) | value;
            _accBits += count;
            var out = _out as ByteArray;
            while (_accBits >= 8) {
                out[_outPos] = (_acc >> (_accBits - 8)) & 0xFF;
                _outPos++;
                _accBits -= 8;
            }
            _acc = _acc & ((1 << _accBits) - 1);
        }

        private function stepData() as Boolean {
            var chars = _text.toCharArray();
            var n = chars.size();

            // The narrowest mode that holds every character, and the bit
            // length that mode gives the payload.
            var mode = MODE_NUMERIC;
            var utf8 = null;
            var count = n;
            var bitLength = 0;
            for (var i = 0; i < n && mode == MODE_NUMERIC; i++) {
                var code = chars[i].toNumber();
                if (code < 48 || code > 57) { mode = MODE_ALPHANUMERIC; }
            }
            if (n == 0) { mode = MODE_ALPHANUMERIC; }
            if (mode == MODE_ALPHANUMERIC) {
                for (var i = 0; i < n && mode == MODE_ALPHANUMERIC; i++) {
                    if (alphanumericValue(chars[i]) < 0) { mode = MODE_BYTE; }
                }
            }
            if (mode == MODE_NUMERIC) {
                bitLength = 10 * (n / 3) + [0, 4, 7][n % 3];
            } else if (mode == MODE_ALPHANUMERIC) {
                bitLength = 11 * (n / 2) + 6 * (n % 2);
            } else {
                utf8 = _text.toUtf8Array();
                count = utf8.size();
                bitLength = 8 * count;
            }

            // The smallest version with room for header and payload.
            var version = 0;
            for (var v = 1; v <= 40 && version == 0; v++) {
                if (4 + countBits(mode, v) + bitLength <= dataCodewordCount(v, _level) * 8) { version = v; }
            }
            if (version == 0) {
                symbol = null;
                _phase = PHASE_DONE;
                return true;
            }
            _version = version;
            _size = version * 4 + 17;

            var capacity = dataCodewordCount(version, _level) * 8;
            _out = new [capacity / 8]b;
            push(mode, 4);
            push(count, countBits(mode, version));
            if (mode == MODE_NUMERIC) {
                var i = 0;
                while (i + 3 <= n) {
                    push((chars[i].toNumber() - 48) * 100 + (chars[i + 1].toNumber() - 48) * 10 + chars[i + 2].toNumber() - 48, 10);
                    i += 3;
                }
                var rest = n - i;
                if (rest == 1) { push(chars[i].toNumber() - 48, 4); }
                else if (rest == 2) { push((chars[i].toNumber() - 48) * 10 + chars[i + 1].toNumber() - 48, 7); }
            } else if (mode == MODE_ALPHANUMERIC) {
                var i = 0;
                while (i + 2 <= n) {
                    push(alphanumericValue(chars[i]) * 45 + alphanumericValue(chars[i + 1]), 11);
                    i += 2;
                }
                if (i < n) { push(alphanumericValue(chars[i]), 6); }
            } else {
                var bytes = utf8 as Array<Number>;
                for (var i = 0; i < bytes.size(); i++) { push(bytes[i], 8); }
            }

            // Terminator, then pad to a whole codeword, then alternating filler.
            var used = _outPos * 8 + _accBits;
            var terminator = capacity - used;
            if (terminator > 4) { terminator = 4; }
            push(0, terminator);
            if (_accBits > 0) { push(0, 8 - _accBits); }
            var out = _out as ByteArray;
            var filler = 0xEC;
            for (var i = _outPos; i < out.size(); i++) {
                out[i] = filler;
                filler = filler ^ (0xEC ^ 0x11);
            }
            _data = out;
            _out = null;
            _phase = PHASE_ECC_SETUP;
            return false;
        }

        // Width of the character-count field, which widens at versions 10 and 27.
        private function countBits(mode as Number, version as Number) as Number {
            var tier = version <= 9 ? 0 : (version <= 26 ? 1 : 2);
            if (mode == MODE_NUMERIC) { return [10, 12, 14][tier]; }
            if (mode == MODE_ALPHANUMERIC) { return [9, 11, 13][tier]; }
            return [8, 16, 16][tier];
        }

        // ── Error correction ───────────────────────────────────────

        private function stepEccSetup() as Boolean {
            _blocks = BLOCKS[_level][_version];
            _eccLength = ECC_PER_BLOCK[_level][_version];
            var raw = totalCodewords(_version);
            _shortBlocks = _blocks - raw % _blocks;
            _shortLength = raw / _blocks;
            _padded = new [_blocks] as Array<ByteArray>;
            _block = 0;
            _cursor = 0;
            // Builds the generator the first time a size is seen; a step of
            // its own because that is 676 field products for 26 check bytes.
            reedSolomonDivisor(_eccLength);
            _phase = PHASE_ECC;
            return false;
        }

        // A few data bytes of one block's division per call; a block's check
        // bytes are the tail of its working array once every data byte is in.
        private function stepEcc() as Boolean {
            var data = _data as ByteArray;
            var divisor = reedSolomonDivisor(_eccLength);
            if (_ext == null) {
                _blockLength = _shortLength - _eccLength + (_block < _shortBlocks ? 0 : 1);
                var ext = new [_blockLength + _eccLength]b;
                for (var i = 0; i < _blockLength; i++) { ext[i] = data[_cursor + i]; }
                _ext = ext;
                _rsIndex = 0;
            }
            var ext = _ext as ByteArray;
            var to = _rsIndex + RS_BYTES_PER_STEP;
            if (to > _blockLength) { to = _blockLength; }
            divideInto(ext, divisor, _rsIndex, to);
            _rsIndex = to;
            if (_rsIndex < _blockLength) { return false; }

            // Every block is one byte wide so the interleave walks them in
            // lockstep; a short block carries a hole at its data length.
            var block = new [_shortLength + 1]b;
            for (var i = 0; i < _blockLength; i++) { block[i] = data[_cursor + i]; }
            for (var i = 0; i < _eccLength; i++) { block[_shortLength + 1 - _eccLength + i] = ext[_blockLength + i]; }
            (_padded as Array<ByteArray>)[_block] = block;
            _cursor += _blockLength;
            _ext = null;
            _block++;
            if (_block < _blocks) { return false; }
            _phase = PHASE_INTERLEAVE;
            return false;
        }

        private function stepInterleave() as Boolean {
            var padded = _padded as Array<ByteArray>;
            var raw = totalCodewords(_version);
            var result = new [raw]b;
            var out = 0;
            for (var index = 0; index <= _shortLength; index++) {
                for (var b = 0; b < _blocks; b++) {
                    if (index == _shortLength - _eccLength && b < _shortBlocks) { continue; }
                    result[out] = padded[b][index];
                    out++;
                }
            }
            _codewords = result;
            _padded = null;
            _data = null;
            _phase = PHASE_PATTERNS;
            return false;
        }

        // ── The grid ───────────────────────────────────────────────

        private function set(x as Number, y as Number, dark as Boolean) as Void {
            (_modules as ByteArray)[y * _size + x] = dark ? 1 : 0;
        }

        private function setFunction(x as Number, y as Number, dark as Boolean) as Void {
            var i = y * _size + x;
            (_modules as ByteArray)[i] = dark ? 1 : 0;
            (_isFunction as ByteArray)[i] = 1;
        }

        // Finders, timing, alignment, format and version information. The
        // format bits are for MASK, the one mask every symbol gets.
        private function stepPatterns() as Boolean {
            var size = _size;
            _modules = new [size * size]b;
            _isFunction = new [size * size]b;
            for (var index = 0; index < size; index++) {
                setFunction(6, index, index % 2 == 0);
                setFunction(index, 6, index % 2 == 0);
            }
            drawFinder(3, 3);
            drawFinder(size - 4, 3);
            drawFinder(3, size - 4);

            var positions = alignmentPositions(_version);
            var n = positions.size();
            for (var i = 0; i < n; i++) {
                for (var j = 0; j < n; j++) {
                    var underFinder = (i == 0 && j == 0) || (i == 0 && j == n - 1) || (i == n - 1 && j == 0);
                    if (!underFinder) { drawAlignment(positions[i], positions[j]); }
                }
            }
            drawFormatBits();
            drawVersionBits();

            _right = size - 1;
            _bitIndex = 0;
            _phase = PHASE_PLACE;
            return false;
        }

        private function drawFinder(x as Number, y as Number) as Void {
            for (var dy = -4; dy <= 4; dy++) {
                for (var dx = -4; dx <= 4; dx++) {
                    var xx = x + dx;
                    var yy = y + dy;
                    if (xx < 0 || xx >= _size || yy < 0 || yy >= _size) { continue; }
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

        private function drawFormatBits() as Void {
            var size = _size;
            var data = (formatBits(_level) << 3) | MASK;
            var remainder = data;
            for (var i = 0; i < 10; i++) {
                remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537);
            }
            var bits = ((data << 10) | remainder) ^ 0x5412;

            for (var index = 0; index <= 5; index++) { setFunction(8, index, bit(bits, index)); }
            setFunction(8, 7, bit(bits, 6));
            setFunction(8, 8, bit(bits, 7));
            setFunction(7, 8, bit(bits, 8));
            for (var index = 9; index <= 14; index++) { setFunction(14 - index, 8, bit(bits, index)); }

            for (var index = 0; index <= 7; index++) { setFunction(size - 1 - index, 8, bit(bits, index)); }
            for (var index = 8; index <= 14; index++) { setFunction(8, size - 15 + index, bit(bits, index)); }
            setFunction(8, size - 8, true);
        }

        private function drawVersionBits() as Void {
            if (_version < 7) { return; }
            var remainder = _version;
            for (var i = 0; i < 12; i++) {
                remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25);
            }
            var bits = (_version << 12) | remainder;
            for (var index = 0; index < 18; index++) {
                var dark = bit(bits, index);
                var far = _size - 11 + index % 3;
                var near = index / 3;
                setFunction(far, near, dark);
                setFunction(near, far, dark);
            }
        }

        private function bit(value as Number, index as Number) as Boolean {
            return ((value >> index) & 1) == 1;
        }

        // The two-module-wide zigzag from the bottom right, a few column
        // pairs per call.
        private function stepPlace() as Boolean {
            var size = _size;
            var modules = _modules as ByteArray;
            var isFunction = _isFunction as ByteArray;
            var codewords = _codewords as ByteArray;
            var total = codewords.size() * 8;
            var index = _bitIndex;
            var right = _right;
            var pairs = 0;
            while (right >= 1 && pairs < COLUMN_PAIRS_PER_STEP) {
                if (right == 6) { right = 5; }
                var upward = ((right + 1) & 2) == 0;
                for (var step = 0; step < size; step++) {
                    var y = upward ? size - 1 - step : step;
                    var row = y * size;
                    for (var offset = 0; offset < 2; offset++) {
                        var i = row + right - offset;
                        if (isFunction[i] != 0 || index >= total) { continue; }
                        modules[i] = ((codewords[index >> 3] >> (7 - (index & 7))) & 1);
                        index++;
                    }
                }
                right -= 2;
                pairs++;
            }
            _bitIndex = index;
            _right = right;
            if (right >= 1) { return false; }
            _codewords = null;
            _row = 0;
            _runs = [] as Array<Number>;
            _phase = PHASE_MASK;
            return false;
        }

        // Mask 0 over a few rows per call - a module flips where x + y is
        // even and it is not a function module - and, since the row is in
        // hand, its dark runs for the screen.
        private function stepMask() as Boolean {
            var size = _size;
            var modules = _modules as ByteArray;
            var isFunction = _isFunction as ByteArray;
            var runs = _runs as Array<Number>;
            var end = _row + ROWS_PER_STEP;
            if (end > size) { end = size; }
            for (var y = _row; y < end; y++) {
                var row = y * size;
                var runStart = -1;
                for (var x = 0; x < size; x++) {
                    var i = row + x;
                    var v = modules[i];
                    if (isFunction[i] == 0 && (x + y) % 2 == 0) {
                        v = v ^ 1;
                        modules[i] = v;
                    }
                    if (v != 0) {
                        if (runStart < 0) { runStart = x; }
                    } else if (runStart >= 0) {
                        runs.add(runStart);
                        runs.add(y);
                        runs.add(x - runStart);
                        runStart = -1;
                    }
                }
                if (runStart >= 0) {
                    runs.add(runStart);
                    runs.add(y);
                    runs.add(size - runStart);
                }
            }
            _row = end;
            if (_row < size) { return false; }
            symbol = new Symbol(size, modules, runs);
            _isFunction = null;
            _phase = PHASE_DONE;
            return true;
        }
    }
}
