import Foundation

/// The phone's developer mode, carried to the watch with every payload so
/// the wrist's own diagnostics sit behind the same gate as the phone's.
///
/// On the phone the value is Settings' hidden switch; on the watch it is the
/// last value the phone sent. Both live under the same UserDefaults key the
/// phone's Settings screen binds to.
enum WatchDeveloper {
    static let key = "developer"

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: "developerMode") }
        set { UserDefaults.standard.set(newValue, forKey: "developerMode") }
    }
}
