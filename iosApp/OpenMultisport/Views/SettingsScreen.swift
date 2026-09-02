import PhotosUI
import Shared
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @State private var provider = CoreEnvironment.provider
    @State private var region = CoreEnvironment.region ?? "cz"
    @State private var marketingConsent = false
    @State private var systemConsent = false
    @State private var consentsLoaded = false
    @State private var showPhotoChange = false
    @State private var showRevokeConfirm = false
    @State private var showReclaimProgress = false
    @State private var showTransferProgress = false
    @State private var deviceMatching: String?
    @State private var smsViaEmail: String?
    @State private var showWatchDetails = false
    @State private var showRegistrationDetails = false

    /// Ten taps on the installation id, the usual way in. Sticky once found,
    /// because making someone tap ten times twice is a joke that stops being
    /// funny immediately.
    @AppStorage("developerMode") private var developerMode = false
    /// Full brightness while the code is on screen. On by default - a dim
    /// screen is the most common reason a reader will not scan.
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    @State private var developerTaps = 0
    @State private var developerAvatarItem: PhotosPickerItem?
    @State private var avatarRevision = 0
    /// The demo backend is a Kotlin singleton, so SwiftUI cannot observe it.
    /// Bumped by every demo control to redraw the state lines above them.
    @State private var demoRevision = 0

    /// Which device id the login uses. "copy" impersonates the registered
    /// device (read-only, QR immediately); "generate" mints a fresh id that must
    /// be claimed via card setup before it shows a code.
    @AppStorage("loginDeviceMode") private var loginDeviceMode = "generate"
    @State private var showCardSetup = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Full brightness on card screen", isOn: $cardFullBrightness)

                    if provider == .multisport {
                        Picker("Region", selection: $region) {
                            ForEach(CoreEnvironment.regions, id: \.code) { r in
                                Text(r.displayName).tag(r.code)
                            }
                        }
                        .onChange(of: region) { _, newValue in
                            Task {
                                // The session belongs to the old region's
                                // account - and so does the watch's copy of the
                                // card, so this has to go through the helper
                                // that revokes it, not model.signOut() alone.
                                await signOut()
                                CoreEnvironment.region = newValue
                                model.replaceClient(CoreEnvironment.rebuildClient())
                            }
                        }
                    }
                } header: {
                    Text("General")
                } footer: {
                    if provider == .multisport {
                        Text("The country your MultiSport account belongs to. Changing it signs you out.")
                    }
                }

                // Signed out, most of this page is dead controls - consents
                // and photos belong to an account, the watch belongs to a card.
                // What remains is what actually works: general preferences and
                // this device's own identity.
                if model.isSignedIn {
                    Section {
                        Toggle("Marketing", isOn: $marketingConsent)
                            .onChange(of: marketingConsent) { _, _ in saveConsents() }
                        Toggle("System", isOn: $systemConsent)
                            .onChange(of: systemConsent) { _, _ in saveConsents() }
                    } header: {
                        Text("Notifications")
                    } footer: {
                        Text("Controls which push notifications the backend sends.")
                    }

                    // No card on this device, no face to change - the call
                    // carries the installation id, and there isn't one.
                    if !model.needsCardSetup {
                        Section("Photo") {
                            Button {
                                showPhotoChange = true
                            } label: {
                                Label("Change photo", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }

                    watchSection
                }

                registrationSection

                if developerMode {
                    developerSection
                }

                if model.isSignedIn {
                    Section {
                        Button("Sign out", role: .destructive) {
                            Task { await signOut() }
                        }
                    } footer: {
                        if model.cardLocation == .watch {
                            Text("Signing out also revokes the card on your Apple Watch.")
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
            .sheet(isPresented: $showCardSetup) { CardSetupScreen() }
            .sheet(isPresented: $showReclaimProgress) {
                CustodyProgressSheet(handoff: .toPhone, onConfirm: performReclaim)
            }
            .sheet(isPresented: $showTransferProgress) {
                CustodyProgressSheet(handoff: .toWatch, onConfirm: performTransfer)
            }
            .task { await loadConsents() }
            .task { await loadDeviceInfo() }
            .alert("Revoke card from Apple Watch", isPresented: $showRevokeConfirm) {
                Button("Revoke from Watch", role: .destructive) { performRevoke() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The watch has been disconnected for over 48 hours. Revoking will block the QR code on the watch the next time it connects, and return the card to your phone.\n\nThis prevents duplicate cards on multiple devices.")
            }
        }
    }

    // MARK: - Apple Watch

    @ViewBuilder
    private var watchSection: some View {
        Section {
            watchStatusPanel
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            watchActions

            DisclosureGroup("Connection details", isExpanded: $showWatchDetails) {
                watchDetails
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            // The explanation still belongs where a Form puts explanations, not
            // floating inside a disabled button's label. What changed is that it
            // now comes from the same value the panel reads, so it can no longer
            // be dropped: the old one was gated on `cardLocation == .phone`,
            // which silently swallowed the reason in the `.watch` branch - the
            // one branch where a missing watch app actually strands the card.
            Text(watchStatus.explanation)
        }
    }

    /// The one fact this section leads with: where the card is, and whether
    /// anything needs doing about it.
    private struct WatchStatus {
        enum Symbol { case transferToWatch, system(String) }
        let symbol: Symbol
        let tint: Color
        let title: String
        var caption: String?
        var captionSymbol: String?
        var busy: Bool = false
        let explanation: String
    }

    /// Computed on every render, never cached in `@State`: `cardLocation`,
    /// `isDeviceSuperseded` and `canRevokeFromWatch` are computed reads that
    /// change without anything publishing, so a stored copy would sit there
    /// being wrong.
    private var watchStatus: WatchStatus {
        // The order is the design. Both in-flight hand-offs come before custody
        // because custody lies during both - a transfer leaves it on the phone
        // until the watch confirms, a reclaim flips it to the phone before the
        // watch has heard anything - and the supersede comes before everything,
        // because a card that has moved makes the rest of the section moot.
        if model.cardLocation == .watch, model.isDeviceSuperseded {
            return WatchStatus(
                symbol: .system("exclamationmark.triangle.fill"),
                tint: .red,
                title: "The card has moved to another device",
                explanation: "Your watch is still showing a code that no longer works. Setting the card up on this iPhone brings it back, and the other device stops working."
            )
        }

        if connectivity.isTransferPending {
            return WatchStatus(
                symbol: .transferToWatch,
                tint: .accentColor,
                title: "Handing the card to your Apple Watch",
                caption: "Open the app on your watch to finish",
                captionSymbol: "applewatch.radiowaves.left.and.right",
                busy: true,
                explanation: "The card stays on this iPhone until the watch confirms it has taken it, so nothing is lost if the watch is asleep."
            )
        }

        if connectivity.isReclaimPending {
            return WatchStatus(
                symbol: .system("iphone"),
                tint: .accentColor,
                title: "Returning the card to this iPhone",
                busy: true,
                explanation: "The card works here again already. Your watch stops showing the code the next time it wakes."
            )
        }

        switch model.cardLocation {
        case .phone:
            if let block = transferBlock {
                return WatchStatus(
                    symbol: .system(block.symbol),
                    tint: block.tint,
                    title: block.title,
                    explanation: block.detail
                )
            }
            return WatchStatus(
                symbol: .transferToWatch,
                tint: .accentColor,
                title: "Card is on this iPhone",
                explanation: "Transfer it and your watch checks you in on its own — the code leaves this iPhone until you bring it back."
            )

        case .watch:
            // Guarded on `hasActivatedSession` as well: every flag starts false,
            // so the bare check flashed an orange warning for the first moments
            // after every launch.
            if connectivity.hasActivatedSession,
               connectivity.isWatchPaired,
               !connectivity.isWatchAppInstalled {
                return WatchStatus(
                    symbol: .system("applewatch.slash"),
                    tint: .orange,
                    title: "Card is on your Apple Watch",
                    caption: watchContactCaption,
                    captionSymbol: "applewatch.radiowaves.left.and.right",
                    explanation: "The watch app is no longer installed, so the card cannot be reached there. Return it to this iPhone to use it again."
                )
            }
            return WatchStatus(
                symbol: .system("applewatch"),
                tint: .accentColor,
                title: "Card is on your Apple Watch",
                caption: watchContactCaption,
                captionSymbol: "applewatch.radiowaves.left.and.right",
                explanation: "Your watch checks you in on its own, with or without this phone. If it stays disconnected for over 48 hours you can revoke the card from here."
            )

        case .revoked:
            return WatchStatus(
                symbol: .system("xmark.circle.fill"),
                tint: .red,
                title: "Card was revoked from your Apple Watch",
                explanation: "Your watch stops showing the code the next time it connects. Bring the card back to this iPhone to use it here."
            )

        default:
            // `CardLocation` bridges from Kotlin as a non-frozen enum, so this
            // arm has to exist even though only the three above occur.
            return WatchStatus(
                symbol: .system("questionmark.circle"),
                tint: .secondary,
                title: "The card's location is unclear",
                explanation: "This iPhone cannot tell where the card ended up. Bringing it back here is safe — it only changes what this iPhone believes, and sends nothing to the watch."
            )
        }
    }

    @ViewBuilder
    private var watchStatusPanel: some View {
        let status = watchStatus
        SectionStatusPanel(
            tint: status.tint,
            title: status.title,
            caption: status.caption,
            captionSymbol: status.captionSymbol,
            busy: status.busy
        ) {
            switch status.symbol {
            case .transferToWatch: TransferToWatchGlyph(size: 28)
            case .system(let name): Image(systemName: name)
            }
        }
    }

    /// The same fact the card screen shows, in the same words - and, like there,
    /// only when there is a date. "Never" was the honest answer to the wrong
    /// question: the stamp only accrues while the card is on the watch, so it
    /// read "Never" forever for someone who wears one daily.
    private var watchContactCaption: String? {
        guard let seen = connectivity.lastWatchContactAt else { return nil }
        return "Checked in \(seen.formatted(.relative(presentation: .named)))"
    }

    @ViewBuilder
    private var watchActions: some View {
        switch model.cardLocation {
        case .phone:
            Button {
                showTransferProgress = true
            } label: {
                Label {
                    Text("Transfer card to Watch")
                } icon: {
                    TransferToWatchGlyph(size: 17)
                }
            }
            // Also disabled while a hand-off is in flight either way. The button
            // used to stay live during both, so a second `transferUserInfo`
            // could be queued behind the first, or a transfer started while a
            // reclaim the watch had not seen yet was still on its way.
            .disabled(transferBlock != nil
                      || connectivity.isTransferPending
                      || connectivity.isReclaimPending)

        case .watch:
            Button {
                showReclaimProgress = true
            } label: {
                Label("Return card to phone", systemImage: "iphone")
            }

            if model.canRevokeFromWatch {
                Button(role: .destructive) {
                    showRevokeConfirm = true
                } label: {
                    Label("Revoke from watch (48h disconnected)", systemImage: "xmark.circle")
                }
            }

        case .revoked:
            // Deliberately not the same call as the `.watch` button above: the
            // watch has already been sent the revoke, so there is nothing to
            // wait for and a `sendReclaim()` would ship a second, contradictory
            // instruction. Two identical-looking buttons doing materially
            // different things was the trap, so this one says the smaller thing
            // it actually does.
            Button {
                model.reclaimToPhone()
            } label: {
                Label("Use the card on this iPhone again", systemImage: "iphone")
            }

        default:
            // Used to be a dead end - a row saying "Unknown" and no way out.
            // The reclaim is the safe reset: it writes PHONE locally and sends
            // nothing to anyone.
            Button {
                model.reclaimToPhone()
            } label: {
                Label("Use the card on this iPhone again", systemImage: "iphone")
            }
        }
    }

    /// The diagnostics, behind a disclosure. None of it is a health signal and
    /// none of it is presented as one.
    @ViewBuilder
    private var watchDetails: some View {
        LabeledContent("Watch app") {
            if !connectivity.hasActivatedSession {
                StatusPill(text: "Checking", color: .secondary)
            } else if !connectivity.isWatchPaired {
                StatusPill(text: "No watch paired", systemImage: "applewatch.slash", color: .secondary)
            } else if connectivity.isWatchAppInstalled {
                StatusPill(text: "Installed", systemImage: "applewatch", color: .green)
            } else {
                StatusPill(text: "Not installed", systemImage: "applewatch.slash", color: .orange)
            }
        }

        LabeledContent("Watch app open now") {
            // No colour. "No" is the normal, healthy reading for a watch on a
            // wrist - reachability is only true while the watch app is
            // frontmost - and the old green/grey pair dressed the ordinary case
            // up as a fault.
            Text(connectivity.isWatchReachable ? "Yes" : "No")
                .foregroundStyle(.secondary)
        }

        LabeledContent("Last watch contact") {
            if let seen = connectivity.lastWatchContactAt {
                Text(seen, format: .relative(presentation: .named))
            } else if model.cardLocation == .watch {
                Text("Not yet").foregroundStyle(.secondary)
            } else {
                Text("Only while the card is there").foregroundStyle(.secondary)
            }
        }

        LabeledContent("Card sent to watch") {
            // In memory only, and the phone sends nothing at all while the card
            // is on the watch - so this is a fact about this app session, not
            // about the watch's health, and it is labelled as one.
            if let synced = connectivity.lastSyncedAt {
                Text(synced, format: .dateTime.hour().minute().second())
            } else {
                Text("Not since this app started").foregroundStyle(.secondary)
            }
        }

        Text("\"Watch app open now\" is only yes while OpenMultisport is on screen on the watch. Checking in from your wrist does not need it.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    /// Why the transfer is unavailable, or nil when it is fine.
    ///
    /// Still the one place the precedence lives; it returns the four things the
    /// section needs to draw the state rather than one string, so the blocked
    /// cases stop looking identical to each other.
    private struct TransferBlock {
        let title: String
        let detail: String
        let symbol: String
        let tint: Color
    }

    private var transferBlock: TransferBlock? {
        if !connectivity.isWatchAppInstalled {
            // "Paired but no app" and "no watch at all" had one sentence between
            // them, which told half the audience to install an app on a watch
            // they do not own. `isWatchPaired` was published and rendered
            // nowhere.
            guard connectivity.hasActivatedSession, connectivity.isWatchPaired else {
                return TransferBlock(
                    title: "No Apple Watch yet",
                    detail: "Pair an Apple Watch with this iPhone and install OpenMultisport on it to check in from your wrist.",
                    symbol: "applewatch.slash",
                    tint: .secondary
                )
            }
            return TransferBlock(
                title: "Watch app not installed",
                detail: "Install the watch app first: open the Watch app on this iPhone and turn on OpenMultisport.",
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
                title: "No card loaded yet",
                detail: "Pull to refresh on the Card tab and the transfer becomes available.",
                symbol: "creditcard",
                tint: .orange
            )
        }
        if model.needsCardSetup {
            return model.isRegisteredElsewhere
                ? TransferBlock(
                    title: "The card is on another device",
                    detail: "The card is registered to another device, so there is no code to put on the watch. Set it up on this iPhone first.",
                    symbol: "iphone.badge.exclamationmark",
                    tint: .red)
                : TransferBlock(
                    title: "The card is not set up yet",
                    detail: "The card is not set up on this iPhone yet, so there is no code to transfer. Set it up and the transfer becomes available.",
                    symbol: "creditcard.trianglebadge.exclamationmark",
                    tint: .orange)
        }
        return nil
    }

    // MARK: - Device registration

    @ViewBuilder
    private var registrationSection: some View {
        Section {
            // No tinted panel here, on purpose. The watch section is a filled
            // card and this one is a bare row with a coloured glyph, so two
            // sections that used to be indistinguishable grey lists now read as
            // two different kinds of thing at a glance.
            Label {
                Text(registrationStatus.title)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: registrationStatus.symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(registrationStatus.tint)
                    .frame(width: 26)
            }
            .padding(.vertical, 2)

            // `isRegisteredElsewhere` is also true with no snapshot, where
            // `needsCardSetup` is false - which left the red row and its footer
            // on screen with no button underneath at all.
            if model.isSignedIn, model.needsCardSetup || model.isRegisteredElsewhere {
                Button {
                    showCardSetup = true
                } label: {
                    Label("Set up card on this iPhone", systemImage: "iphone.badge.exclamationmark")
                }
            }

            // The verdict, not the puzzle. Both ids were already here; asking
            // someone to compare two middle-truncated GUIDs by eye was asking
            // them to do the one piece of work the code can do.
            LabeledContent("Registration") {
                if let registered = registeredInstallationId {
                    if registered.caseInsensitiveCompare(CoreEnvironment.deviceId) == .orderedSame {
                        StatusPill(text: "This install", systemImage: "checkmark.circle.fill", color: .green)
                    } else {
                        StatusPill(text: "Another install", systemImage: "iphone.badge.exclamationmark", color: .red)
                    }
                } else {
                    StatusPill(text: "Nowhere", systemImage: "circle.dashed", color: .secondary)
                }
            }

            IdentityRow(label: "This install", value: .id(CoreEnvironment.deviceId))
                // Ten taps here is the only way into the developer section, and
                // `contentShape` is what makes the whole row a target rather
                // than the glyphs of the text.
                .contentShape(Rectangle())
                .onTapGesture(perform: countDeveloperTap)

            IdentityRow(
                label: "Card registered to",
                value: registeredInstallationId.map { IdentityRow.Value.id($0) }
                    ?? .prose("Not registered on any device")
            )

            // The two server-side answers, behind a disclosure: they are the
            // jargon in this section, and the row above already gives the
            // verdict they are evidence for.
            DisclosureGroup("Diagnostics", isExpanded: $showRegistrationDetails) {
                LabeledContent("Device matching") {
                    if let matching = deviceMatching {
                        // "Active, not matching" used to be set exactly like
                        // "Matching" - same weight, same colour, opposite
                        // meaning.
                        Text(matching)
                            .foregroundStyle(matching == "Matching" ? Color.green : .secondary)
                    } else {
                        Text("…").foregroundStyle(.secondary)
                    }
                }

                LabeledContent("SMS via email") {
                    if let allowed = smsViaEmail {
                        Text(allowed).foregroundStyle(.secondary)
                    } else {
                        Text("…").foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Device registration")
        } footer: {
            if let explanation = registrationStatus.explanation {
                Text(explanation)
            }
        }
    }

    private struct RegistrationStatus {
        let symbol: String
        let tint: Color
        let title: String
        var explanation: String?
    }

    private var registrationStatus: RegistrationStatus {
        // The same branches and precedence the old "This device" row had -
        // elsewhere beats not-set-up, and both beat a stored binding - with the
        // signed-out case named rather than falling through to "Not yet seen",
        // which was true and useless.
        guard model.isSignedIn else {
            return RegistrationStatus(
                symbol: "person.crop.circle.badge.questionmark",
                tint: .secondary,
                title: "Sign in to see where the card is registered"
            )
        }
        if model.isRegisteredElsewhere {
            return RegistrationStatus(
                symbol: "iphone.badge.exclamationmark",
                tint: .red,
                title: "The card is registered to another device",
                explanation: "This iPhone and its Apple Watch both stay dark while it is. Setting it up here moves it, and the other device stops working."
            )
        }
        if model.needsCardSetup {
            return RegistrationStatus(
                symbol: "creditcard.trianglebadge.exclamationmark",
                tint: .orange,
                title: "The card is not set up on any device",
                explanation: "This card has no virtual access anywhere yet. Set it up here to get a code."
            )
        }
        if model.client.readDeviceBinding().installationId != nil {
            return RegistrationStatus(
                symbol: "checkmark.circle.fill",
                tint: .green,
                title: "This iPhone holds the card"
            )
        }
        return RegistrationStatus(
            symbol: "iphone",
            tint: .secondary,
            title: "This iPhone has not claimed the card yet"
        )
    }


    @ViewBuilder
    private var developerSection: some View {
        Section {
            Picker("Backend", selection: $provider) {
                ForEach(ProviderChoice.allCases, id: \.self) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
            .onChange(of: provider) { _, newValue in
                CoreEnvironment.provider = newValue
                model.replaceClient(CoreEnvironment.rebuildClient())
                Task { await model.load() }
            }

            Picker("Login device id", selection: $loginDeviceMode) {
                Text("Generate new").tag("generate")
                Text("Copy from server").tag("copy")
            }
            .onChange(of: loginDeviceMode) { _, _ in
                // The binding records an id whose meaning depends on the mode:
                // in generate mode it is *this* install, in copy mode it is the
                // registered one. Carried across a switch it can never match
                // again, and the card would stay blocked for good.
                model.client.clearDeviceBinding()
                model.replaceClient(CoreEnvironment.rebuildClient())
                Task { await model.load(forceRefresh: true) }
            }

            Button {
                showCardSetup = true
            } label: {
                Label("Run card setup again", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(.orange)

            // The avatar controls were their own section, which read as
            // a feature rather than as the developer tools they are:
            // setting a face locally is not something the app offers a
            // member, and nothing here reaches the server.
            PhotosPicker(selection: $developerAvatarItem, matching: .images) {
                Label("Set avatar manually", systemImage: "person.crop.circle.badge.plus")
            }
            .onChange(of: developerAvatarItem) { _, item in
                Task { await setAvatar(from: item) }
            }

            if AvatarStore.load(for: model.client.providerId, account: model.accountId) != nil {
                Button("Clear stored avatar", role: .destructive) {
                    AvatarStore.delete(for: model.client.providerId)
                    WatchAvatar.Cache.delete(for: model.client.providerId)
                    avatarRevision += 1
                    pushToWatch()
                }
            }

            Button("Hide developer settings") { developerMode = false }
        } header: {
            Text("Developer")
        }
        .id(avatarRevision)

        demoBackendSection
    }

    /// Plays the server, so every state the real one can put the app in is
    /// reachable without touching a real account: card on another device, card
    /// on none, photo in review, photo turned down.
    @ViewBuilder
    private var demoBackendSection: some View {
        if provider == .demo {
            Section {
                LabeledContent("Card") {
                    Text(DemoBackend.shared.describe(localInstallationId: CoreEnvironment.deviceId))
                }
                LabeledContent("Photo") { Text(demoPhotoLabel) }

                Button {
                    runDemo { DemoBackend.shared.moveCardToAnotherDevice() }
                } label: {
                    Label("Register card on another device", systemImage: "iphone.badge.exclamationmark")
                }

                Button {
                    runDemo { DemoBackend.shared.clearVirtualAccess() }
                } label: {
                    Label("Remove card from all devices", systemImage: "creditcard.trianglebadge.exclamationmark")
                }

                Button {
                    runDemo { DemoBackend.shared.approvePhoto() }
                } label: {
                    Label("Approve photo", systemImage: "checkmark.seal")
                }

                Button {
                    runDemo { DemoBackend.shared.holdPhotoForReview() }
                } label: {
                    Label("Put photo back in review", systemImage: "clock.badge.questionmark")
                }

                Button {
                    runDemo { DemoBackend.shared.rejectPhoto() }
                } label: {
                    Label("Reject photo", systemImage: "xmark.seal")
                }

                Button {
                    runDemo { DemoBackend.shared.refusePhotoChange = !DemoBackend.shared.refusePhotoChange }
                } label: {
                    Label(
                        DemoBackend.shared.refusePhotoChange
                            ? "Accept photo changes again"
                            : "Refuse the next photo change",
                        systemImage: "nosign"
                    )
                }

                Button(role: .destructive) {
                    runDemo { DemoBackend.shared.reset() }
                } label: {
                    Label("Reset demo account", systemImage: "arrow.counterclockwise")
                }
            } header: {
                Text("Demo backend")
            } footer: {
                Text("Drives the fake account the Demo backend serves, so the card and photo states can be checked without a real one. Card setup here takes any phone number and the code \(DemoBackend.shared.SMS_CODE).")
            }
            .id(demoRevision)
        }
    }

    /// Every demo control does the same two things: change the fake server,
    /// then make the app notice. The binding is re-read on the way through, so
    /// a card that moved retires the watch as it would in earnest.
    private func runDemo(_ change: @escaping () -> Void) {
        change()
        demoRevision += 1
        Task { await model.load(forceRefresh: true) }
    }

    private var demoPhotoLabel: String {
        switch DemoBackend.shared.photoStatus {
        case .verified: return "Approved"
        case .unverified: return "In review"
        case .rejected: return "Rejected"
        case .reverification: return "Re-verification"
        default: return "Unknown"
        }
    }

    private func countDeveloperTap() {
        guard !developerMode else { return }
        developerTaps += 1
        if developerTaps >= 10 {
            developerTaps = 0
            developerMode = true
        }
    }

    /// Stores the picked image locally and pushes it to the watch. Deliberately
    /// nothing to do with the server-side photo change, which burns a quota.
    private func setAvatar(from item: PhotosPickerItem?) async {
        guard let item,
              let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        AvatarStore.save(image, for: model.client.providerId, account: model.accountId)
        WatchAvatar.Cache.delete(for: model.client.providerId)
        avatarRevision += 1
        pushToWatch()
    }

    private func pushToWatch() {
        guard let snapshot = model.snapshot else { return }
        connectivity.reconcile(snapshot)
    }

    /// Why the transfer button is unavailable, or nil when it is fine.
    private var transferBlockedReason: String? {
        if !connectivity.isWatchAppInstalled {
            return "Install the watch app first: open the Watch app on this iPhone and turn on OpenMultisport."
        }
        // Deliberately no reachability requirement. The hand-off is queued and
        // guaranteed, and custody only moves when the watch confirms - so
        // starting it with the watch asleep is safe, and the progress sheet is
        // where the "open the app on your watch" prompt lives. Only the two
        // genuinely impossible cases stay disabled.
        if model.snapshot == nil {
            return "No card loaded yet. Pull to refresh on the Check in tab."
        }
        if model.needsCardSetup {
            return model.isRegisteredElsewhere
                ? "The card is registered to another device, so there is no code to put on the watch. Set it up on this iPhone first."
                : "The card is not set up on this iPhone yet, so there is no code to transfer."
        }
        return nil
    }

    private func performTransfer() {
        guard let snapshot = model.snapshot, !model.needsCardSetup else { return }
        // Pins the card to this watch. Null when it has not checked in yet;
        // the first check-in after the transfer fills it in.
        // Custody is not flipped here. `PhoneConnectivity` moves it only when
        // the watch confirms delivery - until then the card stays usable on
        // this phone, so a hand-off that never lands cannot strand it.
        let creds = model.client.storedCredentialsJson() ?? ""
        connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
    }

    /// Signing out has to take the card off the watch too: the watch holds
    /// credentials of its own, and leaving a usable card on a wrist after the
    /// account has been signed out on the phone is the one thing the custody
    /// rules exist to prevent.
    private func signOut() async {
        // Write the revoke before sending it: the payload is stamped from the
        // stored custody time, so sending first would ship the previous
        // change's stamp and the watch would discard it as stale.
        model.revokeFromWatch()
        connectivity.sendRevoke()
        // Local custody then resets, so signing in again starts clean. Nothing
        // is sent for this - the watch has already been told to revoke.
        model.reclaimToPhone()
        await model.signOut()
    }

    private func performRevoke() {
        model.revokeFromWatch()
        connectivity.sendRevoke()
    }

    private func performReclaim() {
        // Local custody flips at once - the phone is the authority, and making
        // it wait on a watch that might be in a drawer is how someone ends up
        // with a card they cannot use anywhere. The sheet then waits for the
        // watch to confirm it has let go, which is the part worth watching.
        model.reclaimToPhone()
        connectivity.sendReclaim()
    }

    private func loadConsents() async {
        guard !consentsLoaded else { return }
        guard let result = try? await model.client.loadNotificationConsents(),
              let consents = result.successOrNull as? NotificationConsents else { return }
        marketingConsent = consents.marketing
        systemConsent = consents.system
        consentsLoaded = true
    }

    private func saveConsents() {
        guard consentsLoaded else { return }
        Task {
            _ = try? await model.client.setNotificationConsents(
                marketing: marketingConsent,
                system: systemConsent
            )
        }
    }

    /// Which install the card is registered to, as far as this device knows
    /// without asking anyone: the id inside the card it last loaded, or failing
    /// that the binding it recorded. Both survive a restart, neither needs a
    /// network - and in generate mode this is the id to compare against
    /// `CoreEnvironment.deviceId`, not the same thing as it.
    private var registeredInstallationId: String? {
        if let snapshot = model.snapshot,
           let fromCard = model.client.credentialDeviceId(credential: snapshot.credential) {
            return fromCard
        }
        return model.client.readDeviceBinding().installationId
    }

    private func loadDeviceInfo() async {
        guard model.isSignedIn else {
            deviceMatching = "Sign in required"
            smsViaEmail = "Sign in required"
            return
        }

        if let result = try? await model.client.checkMatchingDevice(),
           let info = result.successOrNull as? DeviceRegistrationInfo {
            let active = info.hasActiveRegistrations
            let matching = info.isMatching
            deviceMatching = matching ? "Matching" : (active ? "Active, not matching" : "No registrations")
        } else {
            deviceMatching = unreachableLabel
        }

        if let result = try? await model.client.isSmsViaEmailAllowed(),
           let allowed = result.successOrNull {
            smsViaEmail = allowed.boolValue ? "Allowed" : "Not allowed"
        } else {
            smsViaEmail = unreachableLabel
        }
    }

    /// Says why a value is missing rather than just that it is.
    private var unreachableLabel: String {
        if case .offline = model.status { return "Offline" }
        return "Needs connection"
    }
}
