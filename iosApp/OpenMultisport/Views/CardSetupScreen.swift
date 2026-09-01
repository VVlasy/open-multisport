import Shared
import SwiftUI

/// Runs MultiSport's real virtual-card setup so THIS device becomes the
/// registered one: SMS verification → AssignVirtualAccess.
///
/// ⚠️ [MUTATES THE REAL ACCOUNT] It moves the card's virtual-access registration
/// onto this device's generated id, which stops the official app from showing
/// its QR until it is set up there again. It also sends a real SMS. It does not
/// touch the photo (the official app captures one here; we leave that to the
/// Change photo screen so no verification slot is spent). This is the "generate
/// new device id" mode.
struct CardSetupScreen: View {
    @EnvironmentObject private var model: CardModel
    @Environment(\.dismiss) private var dismiss

    private enum Stage { case intro, phone, code, working, done, failed }
    @State private var stage: Stage = .intro
    @State private var phoneNumber = ""
    @State private var code = ""
    @State private var privacyAccepted = false
    @State private var marketingAccepted = false
    @State private var message: String?

    /// The fresh install GUID this device claims the card onto.
    private var installationId: String { CoreEnvironment.deviceId }

    var body: some View {
        NavigationStack {
            Form {
                switch stage {
                case .intro: introSection
                case .phone: phoneSection
                case .code: codeSection
                case .working: Section { HStack { Spacer(); ProgressView("Working…"); Spacer() } }
                case .done: doneSection
                case .failed: failedSection
                }
            }
            .navigationTitle("Set up card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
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
                Text("This moves your MultiSport virtual card onto THIS device. Your official MultiSport app will stop showing its QR until you set it up there again. You'll get a real SMS with a code. Your photo is not touched — set it under Change photo if you need to.")
                    .foregroundStyle(.orange)
            }
        }
    }

    /// The demo backend runs the same three steps, so the flow is unchanged -
    /// only the warnings, which would be false, and the code, which is fixed.
    private var isDemo: Bool { CoreEnvironment.provider == .demo }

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
            Button("Confirm & activate") { Task { await confirm() } }
                .disabled(code.isEmpty)
            if let message { Text(message).foregroundStyle(.red).font(.callout) }
        }
    }

    private var doneSection: some View {
        Section {
            Label("Card activated on this device", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Button("Done") { dismiss() }
        }
    }

    private var failedSection: some View {
        Section {
            Label(message ?? "Setup failed", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
            Button("Try again") { message = nil; stage = .phone }
            Button("Cancel", role: .cancel) { dismiss() }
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
        // Device registered; now claim the card's virtual access for it.
        let assigned = (try? await model.client.setupAssignVirtualAccess(installationId: installationId)) ?? "UNKNOWN"
        switch assigned {
        case "OK":
            // Forget any prior binding so the next snapshot adopts our new id.
            model.client.clearDeviceBinding()
            await model.load(forceRefresh: true)
            stage = .done
        case "INSTALLATION_NOT_ACTIVE":
            message = "The device registration didn't take. Try the whole flow again."
            stage = .failed
        default:
            message = "Couldn't move the card to this device (\(assigned))."
            stage = .failed
        }
    }

    private func confirmMessage(_ status: String) -> String {
        switch status {
        case "INVALID_CODE": return "That code was wrong. Check the SMS and try again."
        case "INVALID_PHONE": return "That phone number wasn't accepted."
        case "PHONE_ON_OTHER_ACCOUNT": return "That number is tied to a different account."
        case "DEVICE_LIMIT_EXCEEDED": return "Device assignment limit reached for this account."
        case "TEMPORARY_PROBLEM": return "Temporary problem — try again."
        default: return "Couldn't confirm the code (\(status))."
        }
    }
}
