import SwiftUI

struct WiFiDictationSettings: View {
    @Environment(\.foilPalette) private var palette
    let appState: AppState
    let server: WiFiDictationServer
    @State private var revoking: WiFiDevice?

    private func setSharing(_ enabled: Bool) {
        if enabled { server.start { [weak state = appState] in state?.wifiModel } }
        else { server.disableSharing() }
    }

    private var usesLocalWhisper: Bool {
        appState.effectiveTranscriptionMode == .managedLocal || appState.effectiveTranscriptionMode == .externalLocal
    }

    private func setResume(_ enabled: Bool) {
        server.setResumeOnLaunch(enabled) { [weak state = appState] in state?.wifiModel }
    }

    private var firstPhone: Bool { server.devices.isEmpty }

    private func pair() {
        if !server.sharingRequested { setSharing(true) }
        server.invite()
    }

    private var sharingTitle: String {
        if server.isRunning { return "Sharing over Wi-Fi" }
        if server.sharingRequested { return server.status }
        return appState.wifiModel == nil ? "Local model required" : "Sharing is off"
    }

    var body: some View {
        VStack(spacing: 0) {
            if server.inviteID == nil {
                StudioBanner(detail: "Use this Mac to transcribe speech from your iPhone over the same Wi-Fi.") {
                    Text(sharingTitle)
                        .accessibilityIdentifier("settings.wifi.sharingTitle")
                } illustration: {
                    HStack(spacing: 9) {
                        Image(systemName: "iphone")
                        Image(systemName: "wifi").font(.body).foregroundStyle(palette.headerText)
                        Image(systemName: "laptopcomputer")
                    }
                    .font(.title)
                }
                .padding(.horizontal, 20)
            }
            sharingForm
        }
        .foregroundStyle(palette.text)
        .background(palette.paper)
    }

    private var sharingForm: some View {
        Form {
            Section {
                if !firstPhone || server.sharingRequested || appState.wifiModel == nil {
                    Toggle("Allow iPhone connections", isOn: Binding(
                        get: { server.sharingRequested }, set: setSharing
                    ))
                    .toggleStyle(.switch)
                    .disabled(!server.sharingRequested && appState.wifiModel == nil)
                    .accessibilityIdentifier("settings.wifi.sharing")
                }
                if server.resumeOnLaunch || !firstPhone {
                    Toggle("Resume sharing when Foil opens", isOn: Binding(
                        get: { server.resumeOnLaunch }, set: setResume
                    ))
                    .toggleStyle(.switch)
                    .disabled(!server.resumeOnLaunch && (!server.canEnableResume || !usesLocalWhisper))
                    .accessibilityIdentifier("settings.wifi.resume")
                    if !server.sharingRequested {
                        Text("Your iPhone is still paired. Turn on sharing to reconnect.")
                            .font(.callout).foregroundStyle(palette.secondary)
                    }
                }
                if server.inviteID == nil && (server.sharingRequested || server.status != "Off") {
                    LabeledContent("Status", value: server.status)
                }
                if let model = appState.wifiModel {
                    LabeledContent("Local model", value: ManagedLocalPresentation.name(for: model.name))
                    if server.inviteID == nil && server.devices.count < 8 &&
                        (server.isRunning || (firstPhone && !server.sharingRequested)) {
                        Button(firstPhone ? "Pair iPhone" : "Pair another iPhone", systemImage: "qrcode", action: pair)
                            .buttonStyle(FoilPrimaryButtonStyle())
                            .accessibilityIdentifier(firstPhone && !server.sharingRequested
                                ? "settings.wifi.startPairing" : "settings.wifi.invite")
                    }
                } else {
                    HStack {
                        Text("Start a local Whisper model to pair an iPhone.")
                        Spacer()
                        Button("Transcription", systemImage: "chevron.right") {
                            FoilAppSection.request(.transcription)
                        }
                        .accessibilityIdentifier("settings.wifi.openTranscription")
                    }
                }
            }

            if server.inviteID != nil {
                Section(server.pending == nil ? "Pair iPhone" : "Confirm pairing") {
                    if let approval = server.pending {
                        Text("Allow \(approval.request.name) to use this Mac for transcription?")
                            .font(.headline)
                        Text("Check that both codes match before you allow access.")
                        Text(String(approval.request.number)).font(.title.monospacedDigit().bold())
                        HStack {
                            Button("Deny", role: .destructive) { server.decide(approval.id, allow: false) }
                            Button("Allow connection") { server.decide(approval.id, allow: true) }
                                .buttonStyle(FoilPrimaryButtonStyle())
                                .accessibilityIdentifier("settings.wifi.allow")
                        }
                    } else if let invitation = server.invitation {
                        Text("On your iPhone, open Foil and tap **Scan QR code**.")
                        if let image = SettingsView.qrCodeImage(from: invitation.code) {
                            // Keep the QR code's quiet zone white in every appearance.
                            Image(nsImage: image)
                                .interpolation(.none).resizable().scaledToFit()
                                .frame(width: 205, height: 205)
                                .padding(20).background(.white, in: .rect(cornerRadius: 12))
                                .accessibilityLabel("Private iPhone pairing QR code")
                                .privacySensitive()
                        }
                        DisclosureGroup("Enter invitation manually") {
                            Text(invitation.code).font(.body.monospaced()).textSelection(.enabled)
                                .privacySensitive().fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            if let expires = server.expires { Text("Expires in \(expires, style: .timer)") }
                            Spacer()
                            Button("Cancel") { server.cancelInvitation() }
                        }
                    } else {
                        ProgressView("Preparing invitation…")
                    }
                }
            }

            DeviceActivityView(server: server) { revoking = $0 }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear { server.loadDevices() }
        .alert("Revoke iPhone access?", isPresented: Binding(
            get: { revoking != nil }, set: { if !$0 { revoking = nil } }
        ), presenting: revoking) { device in
            Button("Revoke", role: .destructive) { server.revoke(device.id) }
            Button("Cancel", role: .cancel) {}
        } message: { device in
            let label = device.label(among: server.devices)
            if server.devices.count == 1 {
                Text("\(label) will need to pair again. Removing the last iPhone turns off automatic sharing.")
            } else {
                Text("\(label) will be disconnected and will need to pair again.")
            }
        }
    }
}
