import Foundation
import Shared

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
        get {
            if let raw = UserDefaults.standard.string(forKey: key), let choice = WatchChoice(rawValue: raw) {
                return choice
            }
            return GarminConnectivity.hasRememberedDevices ? .garmin : nil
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

    /// The glyph the choice is drawn with. No Garmin mark ships with the app;
    /// the round watch with waves is the one Settings already uses for it.
    var systemImage: String {
        switch self {
        case .apple: return "applewatch"
        case .garmin: return "applewatch.radiowaves.left.and.right"
        }
    }
}
