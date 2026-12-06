import Foundation
import UIKit

/// The face shown on the card. Local-only: `SubmitPhotoChange` carries no image
/// bytes, so this file is the only copy there is.
///
/// The file is keyed on the provider but *stamped* with the account it belongs
/// to, and a load for a different account gets nothing rather than one
/// member's face on another member's card.
///
/// It used to go further and delete the file on such a load, as the official
/// app's `GetUserPhoto` does. That was safe with one account in the app; with
/// several side by side, anything that asked for one account's face while
/// another was the live one - a watch push holding the other card, a card
/// that reloaded without its member - destroyed the only copy there is. A
/// read must not delete: the file goes when the account signs out, or when a
/// new face is saved over it.
enum AvatarStore {
    /// The face last read, decoded, by provider - stamp and all. Pages read
    /// it as they draw, and a card's page draws while its card flies in:
    /// reading and decoding the file there each time cost the flight frames.
    /// A save or a delete through here drops it.
    private static let cache = NSCache<NSString, CachedFace>()

    private final class CachedFace {
        let image: UIImage?
        let owner: String?
        init(image: UIImage?, owner: String?) { self.image = image; self.owner = owner }
    }

    private static func url(for providerId: String) -> URL? {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("avatar_\(providerId).jpg")
    }

    private static func ownerURL(for providerId: String) -> URL? {
        url(for: providerId)?.deletingPathExtension().appendingPathExtension("owner")
    }

    static func save(_ image: UIImage, for providerId: String, account: String? = nil) {
        guard let url = url(for: providerId),
              let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: url, options: .atomic)
        cache.removeObject(forKey: providerId as NSString)
        guard let ownerURL = ownerURL(for: providerId) else { return }
        if let account, let stamp = account.data(using: .utf8) {
            try? stamp.write(to: ownerURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: ownerURL)
        }
    }

    /// Pass the current account id to be given the face only if it is that
    /// account's. A nil account means "not known yet" and gets whatever is
    /// stored. Never deletes - see above.
    static func load(for providerId: String, account: String? = nil) -> UIImage? {
        let face = cachedFace(for: providerId)
        if let account, let owner = face.owner, owner != account { return nil }
        return face.image
    }

    private static func cachedFace(for providerId: String) -> CachedFace {
        if let face = cache.object(forKey: providerId as NSString) { return face }
        let owner = ownerURL(for: providerId).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let image = url(for: providerId)
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap(UIImage.init(data:))
        // Decoded now, once, rather than on the first frame that draws it.
        let face = CachedFace(image: image.map(RemoteImageCache.decodedForDisplay), owner: owner)
        cache.setObject(face, forKey: providerId as NSString)
        return face
    }

    static func delete(for providerId: String) {
        cache.removeObject(forKey: providerId as NSString)
        if let url = url(for: providerId) { try? FileManager.default.removeItem(at: url) }
        if let ownerURL = ownerURL(for: providerId) { try? FileManager.default.removeItem(at: ownerURL) }
    }
}
