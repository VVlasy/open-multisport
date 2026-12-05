import Foundation
import Shared
import SwiftUI

/// Which watch the member uses with this iPhone: an Apple Watch or a Garmin.
///
/// Chosen once, on the Card tab's first card, and changeable in Settings.
/// Nothing Garmin starts before the choice is made - the Connect IQ SDK
/// opens Bluetooth the moment it is initialised, and iOS asks for permission
/// then, which an Apple Watch wearer should never see. Nil until chosen; a
/// phone that already remembers Garmin watches from before the choice
/// existed counts as having chosen Garmin.
enum WatchChoice: String {
    case apple
    case garmin

    static let key = "watch.choice"

    static var current: WatchChoice? {
        // The stored choice and nothing else: a Garmin remembered by the
        // picker is not a Garmin chosen, or Settings and the sheet would
        // keep calling it the watch after the card came back.
        get {
            guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
            return WatchChoice(rawValue: raw)
        }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: key) }
    }

    var kind: WatchKind {
        switch self {
        case .apple: return .apple
        case .garmin: return .garmin
        }
    }

    var title: String {
        switch self {
        case .apple: return L("Apple Watch")
        case .garmin: return L("Garmin")
        }
    }

    /// A small symbol for rows and pills.
    var systemImage: String {
        switch self {
        case .apple: return "applewatch"
        case .garmin: return "applewatch.radiowaves.left.and.right"
        }
    }

    /// The mark the choice is drawn with where it is the button: Garmin's
    /// wordmark (the asset has a white-lettered variant for dark mode), and
    /// for the Apple Watch Apple's own product symbol - Apple does not allow
    /// its logo or the Watch logotype in a third-party app, and the symbol
    /// is the depiction it provides.
    @ViewBuilder
    var mark: some View {
        switch self {
        case .apple:
            Image(systemName: "applewatch.watchface")
                .font(.system(size: 46))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)
                .frame(height: 48)
        case .garmin:
            // One mark, tinted with the text colour: black on light, white
            // on dark, whatever the theme does. Garmin allows the mark in a
            // single colour; the blue delta goes with it.
            Image("GarminLogo")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.primary)
                .frame(height: 34)
                .frame(height: 48)
        }
    }
}
