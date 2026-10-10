import SwiftUI

/// Why the card cannot be handed to the watch, or nil when it can.
///
/// One place for the precedence, shared by everything that offers the transfer:
/// Settings draws it as the section's status, the Card screen's link hands it to
/// the progress sheet, and the sheet says it out loud. It carries the four
/// things needed to draw the state rather than one string, so the blocked cases
/// stop looking identical to each other.
struct TransferBlock {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color

    @MainActor
    static func current(model: CardModel, connectivity: PhoneConnectivity) -> TransferBlock? {
        // A Garmin with the watch app is a watch too: the Apple Watch blocks
        // below only apply when there is no watch of any kind to hand to.
        let hasGarmin = GarminConnectivity.shared.hasWatchWithApp
        if !connectivity.isWatchAppInstalled && !hasGarmin {
            // "Paired but no app" and "no watch at all" had one sentence between
            // them, which told half the audience to install an app on a watch
            // they do not own. `isWatchPaired` was published and rendered
            // nowhere.
            guard connectivity.hasActivatedSession, connectivity.isWatchPaired else {
                return TransferBlock(
                    title: L("No watch found"),
                    detail: L("No Apple Watch is paired with this iPhone, and no Garmin has been chosen in Garmin Connect. Pair an Apple Watch and install Open Multisport on it, or pick a Garmin that has the app, to check in from your wrist."),
                    symbol: "applewatch.slash",
                    tint: .secondary
                )
            }
            return TransferBlock(
                title: L("Watch app not installed"),
                detail: L("Install the watch app first: open the Watch app on this iPhone and turn on OpenMultisport."),
                symbol: "applewatch.slash",
                tint: .orange
            )
        }
        // Deliberately no reachability requirement. The hand-off is queued and
        // guaranteed, and custody only moves when the watch confirms - so
        // starting it with the watch asleep is safe, and the progress sheet is
        // where the "open the app on your watch" prompt lives.
        if model.snapshot == nil {
            return TransferBlock(
                title: L("No card loaded yet"),
                detail: L("Pull to refresh on the Card tab and the transfer becomes available."),
                symbol: "creditcard",
                tint: .orange
            )
        }
        if model.needsCardSetup {
            return model.isRegisteredElsewhere
                ? TransferBlock(
                    title: L("The card is on another device"),
                    detail: L("The card is registered to another device, so there is no code to put on the watch. Set it up on this iPhone first."),
                    symbol: "iphone.badge.exclamationmark",
                    tint: .red)
                : TransferBlock(
                    title: L("The card is not set up yet"),
                    detail: L("The card is not set up on this iPhone yet, so there is no code to transfer. Set it up and the transfer becomes available."),
                    symbol: "creditcard.trianglebadge.exclamationmark",
                    tint: .orange)
        }
        // The watch is stricter than the phone on purpose: it draws no code
        // until the photo is verified, because a wrist at a turnstile has no
        // face to show and nothing to argue with. Handing the card over now
        // would trade a working code here for a blurred one there.
        if model.isPhotoRejected {
            return TransferBlock(
                title: L("Photo rejected"),
                detail: L("Your watch would show no code while the photo is rejected. Change the photo on this iPhone first."),
                symbol: "person.crop.circle.badge.xmark",
                tint: .red)
        }
        if model.isPhotoUnvalidated {
            return TransferBlock(
                title: L("Photo not verified yet"),
                detail: L("Your watch would show no code until the photo has been checked — that happens at reception on your next visit. Transfer the card after that."),
                symbol: "person.crop.circle.badge.clock",
                tint: .orange)
        }
        return nil
    }
}
