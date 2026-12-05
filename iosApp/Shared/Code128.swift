import Foundation

/// A Code 128 encoder of our own, for the watch.
///
/// The phone draws linear codes with Core Image, which watchOS does not have
/// at all - the same gap `QRCode` fills for QR. A gym card with a barcode on
/// it is one of the person's own cards the watch now lists, and a barcode
/// shown as its digits is something no reader will scan.
///
/// Code set C (digit pairs) for an all-digit payload of even length, which is
/// what most membership numbers are and halves the width; code set B for
/// anything else in printable ASCII. Anything outside that is refused and the
/// caller falls back to showing the payload.
enum Code128 {

    /// Bar and space widths, in modules, for symbol values 0...105, then stop.
    private static let patterns: [String] = [
        "212222", "222122", "222221", "121223", "121322", "131222", "122213", "122312", "132212", "221213",
        "221312", "231212", "112232", "122132", "122231", "113222", "123122", "123221", "223211", "221132",
        "221231", "213212", "223112", "312131", "311222", "321122", "321221", "312212", "322112", "322211",
        "212123", "212321", "232121", "111323", "131123", "131321", "112313", "132113", "132311", "211313",
        "231113", "231311", "112133", "112331", "132131", "113123", "113321", "133121", "313121", "211331",
        "231131", "213113", "213311", "213131", "311123", "311321", "331121", "312113", "312311", "332111",
        "314111", "221411", "431111", "111224", "111422", "121124", "121421", "141122", "141221", "112214",
        "112412", "122114", "122411", "142112", "142211", "241211", "221114", "413111", "241112", "134111",
        "111242", "121142", "121241", "114212", "124112", "124211", "411212", "421112", "421211", "212141",
        "214121", "412121", "111143", "111341", "131141", "114113", "114311", "411113", "411311", "113141",
        "114131", "311141", "411131", "211412", "211214", "211232",
    ]
    private static let stop = "2331112"
    private static let startB = 104
    private static let startC = 105
    /// "Switch to code set B", from inside set C.
    private static let codeB = 100

    /// The symbol values, start and check digit included, stop excluded.
    static func values(for payload: String) -> [Int]? {
        let bytes = Array(payload.utf8)
        guard !bytes.isEmpty else { return nil }
        var values: [Int]
        let allDigits = bytes.allSatisfy { $0 >= 48 && $0 <= 57 }
        if allDigits, bytes.count >= 2 {
            // Pairs in set C; an odd last digit switches to set B for itself.
            values = [startC]
            var i = 0
            while i + 1 < bytes.count {
                values.append(Int(bytes[i] - 48) * 10 + Int(bytes[i + 1] - 48))
                i += 2
            }
            if i < bytes.count {
                values += [codeB, Int(bytes[i]) - 32]
            }
        } else {
            guard bytes.allSatisfy({ $0 >= 32 && $0 <= 127 }) else { return nil }
            values = [startB] + bytes.map { Int($0) - 32 }
        }
        var sum = values[0]
        for (index, value) in values.enumerated().dropFirst() {
            sum += value * index
        }
        values.append(sum % 103)
        return values
    }

    /// One row of modules, true for a bar, with ten quiet modules either side.
    static func modules(for payload: String, quiet: Int = 10) -> [Bool]? {
        guard let values = values(for: payload) else { return nil }
        var modules = [Bool](repeating: false, count: quiet)
        for pattern in values.map({ patterns[$0] }) + [stop] {
            for (index, width) in pattern.enumerated() {
                let isBar = index % 2 == 0
                modules += [Bool](repeating: isBar, count: Int(String(width))!)
            }
        }
        modules += [Bool](repeating: false, count: quiet)
        return modules
    }
}
