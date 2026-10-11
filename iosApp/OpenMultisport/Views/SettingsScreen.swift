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
    @State private var consentError: String?
    @State private var showPhotoChange = false
    @State private var showRevokeConfirm = false
    @State private var showForceRemoveConfirm = false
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
    @AppStorage("languageRevision") private var languageRevision = 0
    /// Full brightness while the code is on screen. On by default - a dim
    /// screen is the most common reason a reader will not scan.
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    @State private var developerTaps = 0
    @State private var developerAvatarItem: PhotosPickerItem?
    @State private var copyModeAvatarItem: PhotosPickerItem?
    @State private var showFactoryResetConfirm = false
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

                    Picker("Language", selection: languageChoice) {
                        Text("Phone language").tag("")
                        ForEach(AppLanguage.all) { language in
                            Text(language.endonym).tag(language.code)
                        }
                    }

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
                            .onChange(of: marketingConsent) { old, _ in saveConsents(revertingTo: old, .marketing) }
                        Toggle("System", isOn: $systemConsent)
                            .onChange(of: systemConsent) { old, _ in saveConsents(revertingTo: old, .system) }
                    } header: {
                        Text("Notifications")
                    } footer: {
                        if let consentError {
                            Text(consentError).foregroundStyle(.red)
                        } else {
                            Text("Controls which push notifications the backend sends.")
                        }
                    }

                    // No card on this device, no face to change - the call
                    // carries the installation id, and there isn't one. The
                    // developer tools below need no card, so the section still
                    // appears for them.
                    if !model.needsCardSetup || developerMode {
                        Section {
                            if !model.needsCardSetup {
                                if CoreEnvironment.loginDeviceMode == "copy" {
                                    // Copy mode impersonates the registered
                                    // device without disturbing it, and the
                                    // wizard's SubmitPhotoChange is a
                                    // disturbance - it spends the photo quota
                                    // and puts the card in review. Here the
                                    // photo changes locally and nothing is
                                    // sent, which is the mode's whole point.
                                    PhotosPicker(selection: $copyModeAvatarItem, matching: .images) {
                                        Label("Change photo", systemImage: "person.crop.circle.badge.plus")
                                    }
                                    .onChange(of: copyModeAvatarItem) { _, item in
                                        Task {
                                            if await LocalAvatar.apply(item, model: model, connectivity: connectivity) {
                                                avatarRevision += 1
                                            }
                                        }
                                    }
                                } else {
                                    Button {
                                        showPhotoChange = true
                                    } label: {
                                        Label("Change photo", systemImage: "person.crop.circle.badge.plus")
                                    }
                                }
                            }

                            // Beside the real thing rather than in a section of
                            // their own: setting a face locally is the same
                            // subject as changing the card's photo, and the one
                            // difference that matters - that nothing here
                            // reaches the server - is what the badge says.
                            if developerMode {
                                PhotosPicker(selection: $developerAvatarItem, matching: .images) {
                                    HStack {
                                        Label("Set avatar manually", systemImage: "person.crop.square")
                                        Spacer()
                                        DeveloperBadge()
                                    }
                                }
                                .onChange(of: developerAvatarItem) { _, item in
                                    Task { await setAvatar(from: item) }
                                }

                                if AvatarStore.load(for: model.client.providerId, account: model.accountId) != nil {
                                    Button(role: .destructive) {
                                        AvatarStore.delete(for: model.client.providerId)
                                        WatchAvatar.Cache.delete(for: model.client.providerId)
                                        avatarRevision += 1
                                        pushToWatch()
                                    } label: {
                                        HStack {
                                            Text("Clear stored avatar")
                                            Spacer()
                                            DeveloperBadge()
                                        }
                                    }
                                }
                            }
                        } header: {
                            Text("Photo")
                        } footer: {
                            if !model.needsCardSetup, CoreEnvironment.loginDeviceMode == "copy" {
                                Text("Copy mode: the photo changes only in this app. Nothing is sent to MultiSport, so the server's registration stays untouched.")
                            }
                        }
                        .id(avatarRevision)
                    }

                    watchSection
                }

                registrationSection

                if developerMode {
                    developerSection
                }

                aboutSection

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
                CustodyProgressSheet(handoff: .toPhone, onConfirm: performReclaim, onCancelReturn: cancelReclaim, onForceRemove: forceRemoveDuringReturn, onRestoreFromServer: restoreDuringReturn)
            }
            .sheet(isPresented: $showTransferProgress) {
                CustodyProgressSheet(
                    handoff: .toWatch,
                    blocked: transferBlock,
                    onConfirm: {},
                    onTransfer: performTransfer
                )
            }
            .task { await loadConsents() }
            .task { await loadDeviceInfo() }
            .alert("Revoke card from Apple Watch", isPresented: $showRevokeConfirm) {
                Button("Revoke from Watch", role: .destructive) { performRevoke() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The watch has been disconnected for over 48 hours. Revoking will block the QR code on the watch the next time it connects, and return the card to your phone.\n\nThis prevents duplicate cards on multiple devices.")
            }
            .alert("Force remove the card from the watch?", isPresented: $showForceRemoveConfirm) {
                Button("Force remove", role: .destructive) { performForceRemove() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The watch can't be reached, so the card's registration can't come back from it. The card is cleared here now and blocked on the watch when it next connects.\n\nTo use the card on this iPhone again, sign out and sign in again: MultiSport treats this as a new device and asks you to verify your photo again. If you still have the watch, bring it near and use Return card to phone instead.")
            }
        }
    }

    // MARK: - Apple Watch

    /// Observed here so the section re-reads the choice as it changes.
    @AppStorage(WatchChoice.key) private var watchChoiceRaw = ""

    /// The watch this section is about: the one holding the card, else the
    /// one the member last handed it to or chose. Not a setting - what was
    /// selected at the transfer is what shows here.
    private var sectionKind: WatchChoice? {
        if model.cardLocation == .watch, let holder = model.client.holderWatchKind {
            return holder == .garmin ? .garmin : .apple
        }
        return WatchChoice.current
    }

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
            Text(sectionKind?.title ?? L("Watch"))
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
                title: L("The card has moved to another device"),
                explanation: L("Your watch is still showing a code that no longer works. Setting the card up on this iPhone brings it back, and the other device stops working.")
            )
        }

        if connectivity.isTransferPending || garmin.isTransferPending {
            return WatchStatus(
                symbol: .transferToWatch,
                tint: .accentColor,
                title: garmin.isTransferPending ? L("Handing the card to your Garmin") : L("Handing the card to your Apple Watch"),
                caption: L("Open the app on your watch to finish"),
                captionSymbol: "applewatch.radiowaves.left.and.right",
                busy: true,
                explanation: L("The card stays on this iPhone until the watch confirms it has taken it, so nothing is lost if the watch is asleep.")
            )
        }

        if connectivity.isReclaimPending || connectivity.isReturnPending || garmin.isReclaimPending {
            // Custody is home; the id is still on its way. One state for both
            // halves of the wait, since the member cannot act on the difference.
            return WatchStatus(
                symbol: .system("iphone"),
                tint: .accentColor,
                title: L("Returning the card to this iPhone"),
                busy: true,
                explanation: L("Your watch hands the card's device id back when it next wakes, and the code appears here once it has. If the watch is gone for good, revoking it lets you set the card up here again with a new id.")
            )
        }

        switch model.cardLocation {
        case .phone:
            if let block = watchBlock {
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
                title: L("Card is on this iPhone"),
                explanation: L("Transfer it and your watch checks you in on its own — the code leaves this iPhone until you bring it back.")
            )

        case .watch:
            if model.client.holderWatchKind == .garmin {
                return WatchStatus(
                    symbol: .system("applewatch"),
                    tint: .accentColor,
                    title: L("Card is on your Garmin"),
                    caption: watchContactCaption,
                    captionSymbol: "applewatch.radiowaves.left.and.right",
                    explanation: L("Your Garmin holds the card and its device id, and checks you in on its own. It has no internet, so this iPhone confirms the card to it whenever they meet; after 48 hours without that the watch asks for it. This iPhone keeps only a fingerprint of the id.")
                )
            }
            // Guarded on `hasActivatedSession` as well: every flag starts false,
            // so the bare check flashed an orange warning for the first moments
            // after every launch.
            if connectivity.hasActivatedSession,
               connectivity.isWatchPaired,
               !connectivity.isWatchAppInstalled {
                return WatchStatus(
                    symbol: .system("applewatch.slash"),
                    tint: .orange,
                    title: L("Card is on your Apple Watch"),
                    caption: watchContactCaption,
                    captionSymbol: "applewatch.radiowaves.left.and.right",
                    explanation: L("The watch app is no longer installed, so the card cannot be reached there. Return it to this iPhone to use it again.")
                )
            }
            return WatchStatus(
                symbol: .system("applewatch"),
                tint: .accentColor,
                title: L("Card is on your Apple Watch"),
                caption: watchContactCaption,
                captionSymbol: "applewatch.radiowaves.left.and.right",
                explanation: L("Your watch holds the card and its device id, and checks you in on its own. This iPhone keeps only a fingerprint of the id, so it cannot show a code until the card comes back. If the watch stays disconnected for over 48 hours you can revoke the card from here.")
            )

        case .revoked:
            return WatchStatus(
                symbol: .system("xmark.circle.fill"),
                tint: .red,
                title: L("Card was revoked from your Apple Watch"),
                explanation: L("Your watch stops showing the code the next time it connects. Bring the card back to this iPhone to use it here.")
            )

        default:
            // `CardLocation` bridges from Kotlin as a non-frozen enum, so this
            // arm has to exist even though only the three above occur.
            return WatchStatus(
                symbol: .system("questionmark.circle"),
                tint: .secondary,
                title: L("The card's location is unclear"),
                explanation: L("This iPhone cannot tell where the card ended up. Bringing it back here is safe — it only changes what this iPhone believes, and sends nothing to the watch.")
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
        let garminHolds = sectionKind == .garmin
        guard let seen = garminHolds ? garmin.lastContactAt : connectivity.lastWatchContactAt else { return nil }
        return L("Checked in \(seen.formatted(.relative(presentation: .named).locale(Localization.locale)))")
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
            // Live even when blocked: the sheet says why. Only a hand-off
            // already in flight disables it, because that is a thing in
            // progress rather than a thing to explain.
            .disabled(connectivity.isTransferPending || connectivity.isReclaimPending
                      || garmin.isTransferPending || garmin.isReclaimPending
                      || model.isAwaitingInstallationReturn)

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
            } else if !isHolderReachable {
                // The watch is not here to answer, so the id cannot come
                // back through it: the way out is by force, and the alert
                // says what that costs.
                Button(role: .destructive) {
                    showForceRemoveConfirm = true
                } label: {
                    Label("Force remove from watch", systemImage: "xmark.circle")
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
    /// The chosen kind's details; the other kind's are not this section's.
    @ViewBuilder
    private var watchDetails: some View {
        if sectionKind == .garmin {
            garminDetails
        } else {
            appleDetails
        }
    }

    @ViewBuilder
    private var appleDetails: some View {
        LabeledContent("Watch app") {
            if !connectivity.hasActivatedSession {
                StatusPill(text: L("Checking"), color: .secondary)
            } else if !connectivity.isWatchPaired {
                StatusPill(text: L("No watch paired"), systemImage: "applewatch.slash", color: .secondary)
            } else if connectivity.isWatchAppInstalled {
                StatusPill(text: L("Installed"), systemImage: "applewatch", color: .green)
            } else {
                StatusPill(text: L("Not installed"), systemImage: "applewatch.slash", color: .orange)
            }
        }

        LabeledContent("Watch app open now") {
            // No colour. "No" is the normal, healthy reading for a watch on a
            // wrist - reachability is only true while the watch app is
            // frontmost - and the old green/grey pair dressed the ordinary case
            // up as a fault.
            connectivity.isWatchReachable ? Text("Yes") : Text("No")
                .foregroundStyle(.secondary)
        }

        LabeledContent("Last watch contact") {
            if let seen = connectivity.lastWatchContactAt {
                Text(seen, format: .relative(presentation: .named))
            } else {
                Text("Not yet").foregroundStyle(.secondary)
            }
        }

        LabeledContent("Card sent to watch") {
            // Both facts survive a relaunch now - the contact stamp in the
            // transfer state, the send time in UserDefaults - and both are
            // forgotten on sign-out, because they describe an account's watch
            // and not this phone's.
            if let synced = connectivity.lastSyncedAt {
                Text(synced, format: .dateTime.day().month().hour().minute())
            } else {
                Text("Not yet").foregroundStyle(.secondary)
            }
        }

        Text("\"Watch app open now\" is only yes while OpenMultisport is on screen on the watch. Checking in from your wrist does not need it.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    @ObservedObject private var garmin = GarminConnectivity.shared

    /// The Garmin half of the connection details. iOS has no device list:
    /// Garmin Connect Mobile is asked to show its picker and calls back with
    /// the watches chosen, which are remembered from then on.
    @ViewBuilder
    private var garminDetails: some View {
        LabeledContent("Garmin") {
            if !garmin.isReady {
                StatusPill(text: L("Checking"), color: .secondary)
            } else if !garmin.isConnectMobileInstalled {
                StatusPill(text: L("Garmin Connect not installed"), systemImage: "applewatch.slash", color: .secondary)
            } else if garmin.devices.isEmpty {
                StatusPill(text: L("No Garmin chosen yet"), systemImage: "applewatch.slash", color: .secondary)
            } else {
                StatusPill(text: "\(garmin.devices.count)", systemImage: "applewatch", color: .green)
            }
        }
        ForEach(garmin.devices) { device in
            LabeledContent(device.name) {
                if device.appInstalled {
                    StatusPill(text: L("Open Multisport installed"), systemImage: "checkmark.circle.fill", color: .green)
                } else {
                    StatusPill(text: L("Watch app not installed"), systemImage: "applewatch.slash", color: .orange)
                }
            }
        }
        LabeledContent("Last watch contact") {
            if let seen = garmin.lastContactAt {
                Text(seen, format: .relative(presentation: .named))
            } else {
                Text("Not yet").foregroundStyle(.secondary)
            }
        }
        if garmin.isConnectMobileInstalled {
            Button {
                garmin.chooseDevices()
            } label: {
                Label("Choose Garmin watches in Garmin Connect", systemImage: "applewatch.radiowaves.left.and.right")
            }
        }
        Text("A Garmin reaches this iPhone through Garmin Connect, over Bluetooth. Pick the watch there once; it is remembered.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    /// Applies the language before the tree is rebuilt.
    ///
    /// The order matters and is why this is not a plain `@AppStorage` binding:
    /// the strings bundle has to be swapped first, or the rebuilt views resolve
    /// their text against the language that was just replaced.
    private var languageChoice: Binding<String> {
        Binding(
            get: { Localization.preference ?? "" },
            set: { picked in
                Localization.preference = picked.isEmpty ? nil : picked
                Localization.apply()
                languageRevision += 1
            }
        )
    }

    /// Why the transfer is unavailable, or nil when it is fine. See
    /// `TransferBlock`, which the Card screen and the progress sheet share.
    private var transferBlock: TransferBlock? {
        TransferBlock.current(model: model, connectivity: connectivity)
    }

    /// For the status line: the card's own block, else the chosen kind's.
    private var watchBlock: TransferBlock? {
        transferBlock ?? TransferBlock.forKind(sectionKind, connectivity: connectivity, garmin: garmin)
    }

    // MARK: - Device registration

    @ViewBuilder
    /// The region's own public pages, the way the official app links them:
    /// about, FAQ, terms and privacy, each on the national site the account
    /// belongs to. Rows exist only where the address has been verified.
    private var aboutSection: some View {
        Section("About MultiSport") {
            if let region = CoreEnvironment.regions.first(where: { $0.code == CoreEnvironment.region }) {
                if let url = URL(string: region.aboutUrl), !region.aboutUrl.isEmpty {
                    Link(destination: url) { Label("About MultiSport", systemImage: "info.circle") }
                }
                if let url = URL(string: region.faqUrl), !region.faqUrl.isEmpty {
                    Link(destination: url) { Label("Frequently asked questions", systemImage: "questionmark.circle") }
                }
                if let url = URL(string: region.termsUrl), !region.termsUrl.isEmpty {
                    Link(destination: url) { Label("Terms of use", systemImage: "doc.text") }
                }
                if let url = URL(string: region.privacyUrl), !region.privacyUrl.isEmpty {
                    Link(destination: url) { Label("Privacy policy", systemImage: "hand.raised") }
                }
            }
        }
    }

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
                if registeredInstallationId != nil {
                    // By fingerprint: the comparison has to work with the id
                    // on the watch, when neither side of it is in clear here.
                    if isRegisteredToThisInstall, model.isInstallationOnWatch {
                        StatusPill(text: L("This install, on the watch"), systemImage: "applewatch", color: .green)
                    } else if isRegisteredToThisInstall {
                        StatusPill(text: L("This install"), systemImage: "checkmark.circle.fill", color: .green)
                    } else {
                        StatusPill(text: L("Another install"), systemImage: "iphone.badge.exclamationmark", color: .red)
                    }
                } else {
                    StatusPill(text: L("Nowhere"), systemImage: "circle.dashed", color: .secondary)
                }
            }
            // Ten taps on the verdict is the only way into the developer
            // section, and `contentShape` is what makes the whole row a target
            // rather than the glyphs of the pill.
            .contentShape(Rectangle())
            .onTapGesture(perform: countDeveloperTap)

            // The one part of the registration a member can check against
            // their own knowledge. A device id proves nothing to anybody; a
            // card set up with the wrong number is a plausible mistake that is
            // otherwise invisible until a code is refused.
            if let phone = model.client.setupPhoneNumber, !phone.isEmpty {
                LabeledContent("Set up with") {
                    Text(phone).foregroundStyle(.secondary)
                }
            }

            // The GUIDs themselves are developer material. The row above is
            // the answer anyone else needs - whether the card is registered
            // here - and two middle-truncated hex strings under it only invited
            // the comparison the app has already done.
            if developerMode {
                // The id while the phone holds it; the fingerprint - all the
                // phone keeps - while the watch does.
                IdentityRow(
                    label: model.isInstallationOnWatch ? L("This install (fingerprint)") : L("This install"),
                    value: .id(model.client.installationId ?? model.client.installationFingerprint ?? ""),
                    developerOnly: true
                )

                IdentityRow(
                    label: L("Card registered to"),
                    value: registeredInstallationId.map { IdentityRow.Value.id($0) }
                        ?? .prose(L("Not registered on any device")),
                    developerOnly: true
                )
            }

            // The two server-side answers, behind a disclosure: they are the
            // jargon in this section, and the row above already gives the
            // verdict they are evidence for.
            DisclosureGroup("Diagnostics", isExpanded: $showRegistrationDetails) {
                LabeledContent("Device matching") {
                    if let matching = deviceMatching {
                        // "Active, not matching" used to be set exactly like
                        // "Matching" - same weight, same colour, opposite
                        // meaning.
                        // Stored raw and localized here, so the green test
                        // compares English against English in every language.
                        Text(L(String.LocalizationValue(matching)))
                            .foregroundStyle(matching == "Matching" ? Color.green : .secondary)
                    } else {
                        Text("…").foregroundStyle(.secondary)
                    }
                }

                LabeledContent("SMS via email") {
                    if let allowed = smsViaEmail {
                        Text(L(String.LocalizationValue(allowed))).foregroundStyle(.secondary)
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
                title: L("Sign in to see where the card is registered")
            )
        }
        if model.isRegisteredElsewhere {
            return RegistrationStatus(
                symbol: "iphone.badge.exclamationmark",
                tint: .red,
                title: L("The card is registered to another device"),
                explanation: L("This iPhone and its Apple Watch both stay dark while it is. Setting it up here moves it, and the other device stops working.")
            )
        }
        if model.needsCardSetup {
            return RegistrationStatus(
                symbol: "creditcard.trianglebadge.exclamationmark",
                tint: .orange,
                title: L("The card is not set up on any device"),
                explanation: L("This card has no virtual access anywhere yet. Set it up here to get a code.")
            )
        }
        if model.isInstallationOnWatch {
            return RegistrationStatus(
                symbol: "applewatch",
                tint: .green,
                title: L("Your watch holds the card"),
                explanation: L("The card's device id is on the watch. This iPhone keeps only a fingerprint of it, and gets the id back when the card returns.")
            )
        }
        if model.client.readDeviceBinding().effectiveFingerprint != nil {
            return RegistrationStatus(
                symbol: "checkmark.circle.fill",
                tint: .green,
                title: L("This iPhone holds the card")
            )
        }
        return RegistrationStatus(
            symbol: "iphone",
            tint: .secondary,
            title: L("This iPhone has not claimed the card yet")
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

            Picker("Photo status override", selection: photoStatusOverrideSelection) {
                Text("Server's answer").tag("")
                Text("Approved").tag("VERIFIED")
                Text("In review").tag("UNVERIFIED")
                Text("Re-verification").tag("REVERIFICATION")
                Text("Rejected").tag("REJECTED")
            }

            Button {
                showCardSetup = true
            } label: {
                Label("Run card setup again", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(.orange)

            // As a fresh install would have it: no Garmin remembered, no flag
            // about one, no watch chosen. The watch itself is not told.
            Button {
                GarminConnectivity.shared.resetConnection()
                UserDefaults.standard.removeObject(forKey: WatchChoice.key)
            } label: {
                Label("Reset Garmin connection", systemImage: "applewatch.slash")
            }
            .tint(.orange)

            Button("Hide developer settings") { developerMode = false }

            Button("Reset app to first install", role: .destructive) {
                showFactoryResetConfirm = true
            }
        } header: {
            Text("Developer")
        } footer: {
            Text("The photo status override applies to every screen and the watch until it is set back to the server's answer.")
        }
        .confirmationDialog(
            "Reset app to first install",
            isPresented: $showFactoryResetConfirm,
            titleVisibility: .visible
        ) {
            Button("Erase everything and quit", role: .destructive) {
                // The watch first, while there is still a session to say it
                // over: the sign-out instruction is queued by the system, so it
                // survives the exit below and lands when the watch next wakes.
                connectivity.sendSignOut()
                // The wipe waits with the exit, not before it. The grace period
                // exists only so the sign-out finishes crossing into the
                // system's hands - and a beat of runtime on a half-wiped app
                // was a beat in which anything touching `deviceId` minted a new
                // one straight back into the defaults just erased. Wipe and
                // exit run back to back on the main queue instead, with nothing
                // able to run between them.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    FreshInstall.resetToFactory()
                    exit(0)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Erases the account, card, caches and every setting on this iPhone, tells the watch to clear itself, and closes the app. The next launch behaves like a fresh install. The server is not touched.")
        }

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
                    Text(DemoBackend.shared.describe(localInstallationId: model.client.installationId ?? ""))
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
                            ? L("Accept photo changes again")
                            : L("Refuse the next photo change"),
                        systemImage: "nosign"
                    )
                }

                Button {
                    runDemo { DemoBackend.shared.refuseNextVisit() }
                } label: {
                    Label("Refuse the next visit", systemImage: "hand.raised")
                }

                Button(role: .destructive) {
                    runDemo { DemoBackend.shared.reset() }
                } label: {
                    Label("Reset demo account", systemImage: "arrow.counterclockwise")
                }
            } header: {
                Text("Demo backend")
            } footer: {
                Text("Drives the fake account the Demo backend serves, so the card and photo states can be checked without a real one. Card setup here takes any phone number and the code \(String(DemoBackend.shared.SMS_CODE)).")
            }
            .id(demoRevision)
        }
    }

    /// Forces the photo status through the core, so every reader of the
    /// snapshot - the card's notice, the hand-off gate, the watch - sees the
    /// same thing. Empty means the server's answer stands.
    private var photoStatusOverrideSelection: Binding<String> {
        Binding(
            get: { model.photoStatusOverrideName ?? "" },
            set: { name in model.setPhotoStatusOverride(name: name.isEmpty ? nil : name) }
        )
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
        case .verified: return L("Approved")
        case .unverified: return L("In review")
        case .rejected: return L("Rejected")
        case .reverification: return L("Re-verification")
        default: return L("Unknown")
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

    private func performTransfer(to target: TransferTarget) {
        guard let snapshot = model.snapshot, !model.needsCardSetup else { return }
        // Custody is not flipped here. The link moves it only when the watch
        // confirms delivery - until then the card stays usable on this phone,
        // so a hand-off that never lands cannot strand it.
        switch target {
        case .apple:
            let creds = model.client.storedCredentialsJson() ?? ""
            connectivity.sendTransfer(snapshot: snapshot, credentialsJson: creds)
        case .garmin(let device):
            GarminConnectivity.shared.sendTransfer(snapshot: snapshot, to: device)
        }
        WatchChoice.current = target.kind
    }

    /// Signing out has to take the card off the watch too: the watch holds
    /// credentials of its own, and leaving a usable card on a wrist after the
    /// account has been signed out on the phone is the one thing the custody
    /// rules exist to prevent.
    private func signOut() async {
        // The watch is told by `model.willSignOut`, which every sign-out path
        // goes through - and it is told the account is gone rather than that
        // the card was revoked, so it clears itself instead of sitting there
        // explaining a card that no longer has an owner. `client.signOut()`
        // resets local custody, so signing in again starts clean.
        await model.signOut()
    }

    /// Whether the watch holding the card can be reached right now.
    private var isHolderReachable: Bool {
        model.client.holderWatchKind == .garmin ? garmin.isHolderReachable : connectivity.isWatchReachable
    }

    /// The revoke, for a watch that is not here to answer, and the Garmin
    /// forgotten as the watch along with it.
    private func performForceRemove() {
        let fromGarmin = model.client.holderWatchKind == .garmin
        performRevoke()
        if fromGarmin { GarminConnectivity.shared.forgetHolder() }
    }

    private func performRevoke() {
        let fromGarmin = model.client.holderWatchKind == .garmin
        model.revokeFromWatch()
        if fromGarmin {
            GarminConnectivity.shared.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
        } else {
            connectivity.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
        }
    }

    /// A return the watch is not answering, ended by force: the revoke, and
    /// the Garmin forgotten along with it. The holder's kind is read from
    /// the links, since custody has already flipped here.
    private func forceRemoveDuringReturn() {
        let fromGarmin = GarminConnectivity.shared.isReclaimPending
        model.revokeFromWatch()
        if fromGarmin {
            GarminConnectivity.shared.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
            GarminConnectivity.shared.forgetHolder()
        } else {
            connectivity.cancelReclaim()
            connectivity.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
        }
    }

    /// The id taken back from the server for a watch the app is gone from:
    /// the client's call decides, and on success the link that was waiting
    /// is let go and the watch told, in case the app ever comes back there.
    private func restoreDuringReturn() async -> Bool {
        let fromGarmin = GarminConnectivity.shared.isReclaimPending
        guard await model.restoreFromServer() else { return false }
        if fromGarmin {
            GarminConnectivity.shared.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
            GarminConnectivity.shared.forgetHolder()
        } else {
            connectivity.cancelReclaim()
            connectivity.sendRevoke(reason: WatchSync.shared.REASON_WITHDRAWN)
        }
        return true
    }

    /// The return called off: whichever link was waiting stops, and custody
    /// goes back to the watch that still holds the id.
    private func cancelReclaim() {
        if GarminConnectivity.shared.isReclaimPending {
            let id = GarminConnectivity.shared.holderDeviceId
            GarminConnectivity.shared.cancelReclaim()
            model.cancelReclaim(watchDeviceId: id, kind: .garmin)
        } else {
            let id = connectivity.lastWatchDeviceId
            connectivity.cancelReclaim()
            model.cancelReclaim(watchDeviceId: id, kind: nil)
        }
    }

    private func performReclaim() {
        // Local custody flips at once - the phone is the authority over
        // custody. The id is another matter: it comes back only in the
        // watch's answer, and the sheet waits for that, which is the part
        // worth watching.
        let fromGarmin = model.client.holderWatchKind == .garmin
        model.reclaimToPhone()
        if fromGarmin {
            GarminConnectivity.shared.sendReclaim(stamp: model.client.custodyChangedAtMillis)
        } else {
            connectivity.sendReclaim()
        }
    }

    private func loadConsents() async {
        guard !consentsLoaded else { return }
        guard let result = try? await model.client.loadNotificationConsents(),
              let consents = result.successOrNull as? NotificationConsents else { return }
        marketingConsent = consents.marketing
        systemConsent = consents.system
        consentsLoaded = true
    }

    private enum Consent { case marketing, system }

    /// Writes the consents, and puts the switch back if the server refused.
    ///
    /// It used to be `_ = try? await ...`, which discarded the result twice
    /// over: the client turns a failure into an `Outcome` rather than a throw,
    /// so `try?` catches nothing and `_ =` drops the value. A 500 left the
    /// switch showing a decision the account never took - which is worse than
    /// no switch, because it reads as saved.
    private func saveConsents(revertingTo previous: Bool, _ which: Consent) {
        guard consentsLoaded else { return }
        Task {
            consentError = nil
            // Boxed: the parameters are Kotlin `Boolean?`, so a caller that is
            // not recording a decision can pass nil and leave the stored
            // consent alone. This screen is recording one, so it sends both.
            // Both, always: this screen is recording a decision, and a decision
            // is both switches. The client no longer takes a half-set pair.
            let result = try? await model.client.setNotificationConsents(
                marketing: marketingConsent,
                system: systemConsent
            )
            guard let result, result.isSuccess else {
                consentsLoaded = false
                switch which {
                case .marketing: marketingConsent = previous
                case .system: systemConsent = previous
                }
                consentsLoaded = true
                // `Outcome` bridges with `isSuccess` but no message accessor;
                // the words live on the Failure case.
                consentError = (result as? OutcomeFailure)?.message
                    ?? L("Could not save that. Check your connection and try again.")
                return
            }
        }
    }

    /// Which install the card is registered to, as far as this device knows
    /// without asking anyone: the id inside the card it last loaded, or failing
    /// that the binding it recorded - or, with the card out on the watch, the
    /// fingerprint of either. Both survive a restart, neither needs a network.
    private var registeredInstallationId: String? {
        if let snapshot = model.snapshot,
           let fromCard = model.client.credentialDeviceId(credential: snapshot.credential)
            ?? model.client.credentialFingerprint(credential: snapshot.credential) {
            return fromCard
        }
        let binding = model.client.readDeviceBinding()
        return binding.installationId ?? binding.effectiveFingerprint
    }

    /// Whether that registration is this install's, held here or on its
    /// watch - decided on fingerprints, which both sides always have.
    private var isRegisteredToThisInstall: Bool {
        let registered: String?
        if let snapshot = model.snapshot {
            registered = model.client.credentialFingerprint(credential: snapshot.credential)
        } else {
            registered = model.client.readDeviceBinding().effectiveFingerprint
        }
        return DeviceFingerprint.shared.equal(a: registered, b: model.client.installationFingerprint)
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
        if case .offline = model.status { return L("Offline") }
        return L("Needs connection")
    }
}
