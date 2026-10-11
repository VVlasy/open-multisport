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
    /// A Garmin's absence, which Garmin Connect's picker can mend.
    var isGarmin: Bool = false
    /// Bluetooth refused or off: what mends it is the Settings app.
    var opensSettings: Bool = false
    /// The watch app missing from the Garmin: what mends it is the Connect IQ store.
    var opensStore: Bool = false

    /// Why the card itself cannot be handed over, whatever the watch: no card
    /// loaded, not set up here, the photo not accepted. Nil when the card is
    /// ready; which watch then takes it is the sheet's question, and each
    /// kind has its own block below.
    @MainActor
    static func current(model: CardModel, connectivity: PhoneConnectivity) -> TransferBlock? {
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

    /// Why the Apple Watch cannot take the card, or nil when it can.
    @MainActor
    static func apple(connectivity: PhoneConnectivity) -> TransferBlock? {
        guard connectivity.hasActivatedSession, connectivity.isWatchPaired else {
            return TransferBlock(
                title: L("No Apple Watch found"),
                detail: L("No Apple Watch is paired with this iPhone. Pair one and install Open Multisport on it to check in from your wrist."),
                symbol: "applewatch.slash",
                tint: .secondary
            )
        }
        guard connectivity.isWatchAppInstalled else {
            return TransferBlock(
                title: L("Watch app not installed"),
                detail: L("Install the watch app first: open the Watch app on this iPhone and turn on OpenMultisport."),
                symbol: "applewatch.slash",
                tint: .orange
            )
        }
        return nil
    }

    /// Why no Garmin can take the card, or nil when one can. Nil too while a
    /// watch's app status is still being asked for: not known is not no.
    @MainActor
    static func garmin(_ garmin: GarminConnectivity) -> TransferBlock? {
        if garmin.hasWatchWithApp || garmin.probing > 0 { return nil }
        if garmin.bluetoothDenied {
            return TransferBlock(
                title: L("Bluetooth is off for Open Multisport"),
                detail: L("The card reaches your Garmin over Bluetooth. Allow Bluetooth for Open Multisport in the iPhone's Settings, then try again."),
                symbol: "antenna.radiowaves.left.and.right.slash",
                tint: .orange,
                isGarmin: true,
                opensSettings: true
            )
        }
        if garmin.bluetoothOff {
            return TransferBlock(
                title: L("Bluetooth is off"),
                detail: L("The card reaches your Garmin over Bluetooth. Turn Bluetooth on in this iPhone's Settings, then try again."),
                symbol: "antenna.radiowaves.left.and.right.slash",
                tint: .orange,
                isGarmin: true,
                opensSettings: true
            )
        }
        if garmin.devices.isEmpty {
            return TransferBlock(
                title: L("No Garmin chosen yet"),
                detail: L("Pick your watch in Garmin Connect first. It needs the Open Multisport app installed, from the Connect IQ store."),
                symbol: "applewatch.slash",
                tint: .secondary,
                isGarmin: true
            )
        }
        // Not reachable and not answered are each their own sentence: a
        // watch out of Garmin Connect's reach, or one it has not answered
        // for, is not a watch without the app.
        if !garmin.devices.contains(where: { $0.connected }) {
            return TransferBlock(
                title: L("Garmin not connected"),
                detail: L("Garmin Connect can't reach your watch right now. Check that it is on, near this iPhone and connected in Garmin Connect, then try again."),
                symbol: "applewatch.slash",
                tint: .orange,
                isGarmin: true
            )
        }
        if !garmin.devices.contains(where: { $0.appChecked }) {
            return TransferBlock(
                title: L("Can't see the watch app"),
                detail: L("Garmin Connect didn't say whether Open Multisport is on your watch. Open the app on the watch once near this iPhone, then try again."),
                symbol: "applewatch.slash",
                tint: .orange,
                isGarmin: true
            )
        }
        return TransferBlock(
            title: L("Watch app not on your Garmin"),
            detail: L("Install Open Multisport on the watch from the Connect IQ store, then open it once near this iPhone."),
            symbol: "applewatch.slash",
            tint: .orange,
            isGarmin: true,
            opensStore: true
        )
    }

    /// The block for one kind of watch, for Settings' status line.
    @MainActor
    static func forKind(_ kind: WatchChoice?, connectivity: PhoneConnectivity, garmin: GarminConnectivity) -> TransferBlock? {
        switch kind {
        case .apple?: return apple(connectivity: connectivity)
        case .garmin?: return self.garmin(garmin)
        case nil:
            // No choice yet: blocked only with no watch of any kind to hand to.
            if apple(connectivity: connectivity) == nil || self.garmin(garmin) == nil { return nil }
            return TransferBlock(
                title: L("No watch found"),
                detail: L("No Apple Watch is paired with this iPhone, and no Garmin has been chosen in Garmin Connect. Pair an Apple Watch and install Open Multisport on it, or pick a Garmin that has the app, to check in from your wrist."),
                symbol: "applewatch.slash",
                tint: .secondary
            )
        }
    }
}
