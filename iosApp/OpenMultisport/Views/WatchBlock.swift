import SwiftUI

/// Why the Apple Watch cannot show the code, or nil when it can.
///
/// Every watch with the app mirrors this iPhone's card, so there is nothing to
/// hand over; this is only the precedence of the reasons the watch would show
/// nothing. Settings draws it as the watch section's status. It carries the
/// four things needed to draw the state rather than one string, so the cases
/// stop looking identical to each other.
struct WatchBlock {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color

    @MainActor
    static func current(model: CardModel, connectivity: PhoneConnectivity) -> WatchBlock? {
        if !connectivity.isWatchAppInstalled {
            // "Paired but no app" and "no watch at all" had one sentence between
            // them, which told half the audience to install an app on a watch
            // they do not own. `isWatchPaired` was published and rendered
            // nowhere.
            guard connectivity.hasActivatedSession, connectivity.isWatchPaired else {
                return WatchBlock(
                    title: L("No Apple Watch found"),
                    detail: L("No Apple Watch is paired with this iPhone. Pair one and install the watch app on it to check in from your wrist."),
                    symbol: "applewatch.slash",
                    tint: .secondary
                )
            }
            return WatchBlock(
                title: L("Watch app not installed"),
                detail: L("Install the watch app first: open the Watch app on this iPhone and turn on \(Brand.name)."),
                symbol: "applewatch.slash",
                tint: .orange
            )
        }
        // Deliberately no reachability requirement: the card reaches the
        // watch through the application context whenever it next wakes.
        if model.snapshot == nil {
            return WatchBlock(
                title: L("No card loaded yet"),
                detail: L("Pull to refresh on the Card tab and your watch gets the card too."),
                symbol: "creditcard",
                tint: .orange
            )
        }
        if model.needsCardSetup {
            return model.isRegisteredElsewhere
                ? WatchBlock(
                    title: L("The card is on another device"),
                    detail: L("The card is registered to another device, so there is no code for your watch. Set it up on this iPhone first."),
                    symbol: "iphone.badge.exclamationmark",
                    tint: .red)
                : WatchBlock(
                    title: L("The card is not set up yet"),
                    detail: L("The card is not set up on this iPhone yet, so there is no code for your watch. Set it up and your watch shows it too."),
                    symbol: "creditcard.trianglebadge.exclamationmark",
                    tint: .orange)
        }
        // The watch is stricter than the phone on purpose: it draws no code
        // until the photo is verified, because a wrist at a turnstile has no
        // face to show and nothing to argue with.
        if model.isPhotoRejected {
            return WatchBlock(
                title: L("Photo rejected"),
                detail: L("Your watch shows no code while the photo is rejected. Change the photo on this iPhone first."),
                symbol: "person.crop.circle.badge.xmark",
                tint: .red)
        }
        if model.isPhotoUnvalidated {
            return WatchBlock(
                title: L("Photo not verified yet"),
                detail: L("Your watch shows no code until the photo has been checked — that happens at reception on your next visit."),
                symbol: "person.crop.circle.badge.clock",
                tint: .orange)
        }
        return nil
    }
}
