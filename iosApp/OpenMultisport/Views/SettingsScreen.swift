import PhotosUI
import Shared
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: CardModel
    @EnvironmentObject private var connectivity: PhoneConnectivity
    @ObservedObject private var garmin = GarminConnectivity.shared
    /// Set when shown as a sheet (from the welcome and sign-in screens), where
    /// a Done button is the way out; nil on the tab.
    var onClose: (() -> Void)?
    /// Starts adding a membership card, for the row offered while signed out.
    var onAddMembership: (() -> Void)?
    /// A card whose own page to open straight away: the card screen's
    /// "Card settings" button lands here. A wallet entry id.
    var initialCard: String?
    /// The card pages pushed, by wallet entry id.
    @State private var path: [String] = []
    @State private var editingCard: LocalCard?
    @State private var removingCard: LocalCard?
    @State private var provider = CoreEnvironment.provider
    @State private var region = CoreEnvironment.region ?? "cz"
    @State private var marketingConsent = false
    @State private var systemConsent = false
    @State private var consentsLoaded = false
    @State private var consentError: String?
    @State private var showPhotoChange = false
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
    /// The look. See `Appearance`; the string form is what `@AppStorage` binds to.
    @AppStorage(Appearance.key) private var appTheme = AppTheme.default.rawValue
    /// Which card opens first, in the app and on the watch. See `DefaultCard`.
    @AppStorage(DefaultCard.key) private var defaultCard = ""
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
        NavigationStack(path: $path) {
            Form {
                cardsSection

                Section {
                    Toggle("Full brightness on card screen", isOn: $cardFullBrightness)

                    Picker("Language", selection: languageChoice) {
                        Text("Phone language").tag("")
                        ForEach(AppLanguage.all) { language in
                            Text(language.endonym).tag(language.code)
                        }
                    }
                } header: {
                    Text("General")
                }

                // Without an account there is no card page to hold the
                // registration, but the developer tools still want it.
                if !model.isSignedIn, developerMode {
                    registrationSection
                }

                if developerMode {
                    developerSection
                }

                aboutSection
            }
            .navigationTitle("Settings")
            .navigationDestination(for: String.self) { id in
                cardPage(id)
            }
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose)
                    }
                }
            }
            .sheet(isPresented: $showPhotoChange) { PhotoChangeScreen() }
            .sheet(isPresented: $showCardSetup) { CardSetupScreen() }
            .sheet(item: $editingCard) { card in LocalCardEditor(initial: card) }
            .confirmationDialog(
                "Remove card",
                isPresented: Binding(get: { removingCard != nil }, set: { if !$0 { removingCard = nil } }),
                titleVisibility: .visible,
                presenting: removingCard
            ) { card in
                Button("Remove card", role: .destructive) {
                    path.removeAll { $0 == card.id }
                    model.deleteLocalCard(id: card.id)
                    removingCard = nil
                }
                Button("Cancel", role: .cancel) {}
            } message: { card in
                Text("Remove \(card.name)? The code is stored only on this phone.")
            }
            .task { await loadConsents() }
            .task { await loadDeviceInfo() }
            // A card that goes - signed out, removed - takes its page with it.
            .onChange(of: model.walletEntries.map(\.id)) { _, ids in
                path.removeAll { !ids.contains($0) }
            }
            .onAppear {
                if let initialCard, path.isEmpty, model.walletEntries.contains(where: { $0.id == initialCard }) {
                    path = [initialCard]
                }
            }
        }
    }

    // MARK: - Cards

    /// Every card in the wallet, each a row into its own page, and which one
    /// opens first. Settings that belong to one card live on that card's
    /// page; this page keeps what is the app's.
    @ViewBuilder
    private var cardsSection: some View {
        Section {
            ForEach(model.walletEntries) { entry in
                NavigationLink(value: entry.id) {
                    HStack(spacing: 12) {
                        cardBadge(entry)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: entry.type.isAccount ? entry.type.name : entry.title)
                            let detail = entry.type.isAccount ? entry.title : entry.subtitle
                            if !detail.isEmpty {
                                Text(verbatim: detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }

            // Signed out, the membership slot in the wallet is empty, and
            // this is the second place to fill it from.
            if !model.isSignedIn, let onAddMembership {
                Button(action: onAddMembership) {
                    Label("Add a membership card", systemImage: "person.crop.circle.badge.plus")
                }
            }

            if cardChoices.count > 1 {
                Picker("Default card", selection: defaultCardChoice) {
                    ForEach(cardChoices, id: \.id) { choice in
                        Text(verbatim: choice.name).tag(choice.id)
                    }
                }
            }
        } header: {
            Text("Cards")
        } footer: {
            if cardChoices.count > 1 {
                Text("Opens first in the app and on the watch. The watch lists the other cards behind it.")
            }
        }
    }

    @ViewBuilder
    private func cardBadge(_ entry: WalletEntry) -> some View {
        if let local = entry.local {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(local.tileColour)
                .frame(width: 30, height: 30)
                .overlay(Image(systemName: entry.type.symbol).font(.footnote).foregroundStyle(.white))
        } else {
            entry.type.badge(size: 30)
        }
    }

    /// One card's own page: its account for a provider's card, its code and
    /// its removal for a card of the person's own.
    @ViewBuilder
    private func cardPage(_ id: String) -> some View {
        if let entry = model.walletEntries.first(where: { $0.id == id }) {
            if let card = entry.local {
                localCardPage(card)
            } else {
                membershipPage(entry)
            }
        } else {
            ContentUnavailableView("No such card", systemImage: "creditcard")
        }
    }

    private func localCardPage(_ card: LocalCard) -> some View {
        Form {
            Section {
                LabeledContent("Name", value: card.name)
                LabeledContent("Code") {
                    Text(card.payload)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                LabeledContent("Type", value: symbologyLabel(card.symbology))
                if !card.note.isEmpty {
                    LabeledContent("Note", value: card.note)
                }
            } footer: {
                Text("A fixed code, stored only on this phone and sent to your watch.")
            }

            Section {
                Button {
                    editingCard = card
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    removingCard = card
                } label: {
                    Label("Remove card", systemImage: "trash")
                }
            }
        }
        .navigationTitle(card.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The provider account's page: everything that belongs to the account
    /// and its card - region, notifications, photo, watch, registration,
    /// signing out.
    private func membershipPage(_ entry: WalletEntry) -> some View {
        Form {
            if provider == .multisport {
                Section {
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
                                // that clears it, not model.signOut() alone.
                                await signOut()
                                CoreEnvironment.region = newValue
                                model.replaceClient(CoreEnvironment.rebuildClient())
                            }
                        }
                } header: {
                    Text("Region")
                } footer: {
                    Text("The country your membership account belongs to. Changing it signs you out.")
                }
            }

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
                                Text("Copy mode: the photo changes only in this app. Nothing is sent to the provider, so the server's registration stays untouched.")
                            }
                        }
                        .id(avatarRevision)
                    }

            watchSection
            garminSection
            registrationSection

                    Section {
                        Button("Sign out", role: .destructive) {
                            Task { await signOut() }
                        }
                    } header: {
                        Text("Membership card")
                    } footer: {
                        Text("Signed in to \(provider.displayName). Signing out removes this card from the phone and the watch.")
                    }
        }
        .navigationTitle(entry.type.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Default card

    /// Every card that can be the default, from the card registry: each by
    /// the name of its type for an account card, by its own for the rest.
    private var cardChoices: [(id: String, name: String)] {
        model.walletEntries.map { entry in
            (entry.id, entry.type.isAccount ? entry.type.name : entry.title)
        }
    }

    /// The stored choice as the picker shows it: resolved, so a card that has
    /// gone, or no choice yet, reads as whichever card actually opens first.
    private var defaultCardChoice: Binding<String> {
        Binding(
            get: {
                DefaultCard.resolve(
                    stored: defaultCard.isEmpty ? nil : defaultCard,
                    entryIds: model.walletEntries.map(\.id)
                ) ?? ""
            },
            set: { newValue in
                defaultCard = newValue
                connectivity.sendPreferences()
            }
        )
    }

    // MARK: - Apple Watch

    @ViewBuilder
    private var watchSection: some View {
        Section {
            watchStatusPanel
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            DisclosureGroup("Connection details", isExpanded: $showWatchDetails) {
                watchDetails
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            // Where a Form puts explanations, from the same value the panel
            // reads, so the two cannot disagree.
            Text(watchStatus.explanation)
        }
    }

    /// The one fact this section leads with: whether the watch can show the
    /// code, and if not, why. Every watch with the app mirrors this iPhone.
    private struct WatchStatus {
        let symbol: String
        let tint: Color
        let title: String
        var caption: String?
        var captionSymbol: String?
        let explanation: String
    }

    /// Computed on every render, never cached in `@State`: the device binding
    /// and the photo status are computed reads that change without anything
    /// publishing, so a stored copy would sit there being wrong.
    private var watchStatus: WatchStatus {
        if let block = WatchBlock.current(model: model, connectivity: connectivity) {
            return WatchStatus(symbol: block.symbol, tint: block.tint, title: block.title, explanation: block.detail)
        }
        return WatchStatus(
            symbol: "applewatch",
            tint: .accentColor,
            title: L("Your watch shows the code too"),
            caption: watchContactCaption,
            captionSymbol: "applewatch.radiowaves.left.and.right",
            explanation: L("Every watch with the app gets this card and shows the same code as this iPhone, with or without the iPhone nearby.")
        )
    }

    @ViewBuilder
    private var watchStatusPanel: some View {
        let status = watchStatus
        SectionStatusPanel(
            tint: status.tint,
            title: status.title,
            caption: status.caption,
            captionSymbol: status.captionSymbol
        ) {
            Image(systemName: status.symbol)
        }
    }

    /// The same words the card screen uses, and only when there is a date.
    private var watchContactCaption: String? {
        guard let seen = connectivity.lastWatchContactAt else { return nil }
        return L("Checked in \(seen.formatted(.relative(presentation: .named).locale(Localization.locale)))")
    }

    /// The diagnostics, behind a disclosure. None of it is a health signal and
    /// none of it is presented as one.
    @ViewBuilder
    private var watchDetails: some View {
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
            // Both facts survive a relaunch now - the contact stamp in secure
            // storage, the send time in UserDefaults - and both are
            // forgotten on sign-out, because they describe an account's watch
            // and not this phone's.
            if let synced = connectivity.lastSyncedAt {
                Text(synced, format: .dateTime.day().month().hour().minute())
            } else {
                Text("Not yet").foregroundStyle(.secondary)
            }
        }

        Text("\"Watch app open now\" is only yes while \(Brand.name) is on screen on the watch. Checking in from your wrist does not need it.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    // MARK: - Garmin

    /// Garmin watches, picked once in Garmin Connect. Every one with the app
    /// mirrors the card like the Apple Watch does; this only says which do.
    @ViewBuilder
    private var garminSection: some View {
        Section {
            if garmin.isReady && !garmin.isConnectMobileInstalled {
                LabeledContent("Garmin") {
                    StatusPill(text: L("Garmin Connect not installed"), systemImage: "applewatch.slash", color: .secondary)
                }
            } else if garmin.devices.isEmpty {
                LabeledContent("Garmin") {
                    StatusPill(text: L("No Garmin chosen yet"), systemImage: "applewatch.slash", color: .secondary)
                }
            }
            ForEach(garmin.devices) { device in
                LabeledContent(device.name) {
                    if !device.appChecked {
                        StatusPill(text: L("Checking"), color: .secondary)
                    } else if device.appInstalled {
                        StatusPill(text: L("Installed"), systemImage: "applewatch", color: .green)
                    } else {
                        StatusPill(text: L("Not installed"), systemImage: "applewatch.slash", color: .orange)
                    }
                }
            }
            if garmin.bluetoothOff {
                LabeledContent("Bluetooth") {
                    StatusPill(text: L("Bluetooth is off"), systemImage: "antenna.radiowaves.left.and.right.slash", color: .orange)
                }
            } else if garmin.bluetoothDenied {
                LabeledContent("Bluetooth") {
                    StatusPill(text: L("Not allowed"), systemImage: "antenna.radiowaves.left.and.right.slash", color: .orange)
                }
            }
            if !garmin.devices.isEmpty {
                LabeledContent("Last watch contact") {
                    if let seen = garmin.lastContactAt {
                        Text(seen, format: .relative(presentation: .named))
                    } else {
                        Text("Not yet").foregroundStyle(.secondary)
                    }
                }
            }
            Button(L("Choose Garmin watches in Garmin Connect")) {
                garmin.chooseDevices()
            }
            if garmin.devices.contains(where: { $0.appChecked && !$0.appInstalled }) {
                Link(L("Install from the Connect IQ store"), destination: GarminConnectivity.storeURL)
            }
        } header: {
            Text("Garmin")
        } footer: {
            Text("Every Garmin with the app shows the same code as this iPhone. A Garmin reaches this iPhone through Garmin Connect, over Bluetooth; pick it there once and it is remembered.")
        }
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
                // Straight to the wrist, not with the next card sync - which
                // never comes while the card is set up elsewhere.
                connectivity.sendPreferences()
            }
        )
    }

    // MARK: - Device registration

    /// Who made this, where to get help, and whose app it is not. The
    /// provider's own pages are deliberately not linked from here: this is
    /// not the provider's app, and a row of their links made it look like one.
    private var aboutSection: some View {
        Section {
            LabeledContent(L("Version")) {
                Text(verbatim: Self.appVersion)
            }
            if let url = URL(string: Self.supportURL) {
                Link(destination: url) { Label("Support and FAQ", systemImage: "questionmark.circle") }
            }
            if let url = URL(string: Self.privacyURL) {
                Link(destination: url) { Label("Privacy policy", systemImage: "hand.raised") }
            }
        } header: {
            Text("About")
        } footer: {
            Text("\(Brand.name) is an independent app and is not affiliated with, endorsed by or connected to MultiSport or its operators. MultiSport is a trademark of its owner. Cards from any gym or provider can be added as a QR code or barcode.")
        }
    }

    private static let supportURL = "https://vvlasy.github.io/open-multisport/support"
    private static let privacyURL = "https://vvlasy.github.io/open-multisport/privacy"

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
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
                if let registered = registeredInstallationId {
                    if registered.caseInsensitiveCompare(CoreEnvironment.deviceId) == .orderedSame {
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
                IdentityRow(
                    label: L("This install"),
                    value: .id(CoreEnvironment.deviceId),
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
        if model.client.readDeviceBinding().installationId != nil {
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

            // The "classic" look redraws the card screen the way the
            // provider's own app does. Opt-in only, and only from here: the
            // default look is the app's own, and a lookalike offered to
            // everyone is how an independent app gets mistaken for the
            // provider's.
            Picker("Appearance", selection: $appTheme) {
                Text("Default").tag(AppTheme.open.rawValue)
                Text("Classic look").tag(AppTheme.multisport.rawValue)
            }
            // The wrist wears what the phone wears.
            .onChange(of: appTheme) { _, _ in connectivity.sendPreferences() }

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

    /// Signing out has to take the card off the watch too: leaving a usable
    /// card on a wrist after the account has been signed out on the phone
    /// would show a code for nobody.
    private func signOut() async {
        // The watch is told by `model.willSignOut`, which every sign-out path
        // goes through - and it is told the account is gone rather than that
        // the card is elsewhere, so it clears itself instead of sitting there
        // explaining a card that no longer has an owner. `client.signOut()`
        // forgets the custody stamp, so signing in again starts clean.
        await model.signOut()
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
        if case .offline = model.status { return L("Offline") }
        return L("Needs connection")
    }
}
