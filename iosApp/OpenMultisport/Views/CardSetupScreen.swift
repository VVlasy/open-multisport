import PhotosUI
import Shared
import SwiftUI

/// Runs MultiSport's real virtual-card setup so THIS device becomes the
/// registered one: SMS verification → photo → AssignVirtualAccess.
///
/// ⚠️ [MUTATES THE REAL ACCOUNT] It moves the card's virtual-access registration
/// onto this device's generated id, which stops the official app from showing
/// its QR until it is set up there again, and sends a real SMS. The photo is
/// part of the run, as it is in the official app: it spends a server-side
/// verification slot and leaves the card unverified until someone at reception
/// looks at it.
///
/// Drawn as one screen rather than a staged `Form`: the card at the top
/// completes as the flow goes, the three steps under it are listed before you
/// start and collapse to a tick with their answer once done, and the one filled
/// button stays pinned at the bottom throughout. Nothing here is a list row you
/// could mistake for a setting.
struct CardSetupScreen: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss

    /// There is no `.working`: a spinner in the pinned button is enough, and
    /// swapping the whole screen out for one made the layout jump on every call.
    private enum Stage: Int { case intro, phone, code, photo, done, failed }
    @State private var stage: Stage = .intro

    /// Every step change goes through here.
    ///
    /// The last one earns it most: the checklist gives way to the result, the
    /// card seals itself and the button changes what it does, and unanimated
    /// that was three simultaneous cuts - it read as a glitch rather than as
    /// having arrived somewhere.
    private func advance(to next: Stage) {
        withAnimation(.snappy(duration: 0.32)) { stage = next }
    }
    @State private var isBusy = false

    @State private var phoneNumber = ""
    @State private var code = ""
    @State private var privacyAccepted = false
    @State private var marketingAccepted = false
    /// The error belonging to the open step, shown under its input.
    @State private var message: String?

    @State private var photo: UIImage?
    @State private var faceDetected: FaceCheck.Result?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    /// Whether the card was on no device when this sheet opened. See
    /// `isFirstActivation`.
    @State private var openedUnregistered = false

    /// The install GUID this device claims the card onto: the one it holds,
    /// minted now if it has none - after a revoke, say, when the old one left
    /// with the watch. Empty only while a watch still holds the id, and setup
    /// is not offered in that state.
    private var installationId: String { model.client.ensureInstallationId() ?? "" }

    /// The demo backend runs the same steps, so the flow is unchanged — only
    /// the warnings, which would be false, and the code, which is fixed.
    private var isDemo: Bool { CoreEnvironment.provider == .demo }

    /// Demo underneath, but presented as production - App Review's path. The
    /// code hints and demo callouts are hidden while this is on.
    private var showsDemoHints: Bool { isDemo && !CoreEnvironment.isReviewMode }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        SetupCardHero(
                            name: heroName,
                            subtitle: heroSubtitle,
                            photo: stage == .done ? photo : nil,
                            chip: heroChip,
                            chipTint: heroChipTint,
                            isSealed: stage == .done
                        )

                        if stage == .done {
                            // Wrapped so the transition has a single view to
                            // attach to: `doneBody` is a builder of two, and a
                            // transition on the pair is not the same thing.
                            VStack(spacing: 16) { doneBody }
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 14)),
                                    removal: .opacity
                                ))
                        } else {
                            steps
                                .transition(.opacity)
                            warning
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                }

                footer
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(stage == .done ? "Card activated" : "Set up virtual card")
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
                        // Red only when backing out costs something: in the
                        // moves-the-card case it signs the account out. A new
                        // user activating for the first time just closes the
                        // sheet, and a red button there read as danger where
                        // none exists.
                        Button(model.isCardUnregistered ? "Cancel" : "Cancel setup",
                               role: model.isCardUnregistered ? .cancel : .destructive) {
                            Task { await cancelSetup() }
                        }
                        .tint(model.isCardUnregistered ? nil : .red)
                        .disabled(isBusy)
                    }
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear { openedUnregistered = model.isCardUnregistered }
    }

    // ------------------------------------------------------------------ hero

    private var heroName: String? {
        // Only once the account has actually answered for this device. Before
        // that the placeholder is the honest drawing.
        guard stage.rawValue >= Stage.photo.rawValue else { return nil }
        return model.snapshot?.card.holderName ?? model.snapshot?.member?.displayName
    }

    private var heroSubtitle: String? {
        guard let snapshot = model.snapshot else { return nil }
        return [snapshot.card.planName, snapshot.card.displayNumber]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var heroChip: String {
        switch stage {
        case .done: return L("On this iPhone")
        case .photo: return L("Photo needed")
        case .failed: return L("Not set up")
        default: return L("Not on this iPhone")
        }
    }

    private var heroChipTint: Color {
        switch stage {
        case .done: return .green
        case .photo: return .accentColor
        case .failed: return .red
        default: return .secondary
        }
    }

    // ----------------------------------------------------------------- steps

    private func state(of step: Stage, answer: String? = nil) -> SetupStepState {
        if stage == .failed { return step == .phone ? .failed : .waiting }
        if stage == .done || stage.rawValue > step.rawValue { return .done(answer) }
        return stage == step ? .active : .waiting
    }

    @ViewBuilder
    private var steps: some View {
        SetupStepList {
            SetupStep(
                "Your phone number",
                detail: stage == .intro ? "The one MultiSport has on file" : nil,
                state: state(of: .phone, answer: phoneNumber),
                content: { phoneStep }
            )
            SetupStepDivider()
            SetupStep(
                "Code from the SMS",
                detail: stage == .intro ? "Sent to that number" : nil,
                state: state(of: .code, answer: L("Verified")),
                content: { codeStep }
            )
            SetupStepDivider()
            SetupStep(
                "A photo of your face",
                detail: stage == .intro ? "Goes on the card, as in the official app" : nil,
                state: state(of: .photo, answer: L("Uploaded")),
                content: { photoStep }
            )
        }
    }

    @ViewBuilder
    private var phoneStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The example prefix is the chosen region's, not Czechia's:
            // a Turkish member should not be shown +420 as the pattern.
            TextField("+\(CoreEnvironment.regions.first(where: { $0.code == CoreEnvironment.region })?.diallingCode ?? "420") …", text: $phoneNumber)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .padding(.horizontal, 13)
                .frame(height: 46)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color(.separator))
                }

            Toggle(isOn: $privacyAccepted) {
                Text("I accept the privacy policy").font(.subheadline)
            }
            // The document being accepted, one tap away - a consent toggle
            // with nothing to read is a signature on a blank page.
            if let region = CoreEnvironment.regions.first(where: { $0.code == CoreEnvironment.region }),
               let terms = URL(string: region.termsUrl), !region.termsUrl.isEmpty {
                Link(destination: terms) {
                    Label("Terms of use", systemImage: "arrow.up.right")
                        .font(.footnote)
                        .labelStyle(.titleAndIcon)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Toggle(isOn: $marketingAccepted) {
                Text("Marketing messages — optional")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            inlineMessage
        }
        .toggleStyle(.switch)
    }

    @ViewBuilder
    private var codeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            // One field rather than a row of boxes: boxes look tidier and break
            // the SMS autofill this step exists to be filled by.
            TextField("Code", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.title2.monospacedDigit())
                .tracking(6)
                .multilineTextAlignment(.center)
                .frame(height: 52)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color(.separator))
                }

            Text(showsDemoHints ? "The demo code is \(String(DemoBackend.shared.SMS_CODE))."
                 : CoreEnvironment.isReviewMode ? "Enter the verification code for this account."
                 : "Sent to \(phoneNumber).")
                .font(.caption)
                .foregroundStyle(.secondary)
            inlineMessage
        }
    }

    @ViewBuilder
    private var photoStep: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let photo {
                HStack(alignment: .top, spacing: 13) {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 78, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                    VStack(alignment: .leading, spacing: 6) {
                        FaceCheckLabel(faceDetected: faceDetected)
                        Text("This becomes the photo on your card.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("A clear photo of your face, taken now or picked from your library.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 9) {
                // The camera first: the photo this asks for is the holder's
                // face, and the usual answer to "we need your face" is to take
                // one now. Both labels stay short enough not to wrap, because a
                // wrapped one makes the pair different heights.
                if CameraPicker.isAvailable {
                    Button { showCamera = true } label: {
                        Label(photo == nil ? "Take photo" : "Retake", systemImage: "camera.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Library", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.regular)

            inlineMessage
        }
        .onChange(of: pickerItem) { _, newItem in
            Task { await pick(newItem) }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { captured in
                photo = captured
                faceDetected = nil
                Task { faceDetected = await FaceCheck.check(captured) }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var inlineMessage: some View {
        if let message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // ------------------------------------------------------------------ done

    @ViewBuilder
    private var doneBody: some View {
        VStack(spacing: 4) {
            Text("Your card is here")
                .font(.title2.bold())
            Text("Open the Card tab to check in.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 6)

        VStack(spacing: 0) {
            outcomeRow(
                symbol: "checkmark.circle.fill",
                tint: .green,
                title: "Card on this iPhone",
                caption: nil
            )
            SetupStepDivider()
            outcomeRow(
                symbol: "clock.fill",
                tint: .orange,
                title: "Photo will be verified",
                caption: "Checked at reception on your next visit. The card works in the meantime."
            )
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func outcomeRow(symbol: String, tint: Color, title: LocalizedStringKey, caption: LocalizedStringKey?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(tint)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // --------------------------------------------------------------- warning

    /// On the intro, so it can be declined before an SMS is spent, and then on
    /// every step from the code onward - but only when there is a card
    /// somewhere to move.
    ///
    /// It used to name the last step as the one that moves the card. That is
    /// where `AssignVirtualAccess` is called, but confirming the code is what
    /// registers this installation against the account, and the old device may
    /// already be retired by then. The app cannot see which, so it stops
    /// claiming: from the code step on, the warning stands unchanged, and
    /// nobody is told they still have a way back that they may not have.
    @ViewBuilder
    private var warning: some View {
        if showsDemoHints {
            if stage == .intro {
                SetupCallout(
                    symbol: "info.circle.fill",
                    tint: .accentColor,
                    lead: "This is the demo backend.",
                    body_: "No SMS is sent, any phone number is accepted, and the code is \(String(DemoBackend.shared.SMS_CODE))."
                )
            }
        } else if isFirstActivation {
            // Nothing to take away from anywhere, so nothing to warn about.
            // Said once, in the app's own colour, and not repeated on the step
            // that would otherwise have been the point of no return.
            if stage == .intro {
                SetupCallout(
                    symbol: "info.circle.fill",
                    tint: .accentColor,
                    lead: "Your card is not on any device yet.",
                    body_: "Setting it up here activates it for the first time — nothing stops working anywhere else."
                )
            }
        } else if stage == .intro {
            // Informational, not alarmed: landing here is the normal first-run
            // state for a new device. The amber tone waits for the step where
            // the move actually starts.
            SetupCallout(
                symbol: "info.circle.fill",
                tint: .accentColor,
                lead: "Your card is active on another device.",
                body_: "Setting it up here moves it to this iPhone — the official app stops showing its code until you set it up there again."
            )
        } else if stage == .code || stage == .photo {
            SetupCallout(
                lead: "From here the card moves to this iPhone.",
                body_: "Your official MultiSport app stops showing its QR until you set it up there again."
            )
        }
    }

    /// True when the server had the card on no device at all as this sheet
    /// opened, so the run activates it rather than taking it off somewhere.
    ///
    /// Sampled once, on appear: `finish()` claims the card and the live answer
    /// flips underneath, which would rewrite the run's own history.
    private var isFirstActivation: Bool { openedUnregistered }

    // ---------------------------------------------------------------- footer

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 8) {
            switch stage {
            case .intro:
                SetupPrimaryButton(title: "Start", busy: isBusy) { advance(to: .phone) }
            case .phone:
                SetupPrimaryButton(
                    title: "Send code",
                    busy: isBusy,
                    disabled: phoneNumber.isEmpty || !privacyAccepted
                ) { Task { await sendSms() } }
                caption(CoreEnvironment.isReviewMode
                    ? "A verification code is required on the next step."
                    : "MultiSport sends a real SMS to this number.")
            case .code:
                SetupPrimaryButton(title: "Confirm", busy: isBusy, disabled: code.isEmpty) {
                    Task { await confirm() }
                }
            case .photo:
                SetupPrimaryButton(
                    title: "Finish — claim the card",
                    busy: isBusy,
                    disabled: photo == nil
                ) { Task { await finish() } }
                if photo == nil { caption("A photo is part of setting the card up.") }
            case .done:
                SetupPrimaryButton(title: "Done") { dismiss() }
            case .failed:
                SetupPrimaryButton(title: "Start again") {
                    message = nil
                    code = ""
                    advance(to: .phone)
                }
            }
        }
        // Keyed on the step so the button crossfades into its next job rather
        // than having its label swapped underneath the finger.
        .id(stage)
        .transition(.opacity)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }

    // ------------------------------------------------------------------ work

    private func pick(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        message = nil
        photo = nil
        faceDetected = nil
        guard let picked = await FaceCheck.load(item) else {
            message = L("Could not load the selected image.")
            return
        }
        photo = picked
        faceDetected = await FaceCheck.check(picked)
    }

    private func sendSms() async {
        message = nil
        isBusy = true
        defer { isBusy = false }
        let status = (try? await model.client.setupRequestSms(
            phoneNumber: phoneNumber,
            privacyAccepted: privacyAccepted,
            marketingAccepted: marketingAccepted
        )) ?? "UNKNOWN"
        switch status {
        case "OK": advance(to: .code)
        case "INVALID_PHONE": message = L("That phone number wasn't accepted.")
        case "USER_SMS_LIMIT": message = L("Too many SMS requests — try again later.")
        case "DEVICE_LIMIT_EXCEEDED": message = L("Device assignment limit reached for this account.")
        case "TEMPORARY_PROBLEM": message = L("Temporary problem — try again.")
        default: message = L("Couldn't send the code (\(status)).")
        }
    }

    /// Registers this device against the account.
    ///
    /// `AssignVirtualAccess` in `finish()` is what this app calls to claim the
    /// card, but registering the installation here may already retire the one
    /// the account held before - the server does not say, and the official app
    /// never has a moment between the two to find out. The warning is on screen
    /// from this step onward for that reason: treat the confirmation as the
    /// point of no return, because it may be.
    private func confirm() async {
        message = nil
        guard let codeInt = Int32(code) else { message = L("The code must be digits."); return }
        isBusy = true
        defer { isBusy = false }
        let confirmed = (try? await model.client.setupConfirmSms(
            phoneNumber: phoneNumber,
            code: codeInt,
            installationId: installationId
        )) ?? "UNKNOWN"
        guard confirmed == "OK" else {
            message = confirmMessage(confirmed)
            return
        }
        // The account will answer for this device now, so the hero can stop
        // drawing placeholders.
        await model.load(forceRefresh: true)
        advance(to: .photo)
    }

    /// The photo record then the call that moves the card, in that order and in
    /// the core, so the Android flow cannot drift from this one.
    ///
    /// Always with the photo. The core still takes a `submitPhoto` flag — the
    /// Android flow uses it — but this app no longer offers a route past the
    /// step, because two buttons that looked alike while one of them quietly
    /// spent a verification slot was the worst moment in the old flow.
    private func finish() async {
        message = nil
        isBusy = true
        defer { isBusy = false }
        guard let outcome = try? await model.client.finishCardSetup(
            installationId: installationId,
            submitPhoto: true
        ) else {
            message = L("Couldn't finish setup.")
            return
        }

        guard outcome.isSuccess else {
            if outcome.blockedByPhoto {
                // The card has not moved and nothing is broken - the photo is
                // the only thing in the way, so stay on the step that fixes it.
                message = L("The photo wasn't accepted (\(outcome.photoStatus ?? "UNKNOWN")), so the card was left where it is. Try another one.")
                return
            }
            message = outcome.assignStatus == "INSTALLATION_NOT_ACTIVE"
                ? L("The device registration didn't take. Start the flow again.")
                : L("Couldn't move the card to this device (\(outcome.assignStatus)).")
            advance(to: .failed)
            return
        }

        // The card is ours; keep the face that was submitted with it.
        if outcome.photoStatus == "OK", let photo {
            AvatarStore.save(photo, for: model.client.providerId, account: model.accountId)
        }
        // The card now lives here, so the messages about it should arrive here.
        await model.registerForNotifications()
        await model.load(forceRefresh: true)
        advance(to: .done)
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
        // Only signs out when backing out would actually strand the account. It
        // does when the card lives on another device: this one has minted an id
        // the account does not hold, and the only screen left says so with no
        // way forward. With the card registered nowhere, "set up your card" is
        // a perfectly good place to land - and this sheet opens on its own in
        // that case, so signing someone out of something they never asked for
        // would be its own dead end.
        if !model.isCardUnregistered { await model.signOut() }
        dismiss()
    }

    private func confirmMessage(_ status: String) -> String {
        switch status {
        case "INVALID_CODE": return L("That code was wrong. Check the SMS and try again.")
        case "INVALID_PHONE": return L("That phone number wasn't accepted.")
        case "PHONE_ON_OTHER_ACCOUNT": return L("That number is tied to a different account.")
        case "DEVICE_LIMIT_EXCEEDED": return L("Device assignment limit reached for this account.")
        case "TEMPORARY_PROBLEM": return L("Temporary problem — try again.")
        // Anything else is the app admitting it does not know: either the
        // server answered with something unmapped, or the call failed - and
        // the status now carries which, in the server's or the network's own
        // words. Worth showing verbatim, because a confirmation code is spent
        // on the attempt whatever the outcome.
        default: return L("Couldn't confirm the code. \(status)\n\nRequest a new code before trying again — the last one has been used.")
        }
    }
}
