import CryptoKit
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A remote image that is kept on disk once it has been seen.
///
/// `AsyncImage` shows its placeholder for both "still loading" and "failed",
/// refetches on every appearance, and keeps nothing between launches. For card
/// artwork that means a grey rectangle with no way back the moment a request
/// fails - and the phone is offline in most of the places this app is opened.
///
/// These images are a few kilobytes, they change about never, and they are
/// wanted exactly where there is no signal, so they are worth keeping.
struct CachedRemoteImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fit
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        // Re-runs when the view reappears, so a load that failed once is
        // retried rather than being a permanent grey box.
        .task(id: url) { await load() }
    }

    private func load() async {
        guard image == nil, let url else { return }
        if let cached = RemoteImageCache.load(for: url) {
            image = cached
            return
        }
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return }
        guard let downloaded = UIImage(data: data) else { return }
        RemoteImageCache.save(data, for: url)
        image = downloaded
    }
}

/// File-backed, in Application Support rather than Caches: the system may purge
/// Caches under disk pressure, and doing that to a card face right before
/// someone holds up their wrist at a turnstile is the whole problem again.
enum RemoteImageCache {

    private static var directory: URL? {
        guard let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let directory = base.appendingPathComponent("remote-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Swift's own `hashValue` is seeded per launch, so the name has to be a
    /// real digest for the file to still be findable next time.
    private static func fileURL(for remote: URL) -> URL? {
        let digest = Insecure.MD5.hash(data: Data(remote.absoluteString.utf8))
        return directory?.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
    }

    #if canImport(UIKit)
    static func load(for remote: URL) -> UIImage? {
        guard let fileURL = fileURL(for: remote),
              let data = try? Data(contentsOf: fileURL) else { return nil }
        return UIImage(data: data)
    }
    #endif

    static func save(_ data: Data, for remote: URL) {
        guard let fileURL = fileURL(for: remote) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
