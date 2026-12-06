import UIKit

/// The member's photo and the card's art as the Garmin takes them: raw RGB332
/// pixels, one byte each, centred and filled from the source. The photo is a
/// square; the art the 42:27 the Wear profile draws it at.
///
/// Connect IQ gives a watch app no image decoder, and the SDK's messages
/// carry byte arrays, so the pixels go across as they will be painted. 96x96
/// is 9 KB - under the watch's 32 KB per stored value, a few seconds over
/// Garmin Connect - and about the size it is drawn at on the card page. The
/// watch side is garminApp/source/Avatar.mc.
enum GarminPhoto {

    static let side = 96
    static let artWidth = 90
    static let artHeight = 58

    static func fields(for image: UIImage) -> [String: Any] {
        guard let data = encode(image, width: side, height: side) else { return [:] }
        return ["photo": data, "photoW": side, "photoH": side]
    }

    static func artFields(for image: UIImage) -> [String: Any] {
        guard let data = encode(image, width: artWidth, height: artHeight) else { return [:] }
        return ["art": data, "artW": artWidth, "artH": artHeight]
    }

    static func encode(_ image: UIImage, width: Int, height: Int) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        let square = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let w = image.size.width
            let h = image.size.height
            guard w > 0, h > 0 else { return }
            let scale = max(CGFloat(width) / w, CGFloat(height) / h)
            let drawn = CGSize(width: w * scale, height: h * scale)
            image.draw(in: CGRect(
                x: (CGFloat(width) - drawn.width) / 2,
                y: (CGFloat(height) - drawn.height) / 2,
                width: drawn.width,
                height: drawn.height
            ))
        }
        guard let cgImage = square.cgImage else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(origin: .zero, size: size))
            return true
        }
        guard drawn else { return nil }
        var out = Data(count: width * height)
        for i in 0..<(width * height) {
            let r = Int(rgba[i * 4]), g = Int(rgba[i * 4 + 1]), b = Int(rgba[i * 4 + 2])
            out[i] = UInt8(((r >> 5) << 5) | ((g >> 5) << 2) | (b >> 6))
        }
        return out
    }
}
