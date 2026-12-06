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
        guard let url = url(for: providerId) else { return nil }
        if let account, let ownerURL = ownerURL(for: providerId),
           let stamped = try? String(contentsOf: ownerURL, encoding: .utf8),
           stamped != account {
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    static func delete(for providerId: String) {
        if let url = url(for: providerId) { try? FileManager.default.removeItem(at: url) }
        if let ownerURL = ownerURL(for: providerId) { try? FileManager.default.removeItem(at: ownerURL) }
    }
}
