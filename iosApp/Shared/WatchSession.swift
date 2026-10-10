import Foundation

/// The phone's current session, handed to the watch with the card.
///
/// The hand-off carries the sign-in credentials, but the shared client only
/// signs in from credentials to renew a session it already has: with none
/// at all it refuses, and the watch could never ask the server anything on
/// its own. So the phone's session goes along too, under this key; the
/// watch keeps it where its file store looks for one, and renews it from
/// the credentials when it expires, as the phone does.
enum WatchSession {
    static let key = "watchSession"
}
