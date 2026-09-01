import Shared
import SwiftUI

struct PhotoChangeScreen: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss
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
                    Text("Status")
                } footer: {
                    Text("Changing your photo burns a finite server-side quota and triggers re-verification of your card. Your card status will change to Unverified.")
                        .foregroundStyle(.orange)
                }

                if limitStatus == "OK" {
                    PhotoCaptureSections(image: $selectedImage, faceDetected: $faceDetected) {
                        errorMessage = $0
                    }

                    if selectedImage != nil {
                        Section {
                            Button(role: .destructive) {
                                showConfirmation = true
                            } label: {
                                Label("Submit photo change", systemImage: "arrow.up.circle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .disabled(isSubmitting || faceDetected == false)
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
            .navigationTitle("Change photo")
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
                Button("Submit photo change", role: .destructive) {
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
