#if canImport(CoreImage)
import CoreImage
#endif
import CoreGraphics
import Foundation
import Shared
import SwiftUI

/// Turns a check-in payload into a scannable image.
///
/// QR is drawn by `QRCode`, our own encoder, because `CoreImage` is absent from
/// the watchOS SDK altogether - not a thinner filter set, no framework at all -
/// and a watch that cannot draw the code has no reason to exist. Drawing it
/// ourselves on the phone too means both screens show the same modules.
///
/// The remaining symbologies still go through Core Image on the phone. On the
/// watch Code 128 (and EAN-13, drawn as Code 128 as on the phone) comes from
/// `Code128`; the rest fall back to the payload as text. See docs/WATCH.md.
///
/// The symbology is matched on the Kotlin enum's `name` rather than on the
/// bridged Swift case, because Kotlin/Native's enum-name mangling is one more
/// thing to get wrong at a boundary that is otherwise stable.
enum CodeRenderer {

    #if canImport(CoreImage)
    private static let context = CIContext(options: [.useSoftwareRenderer: true])
    #endif

    /// The last image handed out. SwiftUI re-evaluates the card view for plenty
    /// of reasons that have nothing to do with the code, and MultiSport's
    /// payload is re-derived every second, so not re-encoding an unchanged one
    /// is worth the four lines - especially on the watch.
    /// Main-actor only, which is where `CheckInCodeView.body` runs.
    @MainActor private static var memo: (payload: String, symbology: String, image: CGImage)?

    @MainActor
    static func image(for code: RenderedCode, scale: CGFloat = 12) -> CGImage? {
        let symbology = code.symbology.name
        if let memo, memo.payload == code.payload, memo.symbology == symbology {
            return memo.image
        }
        guard let image = render(payload: code.payload, symbology: symbology, scale: scale) else {
            return nil
        }
        memo = (code.payload, symbology, image)
        return image
    }

    private static func render(payload: String, symbology: String, scale: CGFloat) -> CGImage? {
        if symbology == "QR" {
            // M: a good trade between density and tolerance of a scuffed screen.
            guard let code = QRCode.encode(payload, correction: .medium) else { return nil }
            return bitmap(code)
        }
        #if canImport(CoreImage)
        return coreImage(payload: payload, symbology: symbology, scale: scale)
        #else
        // No Core Image on the watch: Code 128 from our own encoder, so a
        // barcode card is a barcode on the wrist too. EAN-13 goes the same
        // way it does on the phone, as Code 128 of its digits.
        if symbology == "CODE_128" || symbology == "EAN_13",
           let modules = Code128.modules(for: payload) {
            return bitmap(bars: modules)
        }
        return nil
        #endif
    }

    /// A linear code, one pixel per module across and a third of its width
    /// tall, which the view scales up with nearest-neighbour like the QR.
    private static func bitmap(bars: [Bool]) -> CGImage? {
        let width = bars.count
        let height = max(24, width / 3)
        var row = [UInt8](repeating: 255, count: width)
        for (x, isBar) in bars.enumerated() where isBar { row[x] = 0 }
        let pixels = [UInt8]((0..<height).flatMap { _ in row })
        guard let data = CFDataCreate(nil, pixels, pixels.count),
              let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// One byte per module plus the four-module quiet zone the spec asks for.
    /// The view scales it up with nearest-neighbour, so there is no point
    /// producing anything larger here.
    private static func bitmap(_ code: QRCode, quietModules: Int = 4) -> CGImage? {
        let side = code.size + quietModules * 2
        var pixels = [UInt8](repeating: 255, count: side * side)
        for y in 0..<code.size {
            let row = (y + quietModules) * side + quietModules
            for x in 0..<code.size where code.isDark(x: x, y: y) {
                pixels[row + x] = 0
            }
        }
        guard let data = CFDataCreate(nil, pixels, pixels.count),
              let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: side,
            height: side,
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private static func coreImage(payload: String, symbology: String, scale: CGFloat) -> CGImage? {
        #if canImport(CoreImage)
        guard let data = payload.data(using: .ascii) ?? payload.data(using: .utf8) else {
            return nil
        }
        guard let filterName = filterName(for: symbology),
              let filter = CIFilter(name: filterName) else {
            return nil
        }

        filter.setValue(data, forKey: "inputMessage")
        if filterName == "CICode128BarcodeGenerator" {
            filter.setValue(NSNumber(value: 8.0), forKey: "inputQuietSpace")
        }

        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(scaled, from: scaled.extent)
        #else
        return nil
        #endif
    }

    private static func filterName(for symbologyName: String) -> String? {
        switch symbologyName {
        case "CODE_128", "EAN_13": return "CICode128BarcodeGenerator"
        case "PDF_417": return "CIPDF417BarcodeGenerator"
        case "AZTEC": return "CIAztecCodeGenerator"
        case "DATA_MATRIX": return nil // no Core Image generator on any platform
        case "TEXT": return nil
        default: return nil
        }
    }

    /// True for the wide, short symbologies that want a landscape frame.
    static func isLinear(_ symbologyName: String) -> Bool {
        symbologyName == "CODE_128" || symbologyName == "EAN_13" || symbologyName == "PDF_417"
    }
}

/// Draws the code, or the payload as text when no generator is available.
struct CheckInCodeView: View {
    let code: RenderedCode
    var maxHeight: CGFloat = 220

    var body: some View {
        Group {
            if let image = CodeRenderer.image(for: code) {
                Image(decorative: image, scale: 1.0)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: maxHeight)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 6) {
                    Text(code.payload)
                        .font(.system(.title2, design: .monospaced))
                        .minimumScaleFactor(0.4)
                        .lineLimit(2)
                    Text("Cannot draw \(code.symbology.name) here")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        }
        // A scanner needs the screen bright; the phone view raises brightness too.
        .opacity(code.isStale ? 0.35 : 1.0)
    }
}
