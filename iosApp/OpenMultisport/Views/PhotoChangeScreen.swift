import PhotosUI
import Shared
import SwiftUI
import Vision

struct PhotoChangeScreen: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedItem: PhotosPickerItem?
    @State private var selectedImage: UIImage?
    @State private var isCheckingLimit = true
    @State private var limitStatus: String = "UNKNOWN"
    @State private var isSubmitting = false
    @State private var showConfirmation = false
    @State private var faceDetected: Bool?
    @State private var submitResult: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    statusView
                } header: {
                    Text("Photo Change")
                } footer: {
                    Text("Changing your photo burns a finite server-side quota and triggers re-verification of your card. Your card status will change to Unverified.")
                        .foregroundStyle(.orange)
                }

                if limitStatus == "OK" {
                    Section("Select Photo") {
                        PhotosPicker(selection: $selectedItem, matching: .images) {
                            Label("Choose from Library", systemImage: "photo.on.rectangle")
                        }
                        .onChange(of: selectedItem) { _, newItem in
                            Task { await loadImage(from: newItem) }
                        }
                    }

                    if let selectedImage {
                        Section("Preview") {
                            VStack(spacing: 12) {
                                Image(uiImage: selectedImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxHeight: 300)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))

                                faceValidationLabel

                                Button(role: .destructive) {
                                    showConfirmation = true
                                } label: {
                                    Label("Submit Photo Change", systemImage: "arrow.up.circle")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                                .disabled(isSubmitting || faceDetected == false)
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }

                if let submitResult {
                    Section("Result") {
                        resultView(submitResult)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.callout)
                    }
                }
            }
            .navigationTitle("Change Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await checkLimit() }
            .confirmationDialog(
                "Are you sure?",
                isPresented: $showConfirmation,
                titleVisibility: .visible
            ) {
                Button("Submit Photo Change", role: .destructive) {
                    Task { await doSubmit() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will burn one of your limited photo-change slots and set your card to Unverified, queuing a human re-verification. This cannot be undone.")
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        if isCheckingLimit {
            HStack {
                ProgressView()
                Text("Checking photo change eligibility\u{2026}")
                    .foregroundStyle(.secondary)
            }
        } else {
            switch limitStatus {
            case "OK":
                Label("Photo change available", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            case "LIMIT_EXCEEDED":
                Label("Photo change limit exceeded", systemImage: "xmark.circle")
                    .foregroundStyle(.red)
            case "TEMPORARY_PROBLEM":
                Label("Temporary problem \u{2014} try again later", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            default:
                Label("Could not check eligibility", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var faceValidationLabel: some View {
        if let faceDetected {
            if faceDetected {
                Label("Face detected", systemImage: "face.smiling")
                    .font(.footnote)
                    .foregroundStyle(.green)
            } else {
                Label("No face detected \u{2014} photo may be rejected", systemImage: "face.dashed")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking for face\u{2026}").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func resultView(_ result: String) -> some View {
        switch result {
        case "OK":
            Label("Photo change submitted. Your card is now Unverified.", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case "LIMIT_EXCEEDED":
            Label("Limit exceeded \u{2014} no more changes allowed.", systemImage: "xmark.circle")
                .foregroundStyle(.red)
        case "INVALID_REQUEST":
            Label("Invalid request \u{2014} please try again.", systemImage: "xmark.circle")
                .foregroundStyle(.red)
        case "TEMPORARY_PROBLEM":
            Label("Temporary problem \u{2014} try again later.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        default:
            Label("Unknown result: \(result)", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
    }

    private func checkLimit() async {
        isCheckingLimit = true
        limitStatus = (try? await model.client.fetchPhotoChangeLimit()) ?? "UNKNOWN"
        isCheckingLimit = false
    }

    private func loadImage(from item: PhotosPickerItem?) async {
        guard let item else { return }
        selectedImage = nil
        faceDetected = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let uiImage = UIImage(data: data) else {
            errorMessage = "Could not load the selected image."
            return
        }
        selectedImage = uiImage
        errorMessage = nil
        await validateFace(in: uiImage)
    }

    private func validateFace(in image: UIImage) async {
        guard let cgImage = image.cgImage else {
            faceDetected = false
            return
        }
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let faces = request.results ?? []
            faceDetected = !faces.isEmpty
        } catch {
            faceDetected = false
        }
    }

    private func doSubmit() async {
        // The request carries only the installation id, so submitting without a
        // chosen photo is the "bogus empty call" - and a card with no virtual
        // access has no installation id to submit at all.
        guard let selectedImage else {
            errorMessage = "Choose a photo first."
            return
        }
        guard !model.needsCardSetup else {
            errorMessage = "Set up your virtual card on this device first."
            return
        }

        isSubmitting = true
        errorMessage = nil
        submitResult = nil
        let result = try? await model.client.fetchSubmitPhotoChange()
        submitResult = result ?? "UNKNOWN"
        isSubmitting = false

        if result == "OK" {
            AvatarStore.save(selectedImage, for: model.client.providerId, account: model.accountId)
            // The official app flips the card to Unverified the moment the photo
            // is committed locally, before any server round trip. Match that, so
            // the banner is right immediately and offline.
            model.markPhotoPendingVerification()
            await model.load(forceRefresh: true)
        }
    }
}

/// The face shown on the card. Local-only: `SubmitPhotoChange` carries no image
/// bytes, so this file is the only copy there is.
///
/// The file is keyed on the provider but *stamped* with the account it belongs
/// to, and a load for a different account wipes it rather than handing one
/// member another member's face - the same guard the official app applies in
/// `GetUserPhoto`.
enum AvatarStore {
    private static func url(for providerId: String) -> URL? {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("avatar_\(providerId).jpg")
    }

    private static func ownerURL(for providerId: String) -> URL? {
        url(for: providerId)?.deletingPathExtension().appendingPathExtension("owner")
    }

    static func save(_ image: UIImage, for providerId: String, account: String? = nil) {
        guard let url = url(for: providerId),
              let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: url, options: .atomic)
        guard let ownerURL = ownerURL(for: providerId) else { return }
        if let account, let stamp = account.data(using: .utf8) {
            try? stamp.write(to: ownerURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: ownerURL)
        }
    }

    /// Pass the current account id to have a face belonging to someone else
    /// discarded. A nil account means "not known yet" and never wipes.
    static func load(for providerId: String, account: String? = nil) -> UIImage? {
        guard let url = url(for: providerId) else { return nil }
        if let account, let ownerURL = ownerURL(for: providerId),
           let stamped = try? String(contentsOf: ownerURL, encoding: .utf8),
           stamped != account {
            delete(for: providerId)
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    static func delete(for providerId: String) {
        if let url = url(for: providerId) { try? FileManager.default.removeItem(at: url) }
        if let ownerURL = ownerURL(for: providerId) { try? FileManager.default.removeItem(at: ownerURL) }
    }
}
