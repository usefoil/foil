import AppKit
import SwiftUI

struct OnboardingView: View {
    @Environment(\.foilPalette) private var palette
    @Bindable var appState: AppState
    var onOpenAccessibility: (() -> Void)?
    var onOpenMicrophone: (() -> Void)?
    var onCheckMicrophone: (() -> Void)?
    var onRefreshSetupHealth: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onComplete: () -> Void
    var onDefer: (() -> Void)?
    var onStartLocalServer: ((LocalWhisperSetupModelID) -> Void)?
    var onStartPractice: (() -> Void)?
    var onStopPractice: (() -> Void)?
    var onEndPractice: (() -> Void)?
    var onPracticeStepChanged: ((Bool) -> Void)?
    var onHotkeyChanged: (() -> Void)?

    @State private var currentStep: Int = 0
    @State private var apiKey = ""
    @State private var credentialError: String?
    @State private var isChecking = false
    @State private var connectionChecked = false
    @State private var connectionMessage: String?

    private let steps = ["Transcription", "Configuration", "Insertion access", "Microphone", "First dictation", "Try another app"]

    init(
        appState: AppState,
        onOpenAccessibility: (() -> Void)? = nil,
        onOpenMicrophone: (() -> Void)? = nil,
        onCheckMicrophone: (() -> Void)? = nil,
        onRefreshSetupHealth: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onComplete: @escaping () -> Void,
        initialStep: Int = 0,
        onDefer: (() -> Void)? = nil,
        onStartLocalServer: ((LocalWhisperSetupModelID) -> Void)? = nil,
        onStartPractice: (() -> Void)? = nil,
        onStopPractice: (() -> Void)? = nil,
        onEndPractice: (() -> Void)? = nil,
        onPracticeStepChanged: ((Bool) -> Void)? = nil,
        onHotkeyChanged: (() -> Void)? = nil
    ) {
        self.appState = appState
        self.onOpenAccessibility = onOpenAccessibility
        self.onOpenMicrophone = onOpenMicrophone
        self.onCheckMicrophone = onCheckMicrophone
        self.onRefreshSetupHealth = onRefreshSetupHealth
        self.onOpenSettings = onOpenSettings
        self.onComplete = onComplete
        self.onDefer = onDefer
        self.onStartLocalServer = onStartLocalServer
        self.onStartPractice = onStartPractice
        self.onStopPractice = onStopPractice
        self.onEndPractice = onEndPractice
        self.onPracticeStepChanged = onPracticeStepChanged
        self.onHotkeyChanged = onHotkeyChanged
        _currentStep = State(initialValue: min(max(initialStep, 0), steps.count - 1))
    }

    var body: some View {
        FoilSetupSurface(width: 580, minHeight: 500) {
            VStack(alignment: .leading, spacing: 18) {
                FoilSetupHeader(title: "Welcome to \(AppBrand.name)", detail: "Let's turn your voice into your first transcript.")
                stepIndicator

                ScrollView {
                FoilSetupPanel {
                    Group {
                        switch currentStep {
                        case 0:
                            providerStep
                        case 1:
                            credentialStep
                        case 2:
                            accessibilityStep
                        case 3:
                            microphoneStep
                        case 4:
                            practiceStep
                        case 5:
                            insertionStep
                        default:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 208, alignment: .top)
                }

                }
                .frame(minHeight: 270, maxHeight: 400)
                navigationBar
            }
        }
        .onAppear {
            onRefreshSetupHealth?()
            onPracticeStepChanged?(currentStep == 4)
        }
        .onDisappear { onEndPractice?() }
        .onChange(of: currentStep) { _, step in
            appState.onboardingStep = step
            onPracticeStepChanged?(step == 4)
            switch step {
            case 2:
                onRefreshSetupHealth?()
            case 3:
                onRefreshSetupHealth?()
            default:
                break
            }
        }
        .onChange(of: appState.selectedTranscriptionProviderPresetID) { _, _ in
            appState.refreshApiKeyState()
            connectionChecked = false
            connectionMessage = nil
            credentialError = nil
            apiKey = ""
            appState.onboardingTranscript = nil
        }
        .onChange(of: appState.managedLocalRequested) { _, _ in
            connectionChecked = false
            connectionMessage = nil
            credentialError = nil
            apiKey = ""
            appState.onboardingTranscript = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .foilOnboardingUITestCommandRelay)) { notification in
            guard let command = OnboardingUITestCommand(notification: notification) else { return }
            handleUITestOnboardingCommand(command)
        }
    }

    // MARK: - Step Views

    private var providerStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeading(
                title: "Dictate on this Mac",
                description: "Local transcription is recommended: no account or API key. Download and set up a model once, then dictate offline. Cloud providers are available below.",
                systemImage: "waveform.path.ecg"
            )

            Picker("Transcription", selection: effectiveModeBinding) {
                ForEach(AppState.EffectiveTranscriptionMode.allCases) { mode in
                    Text(mode.displayName + (mode == .managedLocal ? " — recommended" : "")).tag(mode)
                }
            }
            .frame(maxWidth: 300, alignment: .leading)
            .accessibilityIdentifier("onboarding.providerPicker")
            .disabled(isChecking)

            Text(providerPrivacySummary)
                .font(.caption)
                .foregroundStyle(palette.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("onboarding.providerPrivacySummary")
        }
    }

    private var credentialStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if appState.effectiveTranscriptionMode == .managedLocal {
                stepHeading(title: "Set up local transcription",
                            description: "Choose your languages, then install a verified model without Terminal or an API key.",
                            systemImage: "desktopcomputer")
                ManagedLocalSetupView(appState: appState, context: .onboarding)
            } else if appState.selectedTranscriptionProvider.requiresAPIKey {
                stepHeading(title: "Connect \(appState.selectedTranscriptionProvider.displayName)",
                            description: appState.selectedTranscriptionProviderID.credentialInstructions,
                            systemImage: "key.fill")
                if let url = appState.selectedTranscriptionProviderID.apiKeysURL {
                    Link("Create or manage API keys", destination: url)
                        .accessibilityIdentifier("onboarding.providerApiKeysLink")
                }
                if let guide = appState.selectedTranscriptionProviderID.setupGuideURL {
                    Link("Provider setup and billing guidance", destination: guide)
                }
                Text("Your key is saved in macOS Keychain. Audio is sent to this provider when you record; testing the key does not send audio.")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                SecureField("Paste your API key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("onboarding.apiKeyField")
                Button(isChecking ? "Checking…" : "Save & Test") { checkConnection(saveKey: true) }
                    .buttonStyle(FoilPrimaryButtonStyle())
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isChecking)
                    .accessibilityIdentifier("onboarding.saveApiKeyButton")
                if appState.hasApiKey {
                    Button("Test saved key") { checkConnection(saveKey: false) }
                        .disabled(isChecking)
                }
            } else if appState.effectiveTranscriptionMode == .externalLocal {
                localConfiguration
            } else {
                stepHeading(title: "Connect your server", description: "Configure your OpenAI-compatible endpoint in Transcription settings, then test it here.", systemImage: "network")
                Button("Open Transcription Settings") { onOpenSettings?() }
                    .accessibilityIdentifier("onboarding.openTranscriptionSettingsButton")
                Button("Test connection") { checkConnection(saveKey: false) }
                    .disabled(isChecking)
            }
            if let message = credentialError {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(palette.warning)
            }
            if let message = connectionMessage {
                Label(message, systemImage: connectionChecked ? "checkmark.circle" : "info.circle")
                    .font(.callout)
                    .foregroundStyle(connectionChecked ? palette.success : palette.text)
            }
        }
    }

    private var localConfiguration: some View {
        let model = LocalWhisperSetupModel.option(id: appState.localWhisperSetupModelID)
        let commands = LocalWhisperSetupCommands(model: model)
        return VStack(alignment: .leading, spacing: 12) {
            stepHeading(title: "Advanced external local server", description: "This optional mode connects to whisper.cpp that you install and run yourself. Foil cannot verify which model an external server loaded.", systemImage: "terminal")
            Picker("Local model", selection: $appState.localWhisperSetupModelID) {
                ForEach(LocalWhisperSetupModel.all) { option in
                    Text("\(option.displayName) — \(option.languageScope)").tag(option.id)
                }
            }
            Text("\(model.languageScope). \(model.performanceGuidance)")
                .font(.caption)
            Text("Choose an English model only if you dictate in English. Large V3 Turbo and Large V3 support multiple languages.")
                .font(.caption)
                .foregroundStyle(palette.secondary)
            Link("Advanced whisper.cpp installation guide", destination: URL(string: "https://github.com/ggml-org/whisper.cpp#quick-start")!)
            DisclosureGroup("Advanced Terminal commands") {
                setupCommand("1. Install source", commands.cloneCommand)
                setupCommand("2. Build", commands.buildCommand)
                setupCommand("3. Install FFmpeg for audio conversion", commands.ffmpegInstallCommand)
                setupCommand("4. Download model", commands.downloadCommand)
            }
            HStack {
                Button("Start local model") { onStartLocalServer?(model.id) }
                    .disabled(appState.localWhisperServerState.isStarting || onStartLocalServer == nil)
                    .accessibilityIdentifier("onboarding.startLocalModel")
                Button("Test connection") { checkConnection(saveKey: false) }
                    .disabled(isChecking)
            }
            switch appState.providerConnectionTestState {
            case .succeeded(let message):
                Label(message, systemImage: "checkmark.circle").font(.caption).foregroundStyle(palette.success)
            case .warning(let message), .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning)
            case .running: ProgressView("Checking server…")
            case .idle: Text("Install the model, start it, then test the connection.").font(.caption)
            }
            Button("Open Transcription Settings") { onOpenSettings?() }
                .accessibilityIdentifier("onboarding.openTranscriptionSettingsButton")
        }
    }

    private func setupCommand(_ title: String, _ command: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.callout.bold())
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .accessibilityLabel("Copy \(title)")
            }
            Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
        .padding(.vertical, 5)
    }

    private func checkConnection(saveKey: Bool) {
        if appState.selectedTranscriptionProviderPresetID == .customOpenAICompatible,
           appState.customTranscriptionBaseURLValue == nil {
            credentialError = "Invalid base URL. Use an http:// or https:// URL."
            connectionChecked = false
            connectionMessage = nil
            return
        }
        let provider = appState.selectedTranscriptionProvider
        let key = saveKey ? apiKey.trimmingCharacters(in: .whitespacesAndNewlines) : appState.selectedProviderApiKey
        isChecking = true
        credentialError = nil
        connectionChecked = false
        Task { @MainActor in
            defer { isChecking = false }
            do {
                let result = try await TranscriptionService().withProvider(provider).validateProviderConfiguration(
                    apiKey: key, requiredModels: [provider.transcriptionModel]
                )
                guard provider == appState.selectedTranscriptionProvider else {
                    credentialError = "The provider changed. Test the current provider to continue."
                    return
                }
                if saveKey { try KeychainHelper.save(apiKey: key ?? "", for: provider.id) }
                appState.refreshApiKeyState()
                connectionChecked = true
                connectionMessage = result == .reachableWithoutModelValidation
                    ? "Server reached. Your first dictation will test the loaded model."
                    : "Connection checked. Next, try your microphone."
                apiKey = ""
            } catch {
                credentialError = "Could not connect. \(error.localizedDescription)"
            }
        }
    }

    private var accessibilityStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeading(
                title: "Accessibility Permission",
                description: "\(AppBrand.name) needs Accessibility access to paste transcribed text into other apps.",
                systemImage: "hand.point.up.left.fill"
            )

            permissionStatusBadge(state: appState.accessibilityState, readyLabel: "Accessibility enabled")

            Button {
                onOpenAccessibility?()
            } label: {
                Label("Open Privacy & Security Settings", systemImage: "gearshape")
            }
            .font(.caption)
            .accessibilityIdentifier("onboarding.openAccessibilityButton")
        }
    }

    private var microphoneStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeading(
                title: "Microphone Access",
                description: "\(AppBrand.name) needs microphone access to record your voice for transcription.",
                systemImage: "mic.fill"
            )

            permissionStatusBadge(state: appState.microphoneState, readyLabel: "Microphone access granted")

            if appState.microphoneState == .unknown {
                Button {
                    onCheckMicrophone?()
                } label: {
                    Label("Check Microphone Access", systemImage: "checkmark.circle")
                }
                .font(.caption)
                .accessibilityIdentifier("onboarding.checkMicrophoneButton")
            }

            Button {
                onOpenMicrophone?()
            } label: {
                Label("Open Privacy & Security Settings", systemImage: "gearshape")
            }
            .font(.caption)
            .accessibilityIdentifier("onboarding.openMicrophoneButton")
        }
    }

    private var canAdvance: Bool {
        guard !isChecking, !appState.canCancelRecordingControl, !appState.canCancelTranscriptionControl else { return false }
        switch currentStep {
        case 1:
            if appState.effectiveTranscriptionMode == .managedLocal {
                return appState.managedLocalRuntime.session?.isRunning == true
            }
            return connectionChecked
        case 2: return appState.accessibilityState == .ready
        case 3: return appState.microphoneState == .ready
        case 4: return appState.hasPracticeTranscript
        default: return true
        }
    }

    private var practiceStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepHeading(title: "Try your first dictation", description: "Your practice transcript appears here. It is not pasted into another app or saved in History.", systemImage: "mic")
            Picker("Shortcut", selection: $appState.hotkeyChoice) {
                Text("Right Command").tag(HotkeyMonitor.HotkeyChoice.rightCommand)
                Text("Right Option").tag(HotkeyMonitor.HotkeyChoice.rightOption)
                Text("Globe/Fn").tag(HotkeyMonitor.HotkeyChoice.globeFn)
                if appState.hotkeyChoice == .custom {
                    Text(appState.hotkeyDisplayName).tag(HotkeyMonitor.HotkeyChoice.custom)
                }
            }
            .disabled(appState.canCancelRecordingControl || appState.canCancelTranscriptionControl)
            .onChange(of: appState.hotkeyChoice) { _, _ in onHotkeyChanged?() }
            Picker("Recording mode", selection: $appState.recordingMode) {
                Text("Hold to record").tag(HotkeyMonitor.RecordingMode.hold)
                Text("Press to start / stop").tag(HotkeyMonitor.RecordingMode.toggle)
            }
            .disabled(appState.canCancelRecordingControl || appState.canCancelTranscriptionControl)
            .onChange(of: appState.recordingMode) { _, _ in onHotkeyChanged?() }
            Text(appState.dictationInstruction).font(.headline)
            Text("Try saying: ‘This is my first dictation with Foil.’")
            Text("Input: \(AudioRecorder.availableInputDevices().first(where: { $0.uid == appState.selectedInputDeviceUID })?.name ?? "System default microphone")")
                .font(.caption)
            if appState.status == .startingRecording {
                ProgressView(appState.statusText)
                Button("Cancel") { onEndPractice?() }
            } else if appState.status == .recording {
                LiveAudioLevelBars(levels: appState.audioLevelHistory, phase: .recording, barCount: 14, height: 26, tint: palette.text)
                Button("Stop and transcribe") { onStopPractice?() }
                    .buttonStyle(FoilPrimaryButtonStyle())
            } else if appState.status == .transcribing {
                ProgressView("Transcribing your recording…")
                Button("Cancel") { onEndPractice?() }
            } else {
                Button("Record a practice phrase") { onStartPractice?() }
                    .buttonStyle(FoilPrimaryButtonStyle())
                    .disabled(!appState.isSetupReady || onStartPractice == nil)
                    .accessibilityIdentifier("onboarding.recordPractice")
            }
            if case .error(let message) = appState.status {
                Text(message).foregroundStyle(palette.warning)
            }
            if let transcript = appState.onboardingTranscript {
                Text(transcript).textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.subtle, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("onboarding.practiceTranscript")
                Label("Transcription worked", systemImage: "checkmark.circle")
                    .foregroundStyle(palette.success)
            }
        }
    }

    private var insertionStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepHeading(title: "Try Foil in another app", description: "Open a blank note in Notes or TextEdit and click into it. Use your shortcut to dictate another short phrase. Stay in that app until processing finishes.", systemImage: "text.cursor")
            Text(appState.dictationInstruction).font(.headline)
            Toggle("I saw my words appear in the other app", isOn: $appState.onboardingInsertionConfirmed)
                .accessibilityIdentifier("onboarding.insertionConfirmed")
            Text(appState.onboardingInsertionConfirmed ? "Insertion confirmed by you." : "Insertion has not been confirmed. You can finish now and try it later.")
                .font(.caption)
            Text("If text does not appear, open Foil from the menu bar and choose Copy last result, then paste with Command-V.")
            Text("Foil stays in the menu bar when this window closes. Open Foil → General to choose Launch at Login.")
                .font(.caption)
        }
    }

    // MARK: - Helpers

    private var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-testing")
    }

    private var stepIndicator: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Step \(currentStep + 1) of \(steps.count): \(steps[currentStep])")
                .font(.callout.weight(.medium))
            ProgressView(value: Double(currentStep), total: Double(steps.count - 1))
                .tint(palette.controlTint)
                .accessibilityLabel("Setup progress")
        }
        .accessibilityIdentifier("onboarding.stepIndicator")
    }

    private var navigationBar: some View {
        HStack(spacing: 10) {
            if currentStep > 0 {
                Button {
                    withAnimation {
                        currentStep -= 1
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(isChecking || appState.canCancelRecordingControl || appState.canCancelTranscriptionControl)
                .accessibilityIdentifier("onboarding.backButton")
            }

            if let onDefer {
                Button("Finish setup later", action: onDefer)
                    .disabled(isChecking || appState.canCancelRecordingControl || appState.canCancelTranscriptionControl)
                    .accessibilityIdentifier("onboarding.deferButton")
            }
            Spacer()

            Text("Step \(currentStep + 1) of \(steps.count)")
                .font(.caption)
                .foregroundStyle(palette.secondary)

            if currentStep < steps.count - 1 {
                Button {
                    withAnimation {
                        currentStep += 1
                    }
                } label: {
                    Label("Next", systemImage: "chevron.right")
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(FoilPrimaryButtonStyle())
                .disabled(!canAdvance)
                .accessibilityIdentifier("onboarding.nextButton")
            } else {
                Button {
                    onComplete()
                } label: {
                    Label("Get Started", systemImage: "checkmark.circle")
                }
                .buttonStyle(FoilPrimaryButtonStyle())
                .disabled(!appState.isSetupReady || !appState.hasPracticeTranscript || appState.canCancelRecordingControl || appState.canCancelTranscriptionControl)
                .accessibilityIdentifier("onboarding.getStartedButton")
            }
        }
    }

    private func stepHeading(title: String, description: String, systemImage: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(palette.subtle)
                Image(systemName: systemImage)
                    .font(.system(size: 21, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(palette.text)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.text)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func handleUITestOnboardingCommand(_ command: OnboardingUITestCommand) {
        switch command.name {
        case "goToMicrophone":
            currentStep = 3
        case "goToAccessibility":
            currentStep = 2
        case "goToCredentials":
            currentStep = 1
        case "goToFinal":
            currentStep = steps.count - 1
        case "goToPractice":
            currentStep = 4
        case "selectLocalProvider":
            appState.selectedTranscriptionProviderPresetID = .localWhisperCPP
        case "selectManagedProvider":
            appState.selectTranscriptionMode(.managedLocal)
        case "checkMicrophone":
            onCheckMicrophone?()
        case "grantAccessibility":
            appState.updateAccessibilityState(isTrusted: true)
        case "grantMicrophone":
            appState.updateMicrophoneState(isReady: true)
        case "complete":
            if appState.isSetupReady && appState.hasPracticeTranscript { onComplete() }
        case "seedPracticeTranscript":
            guard isUITesting else { return }
            appState.onboardingTranscript = "A fixture transcript for setup testing."
        default:
            break
        }
    }

    private var providerPrivacySummary: String {
        switch appState.effectiveTranscriptionMode {
        case .managedLocal:
            "Audio stays on this Mac for transcription. If Cleanup is enabled, transcript text is sent separately to its selected cleanup provider."
        case .groq:
            "Audio is sent to Groq for Whisper transcription. Cleanup can use Groq chat models when enabled."
        case .openAI:
            "Audio is sent to OpenAI for Whisper transcription. Cleanup stays off unless you choose a separate cleanup endpoint later."
        case .externalLocal:
            "Audio is sent to the external OpenAI-compatible server at your configured local address. Foil cannot verify its loaded model."
        case .custom:
            "Audio is sent to the OpenAI-compatible endpoint you configure in Settings."
        }
    }

    private var effectiveModeBinding: Binding<AppState.EffectiveTranscriptionMode> {
        Binding(get: { appState.effectiveTranscriptionMode },
                set: { appState.selectTranscriptionMode($0) })
    }

    @ViewBuilder
    private func permissionStatusBadge(state: AppState.PermissionState, readyLabel: String) -> some View {
        switch state {
        case .ready:
            Label(readyLabel, systemImage: "checkmark.circle.fill")
                .setupStatusBadge(foreground: palette.success)
                .accessibilityLabel("Ready")
        case .needsAction(let message):
            Label(message, systemImage: "exclamationmark.circle.fill")
                .setupStatusBadge(foreground: palette.warning)
                .accessibilityLabel("Needs attention: \(message)")
        case .unknown:
            Label("Checking...", systemImage: "circle.dotted")
                .setupStatusBadge(foreground: palette.secondary)
                .accessibilityLabel("Checking status")
        }
    }
}

struct FoilSetupHeader: View {
    @Environment(\.foilPalette) private var palette
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            FoilCylinderMark(size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(palette.headerSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foilSectionHeader(palette)
    }
}

struct FoilSetupSurface<Content: View>: View {
    @Environment(\.foilPalette) private var palette
    var width: CGFloat
    var minHeight: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(24)
            .frame(width: width, alignment: .top)
            .frame(minHeight: minHeight, alignment: .top)
            .foregroundStyle(palette.text)
            .background(palette.paper)
    }
}

struct FoilSetupPanel<Content: View>: View {
    @Environment(\.foilPalette) private var palette
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(palette.paper, in: .rect(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13).strokeBorder(palette.outline).allowsHitTesting(false)
            }
    }
}

private extension View {
    func setupStatusBadge(foreground: Color) -> some View {
        self
            .font(.caption.weight(.medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(foreground).allowsHitTesting(false) }
    }
}

struct FoilCylinderMark: View {
    var size: CGFloat = 44

    var body: some View {
        Image(nsImage: FoilMenuMark.image)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
