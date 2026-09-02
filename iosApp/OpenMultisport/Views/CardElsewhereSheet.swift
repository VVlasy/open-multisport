import SwiftUI

/// Invites setting the virtual card up on this device.
///
/// Not an error and not styled as one: everyone signing in on a new phone
/// lands here - their card is simply active somewhere else, the way the
/// official app's "set up virtual card on this device" screen greets them.
///
/// A sheet rather than a panel in the card slot: this is a modal fact about
/// the whole screen, not a substitute for the code. The code stays where it
/// always is, blurred, so the screen still reads as "your card, unavailable"
/// rather than as an error page that happens to live where the card was.
struct CardElsewhereSheet: View {
    let onSetUp: () -> Void
    let onSignOut: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "creditcard")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)

            Text("Set up virtual card on this device")
                .font(.headline)
                .multilineTextAlignment(.center)

            Text("Your card is active on another device. Setting it up here moves it to this iPhone — the official app stops showing its code until you set it up there again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(spacing: 10) {
                Button {
                    dismiss()
                    onSetUp()
                } label: {
                    Text("Set up on this iPhone")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)

                // No "check again": a refresh cannot make this device the
                // registered one. Only setting the card up here moves it.
                //
                // And no casual dismissal - the app has nothing to offer in
                // this state, so swiping it away would leave a screen that
                // looks usable and is not. But a blocking sheet with no
                // alternative is a dead end: without this, someone who does
                // not want to move the card could not even reach Settings to
                // sign out. One deliberate exit, not an easy one.
                Button("Sign out", role: .destructive) {
                    dismiss()
                    onSignOut()
                }
                .font(.footnote)
            }
        }
        .padding(24)
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }
}
