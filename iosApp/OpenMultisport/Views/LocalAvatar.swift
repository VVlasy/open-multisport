import PhotosUI
import SwiftUI

/// Applies a locally chosen face: the stored avatar changes, the watch's cached
/// copy is invalidated, and the next sync carries the new picture.
///
/// This is the whole of a photo change in copy mode. Copy mode exists to
/// impersonate the registered device without disturbing it, and
/// `SubmitPhotoChange` is a disturbance - it spends the account's photo quota
/// and puts the card back in review. So the wizard is for generate mode, and
/// this is for copy mode, and nothing here reaches the server.
enum LocalAvatar {
    @MainActor
    static func apply(
        _ item: PhotosPickerItem?,
        model: CardModel,
        connectivity: PhoneConnectivity
    ) async -> Bool {
        guard let item,
              let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return false }
        AvatarStore.save(image, for: model.client.providerId, account: model.accountId)
        WatchAvatar.Cache.delete(for: model.client.providerId)
        if let snapshot = model.snapshot { connectivity.reconcile(snapshot) }
        return true
    }
}
