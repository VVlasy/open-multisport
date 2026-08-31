#if canImport(CoreImage)
import CoreImage
#endif
import Foundation
import Shared
import SwiftUI

/// Turns a check-in payload into a scannable image.
///
/// The symbology is matched on the Kotlin enum's `name` rather than on the
/// bridged Swift case, because Kotlin/Native's enum-name mangling is one more
/// thing to get wrong at a boundary that is otherwise stable.
///
/// If a generator is unavailable (Core Image ships a different filter set per
/// platform, and watchOS is the sparse one), `image(for:)` returns nil and the
/// views fall back to showing the payload as large text. Confirm on a real
/// watch which symbologies render - see docs/WATCH.md.
enum CodeRenderer {

    #if canImport(CoreImage)
    private static let context = CIContext(options: [.useSoftwareRenderer: true])
    #endif

    static func image(for code: RenderedCode, scale: CGFloat = 12) -> CGImage? {
        #if canImport(CoreImage)
        guard let data = code.payload.data(using: .ascii) ?? code.payload.data(using: .utf8) else {
            return nil
        }
        guard let filterName = filterName(for: code.symbology.name),
              let filter = CIFilter(name: filterName) else {
            return nil
        }

        filter.setValue(data, forKey: "inputMessage")
        if filterName == "CIQRCodeGenerator" {
            // M: a good trade between density and tolerance of a scuffed screen.
            filter.setValue("M", forKey: "inputCorrectionLevel")
        }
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
        case "QR": return "CIQRCodeGenerator"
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
                    .padding(8)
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
