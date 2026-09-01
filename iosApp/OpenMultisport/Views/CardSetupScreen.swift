import PhotosUI
import Shared
import SwiftUI

/// Runs MultiSport's real virtual-card setup so THIS device becomes the
/// registered one: SMS verification → photo (optional) → AssignVirtualAccess.
///
/// ⚠️ [MUTATES THE REAL ACCOUNT] It moves the card's virtual-access registration
/// onto this device's generated id, which stops the official app from showing
/// its QR until it is set up there again, and sends a real SMS. Submitting a
/// photo additionally spends a server-side verification slot and puts the card
/// back in review — which is why this app lets that step be skipped, though the
/// official one does not.
struct CardSetupScreen: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss

    private enum Stage { case intro, phone, code, photo, working, done, failed }
    @State private var stage: Stage = .intro
    @State private var phoneNumber = ""
    @State private var code = ""
    @State private var privacyAccepted = false
    @State private var marketingAccepted = false
    @State private var message: String?

    @State private var photo: UIImage?
    @State private var faceDetected: Bool?
    /// Set once setup finishes, so the last screen can say what actually
    /// happened to the photo rather than implying it always worked.
    @State private var photoOutcome: String?

    /// The fresh install GUID this device claims the card onto.
    private var installationId: String { CoreEnvironment.deviceId }

    /// The demo backend runs the same steps, so the flow is unchanged — only
    /// the warnings, which would be false, and the code, which is fixed.
    private var isDemo: Bool { CoreEnvironment.provider == .demo }

    var body: some View {
        NavigationStack {
            Form {
                switch stage {
                case .intro: introSection
                case .phone: phoneSection
                case .code: codeSection
                case .photo: photoSections
                case .working: Section { HStack { Spacer(); ProgressView("Working…"); Spacer() } }
                case .done: doneSection
                case .failed: failedSection
                }
            }
            .navigationTitle("Set up card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Not offered once the card is here: at that point the button
                // would undo the thing that just succeeded.
                if stage != .done {
                    ToolbarItem(placement: .cancellationAction) {
                        // Not "Cancel". Backing out of setup in generate mode
                        // leaves an account signed in on a device that holds no
                        // card, whose only screen is "the card is on another
                        // device" - a dead end that reads as a fault. Saying
                        // what it does, and doing it.
                        Button("Cancel setup", role: .destructive) {
                            Task { await cancelSetup() }
                        }
                        .tint(.red)
                        .disabled(stage == .working)
                    }
                }

                if stage == .photo {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Finish") { Task { await finish(submitPhoto: true) } }
                            .disabled(photo == nil)
                    }
                }
            }
        }
    }

    private var introSection: some View {
        Section {
            Button("Continue") { stage = .phone }
        } header: {
            Text("Activate on this device")
        } footer: {
            if isDemo {
                Text("The demo backend stands in for MultiSport here: no SMS is sent, any phone number is accepted, and the code is \(DemoBackend.shared.SMS_CODE).")
            } else {
                Text("This moves your MultiSport virtual card onto THIS device. Your official MultiSport app will stop showing its QR until you set it up there again. You'll get a real SMS with a code. The photo step is optional.")
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var phoneSection: some View {
        Section("Your MultiSport phone number") {
            TextField("+420 …", text: $phoneNumber)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
            Toggle("I accept the privacy policy", isOn: $privacyAccepted)
            Toggle("Marketing messages (optional)", isOn: $marketingAccepted)
        }
        Section {
            Button("Send SMS code") { Task { await sendSms() } }
                .disabled(phoneNumber.isEmpty || !privacyAccepted)
            if let message { Text(message).foregroundStyle(.red).font(.callout) }
        }
    }

    @ViewBuilder
    private var codeSection: some View {
        Section {
            TextField("Verification code", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
        } header: {
            Text(isDemo ? "Enter the demo code" : "Enter the code from the SMS")
        } footer: {
            if isDemo { Text("The demo code is \(DemoBackend.shared.SMS_CODE).") }
        }
        Section {
            Button("Confirm code") { Task { await confirm() } }
                .disabled(code.isEmpty)
            if let message { Text(message).foregroundStyle(.red).font(.callout) }
        }
    }

    /// The photo step.
    ///
    /// Two ways out, and they are not the same thing. Submitting a photo is the
    /// official app's route exactly: `SubmitPhotoChange` then, only if that was
    /// accepted, `AssignVirtualAccess`. Finishing without one is ours - the app
    /// always takes a picture here and has no photo-free route to the card move
    /// at all - and it exists so moving a card between your own phones need not
    /// spend a verification slot or put the card back in review.
    @ViewBuilder
    private var photoSections: some View {
        PhotoCaptureSections(image: $photo, faceDetected: $faceDetected) { message = $0 }

        Section {
            // Finishing *with* the photo is Finish, top right. This is the
            // other route, and it is not the same act, so it is not the same
            // button.
            Button("Finish without a photo") { Task { await finish(submitPhoto: false) } }
            if let message { Text(message).foregroundStyle(.red).font(.callout) }
        } footer: {
            Text("A new photo spends one of your limited photo-change slots and puts the card back in review until it is approved. Finishing without one keeps the photo the card already has — the official app always takes a picture here, so this path is this app's own.")
        }
    }

    @ViewBuilder
    private var doneSection: some View {
        Section {
            Label("Card activated on this device", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)

            // A photo that failed never gets here: it stops the card moving, so
            // the run goes back to the photo step instead of finishing.
            if photoOutcome != nil {
                Label("Photo submitted — the card is in review", systemImage: "clock.badge.checkmark")
                    .foregroundStyle(.orange)
            }

            Button("Done") { dismiss() }
        }
    }

    private var failedSection: some View {
        Section {
            Label(message ?? "Setup failed", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
            Button("Try again") { message = nil; stage = .phone }
        }
    }

    private func sendSms() async {
        message = nil
        stage = .working
        let status = (try? await model.client.setupRequestSms(
            phoneNumber: phoneNumber,
            privacyAccepted: privacyAccepted,
            marketingAccepted: marketingAccepted
        )) ?? "UNKNOWN"
        switch status {
        case "OK": stage = .code
        case "INVALID_PHONE": message = "That phone number wasn't accepted."; stage = .phone
        case "USER_SMS_LIMIT": message = "Too many SMS requests — try again later."; stage = .phone
        case "DEVICE_LIMIT_EXCEEDED": message = "Device assignment limit reached for this account."; stage = .phone
        case "TEMPORARY_PROBLEM": message = "Temporary problem — try again."; stage = .phone
        default: message = "Couldn't send the code (\(status))."; stage = .phone
        }
    }

    /// Registers this device against the account. Nothing has moved yet — the
    /// card is claimed in `finish()`, once the photo step has had its say.
    private func confirm() async {
        message = nil
        guard let codeInt = Int32(code) else { message = "The code must be digits."; return }
        stage = .working
        let confirmed = (try? await model.client.setupConfirmSms(
            phoneNumber: phoneNumber,
            code: codeInt,
            installationId: installationId
        )) ?? "UNKNOWN"
        guard confirmed == "OK" else {
            message = confirmMessage(confirmed)
            stage = .code
            return
        }
        stage = .photo
    }

    /// The photo record then the call that moves the card, in that order and in
    /// the core, so the Android flow cannot drift from this one.
    private func finish(submitPhoto: Bool) async {
        message = nil
        stage = .working
        guard let outcome = try? await model.client.finishCardSetup(
            installationId: installationId,
            submitPhoto: submitPhoto
        ) else {
            message = "Couldn't finish setup."
            stage = .failed
            return
        }

        guard outcome.isSuccess else {
            if outcome.blockedByPhoto {
                // The card has not moved and nothing is broken - the photo is
                // the only thing in the way, so stay on the step that fixes it.
                message = "The photo wasn't accepted (\(outcome.photoStatus ?? "UNKNOWN")), so the card was left where it is. Try another photo, or finish without one."
                stage = .photo
                return
            }
            message = outcome.assignStatus == "INSTALLATION_NOT_ACTIVE"
                ? "The device registration didn't take. Try the whole flow again."
                : "Couldn't move the card to this device (\(outcome.assignStatus))."
            stage = .failed
            return
        }

        // The card is ours; keep the face that was submitted with it.
        if submitPhoto, outcome.photoStatus == "OK", let photo {
            AvatarStore.save(photo, for: model.client.providerId, account: model.accountId)
        }
        photoOutcome = outcome.photoStatus
        await model.load(forceRefresh: true)
        stage = .done
    }

    /// Leaves the app somewhere a person can act.
    ///
    /// In generate mode this device has minted an installation id the account
    /// does not hold, so abandoning setup halfway lands on "the card is on
    /// another device" with no way forward but to come back here. Signing out
    /// drops the id and the session together, so the next sign-in starts clean.
    /// The official app's Skip abandons setup too - it just has a map to fall
    /// back to, and this app does not.
    private func cancelSetup() async {
        await model.signOut()
        dismiss()
    }

    private func confirmMessage(_ status: String) -> String {
        switch status {
        case "INVALID_CODE": return "That code was wrong. Check the SMS and try again."
        case "INVALID_PHONE": return "That phone number wasn't accepted."
        case "PHONE_ON_OTHER_ACCOUNT": return "That number is tied to a different account."
        case "DEVICE_LIMIT_EXCEEDED": return "Device assignment limit reached for this account."
        case "TEMPORARY_PROBLEM": return "Temporary problem — try again."
        // Anything else is the app admitting it does not know: either the
        // server answered with something unmapped, or the call failed - and
        // the status now carries which, in the server's or the network's own
        // words. Worth showing verbatim, because a confirmation code is spent
        // on the attempt whatever the outcome.
        default: return "Couldn't confirm the code. \(status)\n\nRequest a new code before trying again — the last one has been used."
        }
    }
}
