import Foundation

/// A QR encoder in pure Swift, because watchOS has no Core Image.
///
/// This is not a case of watchOS shipping a thinner filter set: `CoreImage`
/// is absent from the watchOS SDK entirely, so `CIQRCodeGenerator` is not
/// reachable there at any deployment target. Since the point of the project is
/// a scannable code on a wrist with no phone in the loop, the encoder has to be
/// ours. The phone uses it too, so both screens draw byte-identical modules.
///
/// Covers ISO/IEC 18004 versions 1-40 in numeric, alphanumeric and byte mode.
/// The MultiSport visit code is digits, `.` and `:` only, which is entirely
/// inside the alphanumeric alphabet - it packs into 5.5 bits per character
/// instead of 8, which is two versions smaller and noticeably easier to scan.
struct QRCode {

    /// Error-correction level. `.medium` is a good trade between density and
    /// tolerance of a scuffed or fingerprinted screen.
    enum Correction: Int, CaseIterable {
        case low = 0, medium, quartile, high

        /// The two bits the format information carries. Deliberately not the
        /// declaration order - the spec numbers the levels differently.
        var formatBits: Int {
            switch self {
            case .low: return 1
            case .medium: return 0
            case .quartile: return 3
            case .high: return 2
            }
        }
    }

    /// Side length in modules, `4 * version + 17`.
    let size: Int

    /// Row-major, `size * size`. True means dark.
    private let modules: [Bool]

    func isDark(x: Int, y: Int) -> Bool {
        modules[y * size + x]
    }

    /// Returns nil only when [text] cannot fit in a version-40 symbol.
    ///
    /// `mask` forces one of the eight mask patterns instead of the penalty
    /// search. The Apple screens never pass it; it exists so the Garmin
    /// watch app, which cannot afford the search, can be checked against
    /// this encoder with the mask it draws.
    static func encode(_ text: String, correction: Correction = .medium, mask: Int? = nil) -> QRCode? {
        guard let segment = Segment(text) else { return nil }
        guard let version = smallestVersion(fitting: segment, correction: correction) else { return nil }

        let data = dataCodewords(for: segment, version: version, correction: correction)
        let interleaved = withErrorCorrection(data, version: version, correction: correction)

        var canvas = Canvas(version: version)
        canvas.drawFunctionPatterns(correction: correction)
        canvas.draw(codewords: interleaved)
        if let mask {
            canvas.applyFixed(mask: mask, correction: correction)
        } else {
            canvas.applyBestMask(correction: correction)
        }

        return QRCode(size: canvas.size, modules: canvas.modules)
    }
}

// MARK: - Segments

private extension QRCode {

    /// The alphanumeric alphabet, in the order the spec assigns values.
    static let alphanumerics = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:")

    enum Mode {
        case numeric, alphanumeric, byte

        var indicator: Int {
            switch self {
            case .numeric: return 1
            case .alphanumeric: return 2
            case .byte: return 4
            }
        }

        /// Width of the character-count field, which widens at versions 10 and 27.
        func countBits(version: Int) -> Int {
            let tier = version <= 9 ? 0 : (version <= 26 ? 1 : 2)
            switch self {
            case .numeric: return [10, 12, 14][tier]
            case .alphanumeric: return [9, 11, 13][tier]
            case .byte: return [8, 16, 16][tier]
            }
        }
    }

    /// One segment covering the whole payload, in the narrowest mode that fits
    /// it. Mixing modes within one symbol would be a touch denser; it is not
    /// worth the complexity for the payloads this app draws.
    struct Segment {
        let mode: Mode
        /// What goes in the character-count field: characters, or bytes for `.byte`.
        let count: Int
        let bits: [Bool]

        init?(_ text: String) {
            var buffer = BitBuffer()

            if text.allSatisfy({ $0.isASCII && $0 >= "0" && $0 <= "9" }) {
                let digits = Array(text.utf8).map { Int($0) - 48 }
                var i = 0
                while i + 3 <= digits.count {
                    buffer.append(digits[i] * 100 + digits[i + 1] * 10 + digits[i + 2], 10)
                    i += 3
                }
                switch digits.count - i {
                case 1: buffer.append(digits[i], 4)
                case 2: buffer.append(digits[i] * 10 + digits[i + 1], 7)
                default: break
                }
                self.mode = .numeric
                self.count = digits.count

            } else if let values = Segment.alphanumericValues(text) {
                var i = 0
                while i + 2 <= values.count {
                    buffer.append(values[i] * 45 + values[i + 1], 11)
                    i += 2
                }
                if i < values.count {
                    buffer.append(values[i], 6)
                }
                self.mode = .alphanumeric
                self.count = values.count

            } else {
                let bytes = Array(text.utf8)
                for byte in bytes {
                    buffer.append(Int(byte), 8)
                }
                self.mode = .byte
                self.count = bytes.count
            }

            self.bits = buffer.bits
        }

        private static func alphanumericValues(_ text: String) -> [Int]? {
            var values: [Int] = []
            values.reserveCapacity(text.count)
            for character in text {
                guard let index = QRCode.alphanumerics.firstIndex(of: character) else { return nil }
                values.append(index)
            }
            return values
        }
    }

    struct BitBuffer {
        private(set) var bits: [Bool] = []

        mutating func append(_ value: Int, _ count: Int) {
            guard count > 0 else { return }
            for shift in stride(from: count - 1, through: 0, by: -1) {
                bits.append((value >> shift) & 1 == 1)
            }
        }
    }
}

// MARK: - Capacity and codewords

private extension QRCode {

    /// Modules a symbol has left for data once the function patterns are out.
    static func rawDataModules(version: Int) -> Int {
        var result = (16 * version + 128) * version + 64
        if version >= 2 {
            let alignments = version / 7 + 2
            result -= (25 * alignments - 10) * alignments - 55
            if version >= 7 {
                result -= 36 // the two copies of the version information
            }
        }
        return result
    }

    static func totalCodewords(version: Int) -> Int {
        rawDataModules(version: version) / 8
    }

    static func dataCodewordCount(version: Int, correction: Correction) -> Int {
        totalCodewords(version: version)
            - eccCodewordsPerBlock[correction.rawValue][version] * blockCount[correction.rawValue][version]
    }

    static func smallestVersion(fitting segment: Segment, correction: Correction) -> Int? {
        for version in 1...40 {
            let capacity = dataCodewordCount(version: version, correction: correction) * 8
            let needed = 4 + segment.mode.countBits(version: version) + segment.bits.count
            if needed <= capacity {
                return version
            }
        }
        return nil
    }

    static func dataCodewords(for segment: Segment, version: Int, correction: Correction) -> [UInt8] {
        let capacity = dataCodewordCount(version: version, correction: correction) * 8

        var buffer = BitBuffer()
        buffer.append(segment.mode.indicator, 4)
        buffer.append(segment.count, segment.mode.countBits(version: version))
        var bits = buffer.bits + segment.bits

        // Terminator, then pad to a whole codeword, then alternating filler.
        bits += Array(repeating: false, count: min(4, capacity - bits.count))
        bits += Array(repeating: false, count: (8 - bits.count % 8) % 8)

        var codewords = [UInt8]()
        codewords.reserveCapacity(capacity / 8)
        for index in stride(from: 0, to: bits.count, by: 8) {
            var byte = 0
            for offset in 0..<8 where bits[index + offset] {
                byte |= 1 << (7 - offset)
            }
            codewords.append(UInt8(byte))
        }
        var filler: UInt8 = 0xEC
        while codewords.count < capacity / 8 {
            codewords.append(filler)
            filler ^= 0xEC ^ 0x11
        }
        return codewords
    }

    /// Splits the data into blocks, appends each block's Reed-Solomon check
    /// bytes, and interleaves them the way the spec lays them out.
    static func withErrorCorrection(_ data: [UInt8], version: Int, correction: Correction) -> [UInt8] {
        let blocks = blockCount[correction.rawValue][version]
        let eccLength = eccCodewordsPerBlock[correction.rawValue][version]
        let raw = totalCodewords(version: version)
        let shortBlocks = blocks - raw % blocks
        let shortLength = raw / blocks // data plus check bytes in a short block

        let divisor = reedSolomonDivisor(degree: eccLength)
        var padded: [[UInt8]] = []
        var cursor = 0
        for index in 0..<blocks {
            let dataLength = shortLength - eccLength + (index < shortBlocks ? 0 : 1)
            let chunk = Array(data[cursor..<(cursor + dataLength)])
            cursor += dataLength
            // Every block is stored one byte wide so the interleave below can
            // walk them in lockstep; short blocks carry a hole at `dataLength`.
            var block = chunk + Array(repeating: 0, count: shortLength + 1 - eccLength - dataLength)
            block += reedSolomonRemainder(chunk, divisor: divisor)
            padded.append(block)
        }

        var result = [UInt8]()
        result.reserveCapacity(raw)
        for index in 0..<(shortLength + 1) {
            for (blockIndex, block) in padded.enumerated() {
                if index == shortLength - eccLength && blockIndex < shortBlocks {
                    continue // the hole in a short block
                }
                result.append(block[index])
            }
        }
        return result
    }
}

// MARK: - Reed-Solomon over GF(256)

private extension QRCode {

    /// The generator polynomial's coefficients, highest power first, with the
    /// leading 1 left implicit.
    static func reedSolomonDivisor(degree: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: degree)
        result[degree - 1] = 1
        var root: UInt8 = 1
        for _ in 0..<degree {
            for index in 0..<degree {
                result[index] = multiply(result[index], root)
                if index + 1 < degree {
                    result[index] ^= result[index + 1]
                }
            }
            root = multiply(root, 2)
        }
        return result
    }

    static func reedSolomonRemainder(_ data: [UInt8], divisor: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: divisor.count)
        for byte in data {
            let factor = byte ^ result.removeFirst()
            result.append(0)
            for index in 0..<result.count {
                result[index] ^= multiply(divisor[index], factor)
            }
        }
        return result
    }

    /// Product in GF(2^8) modulo the QR field's primitive polynomial x^8+x^4+x^3+x^2+1.
    static func multiply(_ x: UInt8, _ y: UInt8) -> UInt8 {
        var z: UInt = 0
        for shift in stride(from: 7, through: 0, by: -1) {
            z = (z << 1) ^ ((z >> 7) * 0x11D)
            z ^= UInt((y >> UInt8(shift)) & 1) * UInt(x)
        }
        return UInt8(z & 0xFF)
    }
}

// MARK: - Module placement

private extension QRCode {

    struct Canvas {
        let version: Int
        let size: Int
        var modules: [Bool]
        /// Cells the data stream must skip and the mask must not touch.
        var isFunction: [Bool]

        init(version: Int) {
            self.version = version
            self.size = version * 4 + 17
            self.modules = Array(repeating: false, count: size * size)
            self.isFunction = Array(repeating: false, count: size * size)
        }

        mutating func set(_ x: Int, _ y: Int, _ dark: Bool) {
            modules[y * size + x] = dark
        }

        mutating func setFunction(_ x: Int, _ y: Int, _ dark: Bool) {
            modules[y * size + x] = dark
            isFunction[y * size + x] = true
        }

        mutating func drawFunctionPatterns(correction: Correction) {
            for index in 0..<size {
                setFunction(6, index, index % 2 == 0)
                setFunction(index, 6, index % 2 == 0)
            }

            // The finders overwrite part of the timing patterns, by design.
            drawFinder(3, 3)
            drawFinder(size - 4, 3)
            drawFinder(3, size - 4)

            let positions = QRCode.alignmentPositions(version: version)
            for (i, x) in positions.enumerated() {
                for (j, y) in positions.enumerated() {
                    let underFinder = (i == 0 && j == 0)
                        || (i == 0 && j == positions.count - 1)
                        || (i == positions.count - 1 && j == 0)
                    if !underFinder {
                        drawAlignment(x, y)
                    }
                }
            }

            // Drawn again once a mask is chosen; this pass reserves the cells.
            drawFormatBits(correction: correction, mask: 0)
            drawVersionBits()
        }

        private mutating func drawFinder(_ x: Int, _ y: Int) {
            for dy in -4...4 {
                for dx in -4...4 {
                    let (xx, yy) = (x + dx, y + dy)
                    guard xx >= 0, xx < size, yy >= 0, yy < size else { continue }
                    let ring = max(abs(dx), abs(dy))
                    setFunction(xx, yy, ring != 2 && ring != 4)
                }
            }
        }

        private mutating func drawAlignment(_ x: Int, _ y: Int) {
            for dy in -2...2 {
                for dx in -2...2 {
                    setFunction(x + dx, y + dy, max(abs(dx), abs(dy)) != 1)
                }
            }
        }

        mutating func drawFormatBits(correction: Correction, mask: Int) {
            let data = correction.formatBits << 3 | mask
            var remainder = data
            for _ in 0..<10 {
                remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537)
            }
            let bits = ((data << 10) | remainder) ^ 0x5412

            for index in 0...5 {
                setFunction(8, index, bit(bits, index))
            }
            setFunction(8, 7, bit(bits, 6))
            setFunction(8, 8, bit(bits, 7))
            setFunction(7, 8, bit(bits, 8))
            for index in 9...14 {
                setFunction(14 - index, 8, bit(bits, index))
            }

            for index in 0...7 {
                setFunction(size - 1 - index, 8, bit(bits, index))
            }
            for index in 8...14 {
                setFunction(8, size - 15 + index, bit(bits, index))
            }
            setFunction(8, size - 8, true) // the module that is always dark
        }

        private mutating func drawVersionBits() {
            guard version >= 7 else { return }
            var remainder = version
            for _ in 0..<12 {
                remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25)
            }
            let bits = version << 12 | remainder
            for index in 0..<18 {
                let dark = bit(bits, index)
                let far = size - 11 + index % 3
                let near = index / 3
                setFunction(far, near, dark)
                setFunction(near, far, dark)
            }
        }

        /// Walks the two-module-wide zigzag from the bottom right.
        mutating func draw(codewords: [UInt8]) {
            var index = 0
            var right = size - 1
            while right >= 1 {
                if right == 6 {
                    right = 5 // the vertical timing pattern is not a data column
                }
                for step in 0..<size {
                    for offset in 0..<2 {
                        let x = right - offset
                        let upward = ((right + 1) & 2) == 0
                        let y = upward ? size - 1 - step : step
                        guard !isFunction[y * size + x], index < codewords.count * 8 else { continue }
                        set(x, y, bit(Int(codewords[index >> 3]), 7 - (index & 7)))
                        index += 1
                    }
                }
                right -= 2
            }
        }

        /// Tries all eight masks and keeps the one the spec's penalty rules like
        /// best - which is what makes a code robust against a reader locking on
        /// to an accidental finder-shaped run in the data.
        mutating func applyFixed(mask: Int, correction: Correction) {
            apply(mask: mask)
            drawFormatBits(correction: correction, mask: mask)
        }

        /// The spec's penalty for the symbol as it stands, for choosing a
        /// fixed mask offline.
        func penalty() -> Int { penaltyScore() }

        mutating func applyBestMask(correction: Correction) {
            var best = 0
            var bestPenalty = Int.max
            for mask in 0..<8 {
                apply(mask: mask)
                drawFormatBits(correction: correction, mask: mask)
                let penalty = penaltyScore()
                if penalty < bestPenalty {
                    bestPenalty = penalty
                    best = mask
                }
                apply(mask: mask) // masking is its own inverse
            }
            apply(mask: best)
            drawFormatBits(correction: correction, mask: best)
        }

        private mutating func apply(mask: Int) {
            for y in 0..<size {
                for x in 0..<size where !isFunction[y * size + x] {
                    if Canvas.maskBit(mask, x: x, y: y) {
                        modules[y * size + x].toggle()
                    }
                }
            }
        }

        static func maskBit(_ mask: Int, x: Int, y: Int) -> Bool {
            switch mask {
            case 0: return (x + y) % 2 == 0
            case 1: return y % 2 == 0
            case 2: return x % 3 == 0
            case 3: return (x + y) % 3 == 0
            case 4: return (y / 2 + x / 3) % 2 == 0
            case 5: return x * y % 2 + x * y % 3 == 0
            case 6: return (x * y % 2 + x * y % 3) % 2 == 0
            default: return ((x + y) % 2 + x * y % 3) % 2 == 0
            }
        }

        private func bit(_ value: Int, _ index: Int) -> Bool {
            (value >> index) & 1 == 1
        }

        // The four penalty rules from the spec, with its weights.
        private func penaltyScore() -> Int {
            var result = 0

            for y in 0..<size {
                var runColor = false
                var runLength = 0
                for x in 0..<size {
                    let dark = modules[y * size + x]
                    if dark == runColor {
                        runLength += 1
                        if runLength == 5 {
                            result += 3
                        } else if runLength > 5 {
                            result += 1
                        }
                    } else {
                        runColor = dark
                        runLength = 1
                    }
                }
            }
            for x in 0..<size {
                var runColor = false
                var runLength = 0
                for y in 0..<size {
                    let dark = modules[y * size + x]
                    if dark == runColor {
                        runLength += 1
                        if runLength == 5 {
                            result += 3
                        } else if runLength > 5 {
                            result += 1
                        }
                    } else {
                        runColor = dark
                        runLength = 1
                    }
                }
            }

            for y in 0..<(size - 1) {
                for x in 0..<(size - 1) {
                    let corner = modules[y * size + x]
                    if corner == modules[y * size + x + 1],
                       corner == modules[(y + 1) * size + x],
                       corner == modules[(y + 1) * size + x + 1] {
                        result += 3
                    }
                }
            }

            // The 1:1:3:1:1 run a reader could mistake for a finder.
            let forward: [Bool] = [true, false, true, true, true, false, true, false, false, false, false]
            let backward = Array(forward.reversed())
            for line in 0..<size {
                var row = [Bool]()
                var column = [Bool]()
                row.reserveCapacity(size)
                column.reserveCapacity(size)
                for index in 0..<size {
                    row.append(modules[line * size + index])
                    column.append(modules[index * size + line])
                }
                for start in 0...(size - forward.count) {
                    if Array(row[start..<(start + forward.count)]) == forward { result += 40 }
                    if Array(row[start..<(start + forward.count)]) == backward { result += 40 }
                    if Array(column[start..<(forward.count + start)]) == forward { result += 40 }
                    if Array(column[start..<(forward.count + start)]) == backward { result += 40 }
                }
            }

            let dark = modules.reduce(0) { $0 + ($1 ? 1 : 0) }
            let total = size * size
            let deviation = (abs(dark * 20 - total * 10) + total - 1) / total - 1
            result += deviation * 10

            return result
        }
    }

    /// Row and column centres of the alignment patterns, evenly spread between
    /// the fixed first and last ones. Version 32 is the one the general formula
    /// gets wrong, so the spec pins it.
    static func alignmentPositions(version: Int) -> [Int] {
        guard version > 1 else { return [] }
        let count = version / 7 + 2
        let step = version == 32
            ? 26
            : (version * 4 + count * 2 + 1) / (count * 2 - 2) * 2
        var result: [Int] = []
        var position = version * 4 + 10
        for _ in 0..<(count - 1) {
            result.insert(position, at: 0)
            position -= step
        }
        result.insert(6, at: 0)
        return result
    }
}

// MARK: - Spec tables

private extension QRCode {

    /// Check bytes per block, indexed by [correction][version].
    static let eccCodewordsPerBlock: [[Int]] = [
        // L
        [0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28,
         28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        // M
        [0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26,
         26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
        // Q
        [0, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26,
         30, 28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
        // H
        [0, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26,
         28, 30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
    ]

    /// Error-correction blocks, indexed by [correction][version].
    static let blockCount: [[Int]] = [
        // L
        [0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7,
         8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
        // M
        [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14,
         16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49],
        // Q
        [0, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21,
         20, 23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68],
        // H
        [0, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25,
         25, 25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81],
    ]
}
