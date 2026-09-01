import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The holder's photo, small enough to ride along with the card snapshot.
///
/// It travels inside the WatchConnectivity payload rather than being fetched by
/// the watch, because the watch never calls the network - and a photo that only
/// appears when there is signal is no use at the one moment anyone wants it,
/// which is a member of staff looking from the wrist to the face in front of
/// them. Downscaled hard: an application context has a few hundred kilobytes to
/// play with in total, and the card JSON needs most of it.
enum WatchAvatar {

    /// Payload key. Apple-only, which is why it lives here rather than in
    /// Kotlin's `WatchSync` - the Data Layer would carry an asset instead.
    static let key = "avatar"

    /// Longest edge, in pixels. A watch shows it at about 60 points.
    static let maxSide: CGFloat = 180

    // Only the phone ever encodes - watchOS has no UIGraphicsImageRenderer, and
    // no reason to want one: it receives a photo already sized for it.
    #if os(iOS)
    static func encode(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxSide ? maxSide / longest : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size, format: {
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            format.opaque = true
            return format
        }())
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }
    #endif

    #if canImport(UIKit)
    static func decode(_ data: Data) -> UIImage? {
        UIImage(data: data)
    }
    #endif

    /// Where each side keeps the last photo it has, so it survives a relaunch
    /// with no phone in range.
    enum Cache {
        private static func url(for providerId: String) -> URL? {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            guard let base else { return nil }
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            return base.appendingPathComponent("watch_avatar_\(providerId).jpg")
        }

        static func save(_ data: Data, for providerId: String) {
            guard let url = url(for: providerId) else { return }
            try? data.write(to: url, options: .atomic)
        }

        static func load(for providerId: String) -> Data? {
            guard let url = url(for: providerId) else { return nil }
            return try? Data(contentsOf: url)
        }

        static func delete(for providerId: String) {
            guard let url = url(for: providerId) else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// The card artwork rides the same payload the same way, downscaled with the
/// same encoder and kept in the same file cache under its own key. It is a
/// separate name rather than a second avatar because the two are cleared at
/// different moments - a photo change keeps the card art, a revoke drops both.
enum WatchCardArt {
    static let key = "cardArt"
    static let cacheKey = "cardart"
}
