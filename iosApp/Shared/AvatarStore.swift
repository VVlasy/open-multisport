import Foundation
import UIKit

/// The face shown on the card. Local-only: `SubmitPhotoChange` carries no image
/// bytes, so this file is the only copy there is.
///
/// The file is keyed on the provider but *stamped* with the account it belongs
/// to, and a load for a different account wipes it rather than handing one
/// member another member's face - the same guard the official app applies in
/// `GetUserPhoto`.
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

    /// Pass the current account id to have a face belonging to someone else
    /// discarded. A nil account means "not known yet" and never wipes.
    static func load(for providerId: String, account: String? = nil) -> UIImage? {
        guard let url = url(for: providerId) else { return nil }
        if let account, let ownerURL = ownerURL(for: providerId),
           let stamped = try? String(contentsOf: ownerURL, encoding: .utf8),
           stamped != account {
            delete(for: providerId)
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
