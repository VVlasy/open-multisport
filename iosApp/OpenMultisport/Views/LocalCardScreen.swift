import PhotosUI
import Shared
import SwiftUI
import UIKit
import Vision

/// One of the person's own cards, open: the code, full size, and nothing
/// that counts down - a fixed code has no clock to show.
struct LocalCardScreen: View {
    @EnvironmentObject private var model: CardModel
    let card: LocalCard
    var onBack: () -> Void
    @State private var showEditor = false
    @State private var showCardSettings = false
    @State private var showDeleteConfirm = false
    @AppStorage("cardFullBrightness") private var cardFullBrightness = true
    @State private var brightnessToken: Int?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                    CheckInCodeView(code: card.render(), maxHeight: 300)
                        .frame(maxWidth: .infinity)
                    VStack(spacing: 4) {
                        Text(card.payload)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                        Text(verbatim: symbologyLabel(card.symbology) + " · " + L("fixed code, it does not change"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
            // The app's bar belongs to the wallet, not to a card's page.
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onBack) {
                        Label("Cards", systemImage: "chevron.left")
                            .labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    DefaultCardStar(id: card.id)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCardSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(Text("Card settings"))
                }
            }
            // This card's own page of Settings - edit, remove - the same one
            // Settings opens. A removal there takes the card from the wallet,
            // and the wallet closes this screen.
            .sheet(isPresented: $showCardSettings) {
                SettingsScreen(onClose: { showCardSettings = false }, initialCard: card.id)
            }
            .sheet(isPresented: $showEditor) {
                LocalCardEditor(initial: card)
            }
            .confirmationDialog("Remove card", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Remove card", role: .destructive) {
                    model.deleteLocalCard(id: card.id)
                    onBack()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Remove \(card.name)? The code is stored only on this phone.")
            }
            .onAppear(perform: raiseBrightness)
            .onDisappear(perform: restoreBrightness)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.name)
                .font(.title2.bold())
            if !card.note.isEmpty {
                Text(card.note)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .foregroundStyle(.white)
        .background(card.tileColour)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        // Where the wallet's card flies to when it opens.
        .cardAnchor(cornerRadius: 16)
    }

    private func raiseBrightness() {
        guard cardFullBrightness else { return }
        brightnessToken = ScreenBrightness.shared.raise()
    }

    /// Only this screen's own raise: the card is usually back in its tile and
    /// the brightness on its way down long before this runs.
    private func restoreBrightness() {
        if let brightnessToken { ScreenBrightness.shared.restore(raisedBy: brightnessToken) }
        brightnessToken = nil
    }
}

/// Adds or edits one of the person's own cards: a name, a code type, the
/// code itself - typed, or read off a photo - and a note and colour.
///
/// Saving goes through the shared `LocalCards.prepare`, so what counts as a
/// valid EAN-13 or a legal Code 128 is decided once, in Kotlin, for both
/// platforms.
struct LocalCardEditor: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss

    /// The card being edited, or nil for a new one.
    var initial: LocalCard?
    /// Open straight into the photo picker, for the "read it from a photo" way in.
    var scanFirst = false
    var onSaved: ((LocalCard) -> Void)?

    @State private var name = ""
    @State private var payload = ""
    @State private var symbologyName = "QR"
    @State private var note = ""
    @State private var colorHex = LocalCards.shared.COLOURS.first ?? "1B7F5B"
    @State private var problem: String?
    @State private var scanMessage: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var didOfferScan = false

    private let symbologies = LocalCards.shared.SYMBOLOGIES
    private let colours = LocalCards.shared.COLOURS

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("The gym, or the card"))
                        .textInputAutocapitalization(.words)
                } header: {
                    Text("Name")
                }

                Section {
                    Picker("Code type", selection: $symbologyName) {
                        ForEach(symbologies, id: \.name) { symbology in
                            Text(symbologyLabel(symbology)).tag(symbology.name)
                        }
                    }
                    TextField("Code", text: $payload, prompt: Text("Exactly as printed under the barcode"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                    if CameraPicker.isAvailable {
                        Button { showCamera = true } label: {
                            Label("Photograph the code", systemImage: "camera")
                        }
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Read it from a photo", systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text("Code")
                } footer: {
                    if let scanMessage {
                        Text(scanMessage)
                    }
                }

                if let preview = previewCode {
                    Section {
                        CheckInCodeView(code: preview, maxHeight: 180)
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    TextField("Note (optional)", text: $note)
                } header: {
                    Text("Note (optional)")
                }

                Section {
                    HStack(spacing: 12) {
                        ForEach(colours, id: \.self) { hex in
                            Circle()
                                .fill(LocalCard.colour(fromHex: hex))
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if hex == colorHex {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .onTapGesture { colorHex = hex }
                                .accessibilityAddTraits(hex == colorHex ? .isSelected : [])
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                } header: {
                    Text("Colour")
                }

                if let problem {
                    Label {
                        Text(problem)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .foregroundStyle(.red)
                    .listRowBackground(Color.red.opacity(0.09))
                }
            }
            .navigationTitle(initial == nil ? L("New card") : L("Edit card"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || payload.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker(camera: .rear) { image in read(image) }
                    .ignoresSafeArea()
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    defer { photoItem = nil }
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else {
                        scanMessage = L("No QR code or barcode found in that photo. Try a sharper, closer shot.")
                        return
                    }
                    read(image)
                }
            }
            .onAppear {
                if let initial {
                    name = initial.name
                    payload = initial.payload
                    symbologyName = initial.symbology.name
                    note = initial.note
                    colorHex = initial.colorHex
                }
                // Once, on arrival: a cancelled picker must not come straight back.
                if scanFirst, !didOfferScan {
                    didOfferScan = true
                    if CameraPicker.isAvailable {
                        showCamera = true
                    }
                }
            }
        }
    }

    private var previewCode: RenderedCode? {
        let trimmed = payload.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let symbology = LocalCards.shared.symbologyNamed(name: symbologyName) else { return nil }
        // The preview draws what would be saved, check digit included, and
        // shows nothing for a code that would not save.
        let outcome = LocalCards.shared.prepareOrProblem(
            name: "preview", payload: trimmed, symbology: symbology, note: "", colorHex: colorHex,
            id: nil, nowMillis: 0
        )
        return outcome.card?.render()
    }

    private func read(_ image: UIImage) {
        guard let found = BarcodeReader.read(image) else {
            scanMessage = L("No QR code or barcode found in that photo. Try a sharper, closer shot.")
            return
        }
        payload = found.payload
        symbologyName = found.symbologyName
        scanMessage = L("Code read from the photo.")
        problem = nil
    }

    private func save() {
        guard let symbology = LocalCards.shared.symbologyNamed(name: symbologyName) else { return }
        let outcome = LocalCards.shared.prepareOrProblem(
            name: name,
            payload: payload,
            symbology: symbology,
            note: note,
            colorHex: colorHex,
            id: initial?.id,
            nowMillis: initial?.createdAtMillis ?? Int64(Date().timeIntervalSince1970 * 1000)
        )
        if let card = outcome.card {
            model.saveLocalCard(card)
            dismiss()
            onSaved?(card)
        } else {
            problem = Self.problemLabel(outcome.problem)
        }
    }

    private static func problemLabel(_ problem: LocalCardProblem?) -> String {
        switch problem?.name {
        case "NAME_EMPTY": return L("Give the card a name.")
        case "PAYLOAD_EMPTY": return L("Enter the code.")
        case "EAN_NOT_DIGITS": return L("EAN-13 is digits only.")
        case "EAN_WRONG_LENGTH": return L("EAN-13 has 12 or 13 digits.")
        case "EAN_BAD_CHECK_DIGIT": return L("That is not a valid EAN-13 — the last digit does not match.")
        case "CODE128_NOT_ASCII": return L("Code 128 cannot carry accented letters.")
        default: return L("Enter the code.")
        }
    }
}

extension LocalCard {
    static func colour(fromHex hex: String) -> Color {
        var value: UInt64 = 0
        guard hex.count == 6, Scanner(string: hex).scanHexInt64(&value) else { return Color("AccentColor") }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Finds one QR code or barcode in a still photo, with Vision.
///
/// Only the symbologies the app can draw back are accepted: a Code 39 read
/// off a card would be saved as something the card screen cannot render,
/// which is worse than "nothing found".
enum BarcodeReader {
    struct Found {
        let payload: String
        /// The Kotlin `Symbology` name.
        let symbologyName: String
    }

    static func read(_ image: UIImage) -> Found? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr, .code128, .ean13, .pdf417, .aztec, .dataMatrix]
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: cgOrientation(image.imageOrientation))
        guard (try? handler.perform([request])) != nil else { return nil }
        for result in request.results ?? [] {
            guard let payload = result.payloadStringValue, !payload.isEmpty,
                  let name = symbologyName(result.symbology) else { continue }
            return Found(payload: payload, symbologyName: name)
        }
        return nil
    }

    private static func symbologyName(_ symbology: VNBarcodeSymbology) -> String? {
        switch symbology {
        case .qr: return "QR"
        case .code128: return "CODE_128"
        case .ean13: return "EAN_13"
        case .pdf417: return "PDF_417"
        case .aztec: return "AZTEC"
        case .dataMatrix: return "DATA_MATRIX"
        default: return nil
        }
    }

    private static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
