import AppKit
import CoreAudio
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    enum Tab: Hashable, CaseIterable {
        case general
        case agentAccess
        case recording
        case transcription
        case cleanup
        case paste
        case privacy
        case whatsNew
        case experimental

        var title: String {
            switch self {
            case .agentAccess: "Agent Access"
            case .general: "General"
            case .recording: "Recording"
            case .transcription: "Transcription"
            case .cleanup: "Cleanup"
            case .paste: "Paste"
            case .privacy: "Storage"
            case .whatsNew: "What's New"
            case .experimental: "Experimental"
            }
        }

        var systemImage: String? {
            switch self {
            case .agentAccess: nil
            case .general: "gearshape"
            case .recording: "mic"
            case .transcription: "waveform"
            case .cleanup: "wand.and.stars"
            case .paste: "text.cursor"
            case .privacy: "lock"
            case .whatsNew: "sparkles"
            case .experimental: "testtube.2"
            }
        }

        @ViewBuilder
        var icon: some View {
            if self == .agentAccess {
                AgentAccessRobotIcon()
            } else if let systemImage {
                Image(systemName: systemImage)
            }
        }

        var accessibilityIdentifier: String {
            switch self {
            case .agentAccess: "settings.tab.agentAccess"
            case .general: "settings.tab.general"
            case .recording: "settings.tab.recording"
            case .transcription: "settings.tab.transcription"
            case .cleanup: "settings.tab.cleanup"
            case .paste: "settings.tab.paste"
            case .privacy: "settings.tab.privacy"
            case .whatsNew: "settings.tab.whatsNew"
            case .experimental: "settings.tab.experimental"
            }
        }
    }

    enum ExperimentalCopy {
        static let pasteRoutingPurpose = "Auto-pastes back into the app you started from while you keep working elsewhere."
        static let pasteTargetTitle = "Return to starting app"
        static let pasteTargetOnDescription = "After transcribing, refocuses the app where recording began and pastes there."
        static let pasteTargetOffDescription = "Pastes into the app active when transcription finishes."
        static let queuedPasteTitle = "Queue transcriptions for later paste"
        static let queuedPasteDescription = "Completed transcripts wait in the menu until you paste them. Delivery may briefly switch apps or windows."
        static let queuedPasteShortcutConflict = "Delivery shortcut conflicts with the custom recording shortcut."
        static let backgroundPasteTitle = "Try background paste"
        static let backgroundPasteDescription = "Uses a lower-level paste route. Leave off unless normal paste fails."
        static let localBridgeTitle = "Foil Local Bridge"
        static let localBridgeDescription = "Pairs an iPhone with this Mac for local bridge fixtures. No production credentials are shared."
        static let pairIPhoneTitle = "Pair iPhone"
        static let approveFixtureIPhoneTitle = "Approve fixture iPhone"
        static let runMockBridgeRequestTitle = "Run mock request"
        static let revokeIPhoneTitle = "Revoke iPhone"
    }

    enum RecordingCopy {
        static let builtInMicBluetoothNotificationTitle = "Using MacBook mic"
        static let builtInMicBluetoothNotificationBody = "AirPods stay connected for listening while Foil records from your MacBook microphone."

        static func automaticBluetoothFallback(bluetoothInputName: String, fallbackInputName: String) -> String {
            "Foil uses \(fallbackInputName) for recording to help preserve playback quality with \(bluetoothInputName)."
        }

        static func bluetoothInputWarning(deviceName: String) -> String {
            "Using \(deviceName) as the microphone can reduce playback quality or volume. Connect a wired or USB microphone to preserve playback quality."
        }
    }

    private struct RecordingDevices: Equatable {
        let inputs: [AudioRecorder.AudioDevice]
        let defaultInput: AudioDeviceID?
        let output: AudioRecorder.AudioRouteDevice?

        static func read() -> Self {
            RecordingDevices(
                inputs: AudioRecorder.availableInputDevices(),
                defaultInput: AudioRecorder.defaultInputDeviceID(),
                output: AudioRecorder.defaultOutputDevice()
            )
        }
    }

    enum AgentAccessCopy {
        static func prompt(bootstrapCommand: String) -> String {
            """
            I use Foil for dictation. Its local Agent Access service lets you inspect my allowed Vocabulary, submit proposed corrections, and request changes to local correction settings. With this read-only connection, changes require my approval inside Foil. Do not treat my words to you as approval of an API request.

            Please run the command below on this Mac to read Foil's current agent instructions, then follow them to help with my Vocabulary request:

            \(bootstrapCommand)
            """
        }

        static func vocabularyStarter(bootstrapCommand: String, repositories: Bool) -> String {
            let request = repositories
                ? "Help me set up Foil Vocabulary from repositories I commonly work in. Ask me which repositories and target apps if I have not supplied them. Follow the repository_setup workflow, present a short evidence-based shortlist, and let me select the terms before submitting a batch."
                : "Help me add preferred spellings or corrections to Foil in a short conversation. Follow the quick_addition workflow, clarify only missing scope or meaningful matching ambiguity, preview the changes, and confirm their durable saved or pending status."
            return "\(request)\n\nFirst run this command on my Mac and follow Foil's live vocabulary_workflows instructions and permissions:\n\n\(bootstrapCommand)"
        }

        static func pairedPrompt(
            bootstrapCommand: String,
            token: String,
            grant: AgentAccessGrantSummary
        ) -> String {
            let apps = grant.appPaths.joined(separator: ", ")
            return """
            Foil paired you as \(grant.name) for Vocabulary edits in these exact apps: \(apps). This grant expires at \(grant.expiresAt.formatted(date: .abbreviated, time: .shortened)), or sooner if Foil closes or Agent Access is turned off. Keep the bearer token below private; do not print it in diagnostics or share it with another agent.

            Allowed capabilities: \(grant.capabilities.joined(separator: ", ")). Use the versioned mixed-batch workflow in the instructions when preferred terms are needed; a correction-only grant cannot authorize them.

            Read Foil's current instructions first:
            \(bootstrapCommand)

            For delegated Vocabulary requests, send `Authorization: Bearer \(token)` on each request. Check `/v1/access` with that header for your current scope and expiry. Ask me in chat about uncertain spoken variants, case sensitivity, and whether a multiword form should match punctuation between words. Keep punctuation matching off unless I agree. Preview the scope and examples before applying. Use `/v1/vocabulary/delegated-proposals` only for corrections in this group and `/v1/vocabulary/delegated-actions` only for policies of existing corrections in this group. Check `local_corrections_enabled` in `/v1/vocabulary`; if it is off, ask me to enable it in Foil. Poll each proposal or action status until it says applied or approved; an accepted response alone is not proof. Changes outside this grant still require review inside Foil. Never claim that a chat response grants new API permissions.
            """
        }
    }

    @Bindable var appState: AppState
    var history: TranscriptionHistory
    var usageEventStore: UsageEventStore
    var onHotkeyChanged: (() -> Void)?
    var onCopySetupReport: (() -> Void)?
    var onExportDiagnostics: (() -> Void)?
    var onStartLocalWhisperServer: ((LocalWhisperSetupModelID) -> Void)?
    var onStopLocalWhisperServer: (() -> Void)?
    var showsTabStrip: Bool
    var usesFixedFrame: Bool

    @Environment(\.openWindow) private var openWindow
    @State private var preferredTermScopeID = "global"
    @State private var preferredTermDrafts: [String: String] = [:]
    @State private var preferredTermBaselines: [String: String] = [:]
    @State private var selectedTab: Tab
    @State private var recordingDevices: RecordingDevices?
    @State private var isShowingClearHistoryConfirmation = false
    @State private var launchAtLoginManager = LaunchAtLoginManager()
    @State private var notificationsEnabled = UserDefaults.standard.bool(forKey: "notificationsEnabled")
    @State private var openAICleanupAPIKey = ""
    @State private var customCleanupAPIKey = ""
    @State private var selectedCleanupGroupID = CleanupGroup.defaultGroupID
    @State private var usageMetricsRefreshCounter = 0
    @State private var vocabularyWrittenAs = ""
    @State private var vocabularyCorrectVersion = ""
    @State private var vocabularyNote = ""
    @State private var vocabularyEditingID: UUID?
    @State private var localCorrectionPreviewInput = ""
    @State private var isShowingVocabularyApprovals = false
    @State private var pairedAgentName = "Codex"
    @State private var allowAgentPreferredTerms = false
    @State private var selectedAgentGrantGroupID = ""
    private var sparkleUpdater: SparkleUpdater { SparkleUpdater.shared }
    private let soundPreviewPlayer = SoundPlayer()

    init(
        appState: AppState,
        history: TranscriptionHistory,
        usageEventStore: UsageEventStore = UsageEventStore(),
        initialTab: Tab = .general,
        onHotkeyChanged: (() -> Void)? = nil,
        onCopySetupReport: (() -> Void)? = nil,
        onExportDiagnostics: (() -> Void)? = nil,
        onStartLocalWhisperServer: ((LocalWhisperSetupModelID) -> Void)? = nil,
        onStopLocalWhisperServer: (() -> Void)? = nil,
        showsTabStrip: Bool = true,
        usesFixedFrame: Bool = true
    ) {
        self.appState = appState
        self.history = history
        self.usageEventStore = usageEventStore
        self.onHotkeyChanged = onHotkeyChanged
        self.onCopySetupReport = onCopySetupReport
        self.onExportDiagnostics = onExportDiagnostics
        self.onStartLocalWhisperServer = onStartLocalWhisperServer
        self.onStopLocalWhisperServer = onStopLocalWhisperServer
        self.showsTabStrip = showsTabStrip
        self.usesFixedFrame = usesFixedFrame
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 14) {
            if showsTabStrip {
                settingsTabStrip
            }

            selectedSettingsPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsTabStrip {
                AppVersionFooter(accessibilityIdentifier: "settings.appVersionFooter")
            }
        }
        .accessibilityIdentifier("settings.root")
        .scenePadding()
        .frame(
            width: usesFixedFrame ? 760 : nil,
            height: usesFixedFrame ? 452 : nil
        )
        .alert("Clear History?", isPresented: $isShowingClearHistoryConfirmation) {
            Button("Clear History", role: .destructive) {
                history.clear()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all stored transcripts and any retained failed-audio retry files from this Mac.")
        }
    }

    private var settingsTabStrip: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    Label { Text(tab.title) } icon: { tab.icon }
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background {
                    if selectedTab == tab {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.18))
                    }
                }
                .foregroundStyle(selectedTab == tab ? .primary : .secondary)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityIdentifier(tab.accessibilityIdentifier)
                .accessibilityValue(selectedTab == tab ? "Selected" : "")
            }
        }
        .padding(4)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var selectedSettingsPane: some View {
        switch selectedTab {
        case .agentAccess:
            agentAccessSettings
        case .general:
            generalSettings
        case .recording:
            recordingSettings
        case .transcription:
            transcriptionSettings
        case .cleanup:
            cleanupSettings
        case .paste:
            pasteSettings
        case .privacy:
            privacySettings
        case .whatsNew:
            whatsNewSettings
        case .experimental:
            experimentalSettings
        }
    }

    private var agentAccessSettings: some View {
        Form {
            Section("Local agent service") {
                Toggle("Allow local agents to access Vocabulary", isOn: Binding(
                    get: { appState.agentAccessEnabled },
                    set: { appState.setAgentAccessEnabled($0) }
                ))
                .disabled(!appState.canStartAgentAccess)
                .accessibilityIdentifier("settings.agentAccess.toggle")

                VStack(alignment: .leading, spacing: 8) {
                    agentAccessStatus
                        .font(.headline)
                    Text(agentAccessStatusExplanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.agentAccess.statusExplanation")
                }
                .padding(.vertical, 4)

                if let message = appState.agentAccessErrorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.agentAccess.error")

                    if appState.canStartAgentAccess {
                        Button("Try again") {
                            appState.setAgentAccessEnabled(true)
                        }
                        .accessibilityIdentifier("settings.agentAccess.retry")
                    } else {
                        Text("The service is unavailable. Restart Foil after updating or repairing the app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.agentAccess.unavailableHelp")
                    }
                }
            }

            Section("Connect an agent") {
                Button("Copy prompt for local agent") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        AgentAccessCopy.prompt(bootstrapCommand: appState.agentAccessBootstrapCommand),
                        forType: .string
                    )
                }
                .disabled(appState.agentAccessBootstrapCommand.isEmpty)
                .accessibilityIdentifier("settings.agentAccess.copyCommand")

                HStack {
                    Button("Set up from repositories") { copyVocabularyStarter(repositories: true) }
                        .accessibilityIdentifier("settings.agentAccess.repositoryStarter")
                    Button("Add Vocabulary") { copyVocabularyStarter(repositories: false) }
                        .accessibilityIdentifier("settings.agentAccess.quickAddStarter")
                }
                .disabled(appState.agentAccessBootstrapCommand.isEmpty)
                Text("These buttons copy a starter for your agent. Repository discovery happens in that agent's conversation; Foil receives only the selected Vocabulary changes.")
                    .font(.caption).foregroundStyle(.secondary)

                Text("Once the service is running, paste this prompt into a local agent task and add your Vocabulary request. Running means Foil is ready to accept a connection; it does not mean an agent is connected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Agent permissions") {
                LabeledContent("Vocabulary reads", value: appState.agentAccessEnabled ? "Allowed while running" : "Off")
                Text("Pair an agent to let it edit Vocabulary only for the exact apps in a Cleanup Group. The grant lasts up to one hour, ends when Foil closes or Agent Access is turned off, and can be revoked here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Agent name", text: $pairedAgentName)
                    .accessibilityIdentifier("settings.agentAccess.agentName")
                Picker("Apps for Vocabulary edits", selection: $selectedAgentGrantGroupID) {
                    Text("Choose a Cleanup Group").tag("")
                    ForEach(pairableAgentGroups, id: \.id) { group in
                        Text(group.name).tag(group.id)
                    }
                }
                .accessibilityIdentifier("settings.agentAccess.grantGroup")
                Toggle("Allow adding preferred spellings", isOn: $allowAgentPreferredTerms)
                    .accessibilityIdentifier("settings.agentAccess.allowPreferredTerms")
                Text("Corrections and their matching policies are included. Preferred spellings require the additional permission above.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Pair agent and copy editing prompt") {
                    if let prompt = appState.pairAgentForVocabularyEdits(
                        name: pairedAgentName, groupID: selectedAgentGrantGroupID, allowPreferredTerms: allowAgentPreferredTerms
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(prompt, forType: .string)
                    }
                }
                .disabled(appState.agentAccessPresentationState != .running || selectedAgentGrantGroupID.isEmpty)
                .accessibilityIdentifier("settings.agentAccess.pairAgent")
                if pairableAgentGroups.isEmpty {
                    Text("Create a Cleanup Group with exact app paths before granting scoped edits.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(appState.agentAccessGrants) { grant in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(grant.name)
                                Text(grant.allowsPreferredTerms == true ? "Corrections and preferred spellings" : "Corrections only")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(grant.appPaths.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(grant.isRevoked ? "Inactive" : grant.expiresAt <= Date() ? "Expired" : "Expires \(grant.expiresAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !grant.isRevoked && grant.expiresAt > Date() {
                                Button("Revoke") { appState.revokeAgentAccessGrant(id: grant.id) }
                                    .accessibilityIdentifier("settings.agentAccess.revoke.\(grant.id)")
                            }
                        }
                        ForEach(Array(appState.agentAccessGrantUses.filter { $0.grantID == grant.id }.prefix(5))) { use in
                            Text(agentGrantActivityLabel(use))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let message = appState.agentAccessGrantErrorMessage {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
                Text("App routing and global changes still require a separate Foil review. Current dictation text is not available to agents.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Vocabulary approvals") {
                Button {
                    isShowingVocabularyApprovals = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "tray.full")
                        Text("Review Vocabulary changes")
                        Spacer()
                        Text("\(appState.agentAccessPendingApprovalCount) pending")
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("settings.agentAccess.reviewVocabulary")
                .accessibilityValue("\(appState.agentAccessPendingApprovalCount) pending")

                Text("Review correction proposals, Vocabulary settings, and app-scope requests in one place. Scoped edits made under a paired grant appear in the activity above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let message = appState.agentAccessBatchErrorMessage {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
                if let message = appState.agentAccessProposalInboxErrorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.agentAccess.proposalError")
                }
                if let message = appState.agentAccessActionErrorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.agentAccess.actionError")
                }
            }

            Section("Privacy") {
                Text("While enabled, local processes running as your macOS user can read allowed Vocabulary fields and submit requests for review. A process with a paired grant can edit Vocabulary in its selected app group until the grant expires or is revoked. History, transcripts, audio, credentials, provider settings, source apps, and project files are not exposed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.agentAccess.disclosure")
            }
            .sheet(isPresented: $isShowingVocabularyApprovals) {
                VocabularyApprovalInboxView(appState: appState)
                    .preferredColorScheme(.light)
            }
        }
        .formStyle(.grouped)
    }

    private func copyVocabularyStarter(repositories: Bool) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AgentAccessCopy.vocabularyStarter(
            bootstrapCommand: appState.agentAccessBootstrapCommand, repositories: repositories
        ), forType: .string)
    }

    private var pairableAgentGroups: [CleanupGroup] {
        appState.cleanupGroups.filter { group in
            guard group.isEnabled, !group.isDefault else { return false }
            let paths = group.appMatchers.compactMap(\.appPath)
            guard !paths.isEmpty else { return false }
            let verified = try? AgentAccessTargetInspection.verify(
                .init(appPaths: paths, expectedGroupID: group.id),
                requestID: "pairing-preview", groups: appState.cleanupGroups
            )
            return verified?.groupExclusiveToRequestedPaths == true
        }
    }

    private func agentGrantActivityLabel(_ use: AgentAccessGrantUse) -> String {
        let time = use.createdAt.formatted(date: .abbreviated, time: .shortened)
        if use.objectKind == "batch", let batch = appState.agentAccessBatches.first(where: { $0.id == use.objectID }) {
            let changes = batch.reviewedRequest.items.map { $0.term ?? $0.correction?.replacement ?? "" }.joined(separator: ", ")
            let scope = appState.cleanupGroups.first(where: { $0.id == batch.reviewedRequest.scope.id })?.name ?? batch.reviewedRequest.scope.id
            return "\(time) · \(batch.state.rawValue.capitalized): \(changes) · \(scope)"
        }
        if use.objectKind == "proposal",
           let proposal = appState.agentAccessProposals.first(where: { $0.id == use.objectID }) {
            let changes = proposal.corrections.map {
                "\($0.spokenForms.joined(separator: ", ")) → \($0.replacement)\($0.matchPunctuationVariants ? " (punctuation variants)" : "")"
            }
                .joined(separator: "; ")
            return "\(time) · \(proposal.state.rawValue.capitalized): \(changes)"
        }
        if let action = appState.agentAccessActions.first(where: { $0.id == use.objectID }) {
            let changes = (action.request.correctionPolicies ?? []).map { policy in
                let name = appState.vocabularyCorrections.first {
                    $0.id.uuidString.lowercased() == policy.correctionID
                }?.writtenAs ?? policy.correctionID
                let punctuation = policy.matchPunctuationVariants.map {
                    $0 ? "punctuation variants" : "exact punctuation"
                } ?? "punctuation unchanged"
                return "\(name): \(policy.enabled ? "on" : "off"), \(policy.caseSensitive ? "exact case" : "any case"), \(punctuation)"
            }.joined(separator: "; ")
            return "\(time) · \(action.state.rawValue.capitalized): \(changes)"
        }
        return "\(time) · \(use.objectKind.capitalized) submitted"
    }

    @ViewBuilder
    private var agentAccessStatus: some View {
        switch appState.agentAccessPresentationState {
        case .off:
            Label("Off", systemImage: "circle.slash")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.agentAccess.status")
                .accessibilityValue("off")
        case .starting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("Starting local service…")
                    .accessibilityIdentifier("settings.agentAccess.status")
                    .accessibilityValue("starting")
            }
        case .running:
            Label("Running", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityIdentifier("settings.agentAccess.status")
                .accessibilityValue("running")
        case .error:
            Label("Could not start", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityIdentifier("settings.agentAccess.status")
                .accessibilityValue("error")
        }
    }

    private var agentAccessStatusExplanation: String {
        switch appState.agentAccessPresentationState {
        case .off:
            "Local agents cannot access Vocabulary. Turn on access when you want to connect."
        case .starting:
            "Opening a local service for agents running as your macOS user."
        case .running:
            "The local service is ready for agents on this Mac."
        case .error:
            appState.canStartAgentAccess
                ? "Access was turned off because the service could not start. Resolve the error, then try again."
                : "Access was turned off because Foil could not load the service. Restart after updating or repairing the app."
        }
    }

    private var generalSettings: some View {
        Form {
            Section("About") {
                HStack {
                    Text("Version")
                    Spacer()
                    Text(AppBrand.succinctVersionDisplay)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("settings.general.versionRow")
            }

            Toggle("Launch at Login", isOn: Binding(
                get: { launchAtLoginManager.isEnabled },
                set: { launchAtLoginManager.setEnabled($0) }
            ))
            .accessibilityIdentifier("settings.launchAtLoginToggle")
            Toggle("Show Notifications", isOn: $notificationsEnabled)
                .accessibilityIdentifier("settings.notificationsToggle")
                .onChange(of: notificationsEnabled) { _, enabled in
                    UserDefaults.standard.set(enabled, forKey: "notificationsEnabled")
                    if enabled {
                        Task {
                            let granted = await NotificationManager.shared.requestAuthorization()
                            if !granted {
                                notificationsEnabled = false
                                UserDefaults.standard.set(false, forKey: "notificationsEnabled")
                            }
                        }
                    }
                }
            Toggle("Sound effects", isOn: $appState.soundEffectsEnabled)
                .accessibilityIdentifier("settings.soundEffectsToggle")
            Toggle("Show detailed recording status", isOn: $appState.showFloatingStatus)
                .accessibilityIdentifier("settings.floatingStatusToggle")
            Toggle("Show indicator while idle", isOn: $appState.showIdleIndicator)
                .accessibilityIdentifier("settings.idleIndicatorToggle")
            Text("A recording indicator appears while you speak and while your transcript is processed. Errors and manual-paste instructions remain visible until dismissed.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Section("Updates") {
                Toggle("Automatically check for updates", isOn: Binding(
                    get: { sparkleUpdater.automaticallyChecksForUpdates },
                    set: { sparkleUpdater.automaticallyChecksForUpdates = $0 }
                ))

                checkForUpdatesButton(accessibilityIdentifier: "settings.general.checkForUpdatesButton")
            }
        }
        .formStyle(.grouped)
    }

    private var recordingSettings: some View {
        let routes = recordingDevices ?? .read()
        let devices = routes.inputs
        let input = AudioRecorder.inputPreparationDecision(
            selectedUID: appState.selectedInputDeviceUID,
            devices: devices,
            defaultInputDeviceID: routes.defaultInput
        )
        let output = routes.output
        let selectedUID = appState.selectedInputDeviceUID
        let selectedDevice = devices.first { $0.uid == selectedUID }
        let missingSelection = selectedUID != nil && selectedDevice == nil
        let protectedSelection = input.reason == .avoidBluetoothSelection
        let selectableDevices = AudioRecorder.selectableInputDevices(from: devices)
        let bluetoothInput = protectedSelection ? selectedDevice : input.defaultDevice

        return Form {
            Picker("Hotkey", selection: $appState.hotkeyChoice) {
                ForEach(HotkeyMonitor.HotkeyChoice.allCases, id: \.self) { choice in
                    Text(choice.label).tag(choice)
                }
            }
            .accessibilityIdentifier("settings.hotkeyPicker")
            .onChange(of: appState.hotkeyChoice) { _, _ in onHotkeyChanged?() }

            if appState.hotkeyChoice == .custom {
                KeyRecorderView(
                    keyCode: $appState.customHotkeyKeyCode,
                    modifiers: $appState.customHotkeyModifiers,
                    label: $appState.customHotkeyLabel
                )
                .onChange(of: appState.customHotkeyKeyCode) { _, _ in onHotkeyChanged?() }
            }

            Picker("Mode", selection: $appState.recordingMode) {
                Text("Hold to record").tag(HotkeyMonitor.RecordingMode.hold)
                Text("Toggle").tag(HotkeyMonitor.RecordingMode.toggle)
            }
            .accessibilityIdentifier("settings.recordingModePicker")
            .onChange(of: appState.recordingMode) { _, _ in onHotkeyChanged?() }

            Section("Recording Sounds") {
                soundCuePicker(
                    title: "Start",
                    selection: $appState.recordingStartSoundCue,
                    previewHelp: "Preview start sound",
                    pickerIdentifier: "settings.recordingStartSoundPicker",
                    previewIdentifier: "settings.recordingStartSoundPreviewButton"
                )

                soundCuePicker(
                    title: "End",
                    selection: $appState.recordingEndSoundCue,
                    previewHelp: "Preview end sound",
                    pickerIdentifier: "settings.recordingEndSoundPicker",
                    previewIdentifier: "settings.recordingEndSoundPreviewButton"
                )
            }

            Picker("Audio format", selection: $appState.selectedAudioFormat) {
                Text("M4A").tag(AudioFormat.m4a)
                Text("WAV").tag(AudioFormat.wav)
                Text("FLAC").tag(AudioFormat.flac)
            }

            Picker("Input Device", selection: $appState.selectedInputDeviceUID) {
                Text("Automatic").tag(nil as String?)
                if missingSelection, let selectedUID {
                    Text("Unavailable microphone").tag(Optional(selectedUID))
                }
                if protectedSelection, let selectedDevice {
                    Text("\(selectedDevice.name) (saved choice)").tag(Optional(selectedDevice.uid))
                        .disabled(true)
                }
                ForEach(selectableDevices) { device in
                    Text(device.name).tag(Optional(device.uid))
                }
            }
            .accessibilityIdentifier("settings.inputDevicePicker")
            .disabled(appState.isSetupCheckRunning)

            if let device = input.effectiveDevice {
                LabeledContent("Microphone for next recording", value: device.name)
                    .accessibilityIdentifier("settings.effectiveRecordingInput")
            }
            if let output {
                LabeledContent("System playback", value: output.name)
                    .accessibilityIdentifier("settings.recordingPlaybackOutput")
            }

            if devices.isEmpty {
                Label {
                    Text("No microphone detected. Connect an input device, then reopen Recording settings or run Test Setup.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("settings.noMicrophoneDetected")
            } else if missingSelection {
                Label {
                    Text("The previously selected microphone is unavailable. Foil will use a safe available input for recording when possible.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("settings.selectedInputUnavailable")
            }

            if (input.reason == .avoidBluetoothDefault || protectedSelection),
               let fallbackDevice = input.effectiveDevice, let bluetoothInput {
                Label {
                    Text(RecordingCopy.automaticBluetoothFallback(
                        bluetoothInputName: bluetoothInput.name,
                        fallbackInputName: fallbackDevice.name
                    ))
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.automaticBluetoothFallback")
            } else if let inputDevice = input.effectiveDevice, inputDevice.transport.isBluetooth {
                Label {
                    Text(RecordingCopy.bluetoothInputWarning(deviceName: inputDevice.name))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("settings.bluetoothInputWarning")
            }

            if let failure = appState.recordingInputFailure {
                Text(failure.message)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("settings.recordingInputFailure")
                if failure.builtInMicrophone != nil {
                    Button("Use Mac Microphone") { appState.useBuiltInMicrophoneAfterFailure() }
                        .disabled(appState.isSetupCheckRunning)
                        .accessibilityIdentifier("settings.useMacMicrophone")
                }
            }

            Section("Other Audio") {
                Toggle("Pause supported browser media while recording", isOn: $appState.pauseBrowserMediaWhileRecording)
                    .accessibilityIdentifier("settings.pauseBrowserMediaToggle")
                Text("Off by default. When enabled, Foil attempts to pause playing Chrome and Chromium tabs while recording. Other apps and system audio are not controlled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                let updated = RecordingDevices.read()
                if updated != recordingDevices { recordingDevices = updated }
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
            }
        }
    }

    private func soundCuePicker(
        title: String,
        selection: Binding<RecordingSoundCue>,
        previewHelp: String,
        pickerIdentifier: String,
        previewIdentifier: String
    ) -> some View {
        HStack {
            Picker(title, selection: selection) {
                ForEach(RecordingSoundCue.allCases) { cue in
                    Text(cue.displayName).tag(cue)
                }
            }
            .accessibilityIdentifier(pickerIdentifier)

            Spacer()

            Button {
                soundPreviewPlayer.preview(selection.wrappedValue)
            } label: {
                Label("Preview", systemImage: "play.fill")
            }
            .help(previewHelp)
            .accessibilityIdentifier(previewIdentifier)
        }
    }

    private var transcriptionSettings: some View {
        Form {
            Picker("Transcription", selection: effectiveModeBinding) {
                ForEach(AppState.EffectiveTranscriptionMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .accessibilityIdentifier("settings.transcriptionProviderPicker")

            Text(providerPrivacySummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.providerPrivacySummary")

            if appState.effectiveTranscriptionMode == .managedLocal {
                Section("Managed local service") {
                    LabeledContent("App build") {
                        Text(AppBrand.versionDisplay)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    ManagedLocalSetupView(appState: appState)
                }
            } else if appState.effectiveTranscriptionMode == .externalLocal {
                Section("Local Server") {
                    LabeledContent("App build") {
                        Text(AppBrand.versionDisplay)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("settings.localWhisperBuildIdentity")
                    }
                    providerConnectionTestRow
                    Text(providerConnectionHelp)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.providerConnectionHelp")
                }
            } else {
                Section("Credentials") {
                    HStack {
                        Text("\(appState.selectedTranscriptionProvider.displayName) API key")
                        Spacer()
                        Label(apiKeyStatusLabel, systemImage: apiKeyStatusImage)
                            .foregroundStyle(apiKeyStatusColor)
                        Button("Change...") {
                            openWindow(id: "api-key-setup")
                        }
                        .accessibilityIdentifier("settings.changeApiKeyButton")
                    }

                    if let url = appState.selectedTranscriptionProviderID.apiKeysURL,
                       let title = appState.selectedTranscriptionProviderID.apiKeysLinkTitle {
                        Link(title, destination: url)
                            .font(.caption)
                            .accessibilityIdentifier("settings.providerApiKeysLink")
                    }

                    if appState.selectedTranscriptionProvider.id == .openAICompatible {
                        providerConnectionTestRow
                        Text(providerConnectionHelp)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("settings.providerConnectionHelp")
                    }
                }
            }

            Section("Model") {
                if appState.effectiveTranscriptionMode == .managedLocal {
                    Text("Foil manages the verified model and local service above. Speech language remains available for transcription hints; changing it does not silently switch models.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if appState.selectedTranscriptionProviderPresetID == .groq {
                    Picker("Whisper model", selection: $appState.selectedModel) {
                        Text("Large V3 Turbo").tag("whisper-large-v3-turbo")
                        Text("Large V3").tag("whisper-large-v3")
                    }
                } else if appState.selectedTranscriptionProviderPresetID == .openAIWhisper {
                    LabeledContent("Base URL", value: "https://api.openai.com/v1")
                    LabeledContent("Model", value: "whisper-1")
                    Text("Audio is sent to OpenAI's cloud transcription endpoint using your OpenAI API key.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.openAIProviderHelp")
                } else if appState.effectiveTranscriptionMode == .externalLocal {
                    LabeledContent("Base URL", value: "http://127.0.0.1:8080/v1")
                    LabeledContent("Model", value: "whisper-1")
                    Text("Advanced external mode: install whisper.cpp, download a model, then start whisper-server on 127.0.0.1:8080 with --inference-path /v1/audio/transcriptions. Foil cannot verify which model this server loaded.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.localProviderHelp")
                    localWhisperSetupHelper
                } else {
                    TextField("Base URL", text: $appState.customTranscriptionBaseURL)
                        .accessibilityIdentifier("settings.customTranscriptionBaseURL")
                    TextField("Model", text: $appState.customTranscriptionModel)
                        .accessibilityIdentifier("settings.customTranscriptionModel")
                    Text("API key is optional for custom OpenAI-compatible transcription servers.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings.customProviderHelp")
                }

                Picker("Speech language", selection: $appState.selectedLanguage) {
                    ForEach(Language.allCases, id: \.self) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
            }

        }
        .formStyle(.grouped)
    }

    private var cleanupSettings: some View {
        HStack(alignment: .top, spacing: 14) {
            cleanupGroupList

            Divider()

            ScrollView {
                cleanupGroupDetail
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 4)
            }
        }
        .accessibilityIdentifier("settings.cleanupGroups.root")
        .onAppear {
            ensureSelectedCleanupGroupExists()
        }
        .onChange(of: appState.cleanupGroups.map(\.id)) { _, _ in
            ensureSelectedCleanupGroupExists()
        }
    }

    private var cleanupGroupList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Groups")
                    .font(.headline)
                Spacer()
                Button {
                    let group = appState.createCleanupGroup(named: uniqueCleanupGroupName())
                    selectedCleanupGroupID = group.id
                } label: {
                    Image(systemName: "plus")
                }
                .help("Add cleanup group")
                .accessibilityLabel("Add cleanup group")
                .accessibilityIdentifier("settings.cleanupGroups.addGroupButton")
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(appState.cleanupGroups) { group in
                    Button {
                        selectedCleanupGroupID = group.id
                    } label: {
                        cleanupGroupListRow(group)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.cleanupGroups.groupRow.\(group.id)")
                }
            }

            HStack(spacing: 8) {
                Button {
                    moveSelectedCleanupGroup(delta: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(!canMoveSelectedCleanupGroup(delta: -1))
                .help("Move group up")
                .accessibilityLabel("Move group up")
                .accessibilityIdentifier("settings.cleanupGroups.moveUpButton")

                Button {
                    moveSelectedCleanupGroup(delta: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(!canMoveSelectedCleanupGroup(delta: 1))
                .help("Move group down")
                .accessibilityLabel("Move group down")
                .accessibilityIdentifier("settings.cleanupGroups.moveDownButton")

                Spacer()

                Button(role: .destructive) {
                    guard appState.deleteCleanupGroup(id: selectedCleanupGroupID) else { return }
                    selectedCleanupGroupID = CleanupGroup.defaultGroupID
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(selectedCleanupGroup.isDefault)
                .help("Delete cleanup group")
                .accessibilityLabel("Delete cleanup group")
                .accessibilityIdentifier("settings.cleanupGroups.deleteGroupButton")
            }
            .buttonStyle(.borderless)

            Text("Default handles apps that are not assigned to another group.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 218, alignment: .topLeading)
    }

    private func cleanupGroupListRow(_ group: CleanupGroup) -> some View {
        HStack(spacing: 8) {
            Image(systemName: group.isDefault ? "tray" : "rectangle.stack")
                .foregroundStyle(group.id == selectedCleanupGroupID ? Color.accentColor : Color.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.callout.weight(group.id == selectedCleanupGroupID ? .semibold : .regular))
                    .lineLimit(1)
                Text(cleanupGroupSummary(group))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background {
            if group.id == selectedCleanupGroupID {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
            }
        }
    }

    private var cleanupGroupDetail: some View {
        // Keep this container unlabelled. On macOS 27 SwiftUI otherwise replaces
        // descendant accessibility identifiers with the container identifier.
        VStack(alignment: .leading, spacing: 14) {
            cleanupGroupHeader(selectedCleanupGroup)

            Divider()

            cleanupGroupProcessingSettings(selectedCleanupGroup)

            if selectedCleanupGroup.processingMode.usesCleanupProvider {
                cleanupGroupProviderSettings(selectedCleanupGroup)
                cleanupGroupPromptSettings(selectedCleanupGroup)
            }

            cleanupGroupAppMembership(selectedCleanupGroup)

            Divider()

            vocabularySettings(isCleanupEnabled: selectedCleanupGroup.processingMode.usesCleanupProvider)
        }
    }

    private func cleanupGroupHeader(_ group: CleanupGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if group.isDefault {
                LabeledContent("Name", value: group.name)
                    .accessibilityIdentifier("settings.cleanupGroups.defaultName")
            } else {
                TextField("Group name", text: cleanupGroupNameBinding(group.id))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settings.cleanupGroups.nameField")
            }

            Toggle("Enabled", isOn: cleanupGroupEnabledBinding(group.id))
                .disabled(group.isDefault)
                .accessibilityIdentifier("settings.cleanupGroups.enabledToggle")

            Text(group.isDefault ? "Applies when the recording app is not assigned to another group." : "Applies when one of this group's apps is the recording target.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func cleanupGroupProcessingSettings(_ group: CleanupGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cleanup")
                .font(.headline)
            Picker("Mode", selection: cleanupGroupModeBinding(group.id)) {
                ForEach(TranscriptProcessingMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .accessibilityIdentifier("settings.cleanupGroups.modePicker")

            Text(group.processingMode.activeModeDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.cleanupGroups.modeDescription")
        }
    }

    @ViewBuilder
    private func cleanupGroupProviderSettings(_ group: CleanupGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Provider")
                .font(.headline)
            Picker("Cleanup provider", selection: cleanupGroupProviderBinding(group.id)) {
                ForEach(availableCleanupProviderIDs) { providerID in
                    Text(providerID.displayName).tag(providerID)
                }
            }
            .accessibilityIdentifier("settings.cleanupGroups.providerPicker")

            switch group.cleanupProviderID {
            case .groq:
                Picker("Model", selection: cleanupGroupModelBinding(group.id)) {
                    Text("Llama 3.1 8B Instant").tag("llama-3.1-8b-instant")
                    Text("Llama 3.3 70B Versatile").tag("llama-3.3-70b-versatile")
                }
                .accessibilityIdentifier("settings.cleanupGroups.groqModelPicker")
                providerApiKeysLink(for: .groq, identifier: "settings.cleanupGroups.groqApiKeysLink")
            case .openAI:
                Picker("Model", selection: cleanupGroupModelBinding(group.id)) {
                    Text("GPT-5.4 mini").tag("gpt-5.4-mini")
                    Text("GPT-5.4").tag("gpt-5.4")
                    Text("GPT-5.5").tag("gpt-5.5")
                }
                .accessibilityIdentifier("settings.cleanupGroups.openAIModelPicker")
                cleanupOpenAIKeySettings
                providerApiKeysLink(for: .openAI, identifier: "settings.cleanupGroups.openAIApiKeysLink")
            case .customOpenAICompatibleChat:
                TextField("Chat base URL", text: cleanupGroupBaseURLBinding(group.id))
                    .accessibilityIdentifier("settings.cleanupGroups.customBaseURLField")
                TextField("Chat model", text: cleanupGroupModelBinding(group.id))
                    .accessibilityIdentifier("settings.cleanupGroups.customModelField")
                cleanupCustomKeySettings
            case .none:
                Text("This group will paste raw transcripts until a cleanup provider is selected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.cleanupGroups.noProviderHelp")
            }
        }
    }

    @ViewBuilder
    private func providerApiKeysLink(for providerID: TranscriptionProviderID, identifier: String) -> some View {
        if let url = providerID.apiKeysURL, let title = providerID.apiKeysLinkTitle {
            Link(title, destination: url)
                .font(.caption)
                .accessibilityIdentifier(identifier)
        }
    }

    private func cleanupGroupPromptSettings(_ group: CleanupGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Prompt")
                    .font(.headline)
                Spacer()
                Button("Reset") {
                    appState.updateCleanupGroup(id: group.id) { updatedGroup in
                        updatedGroup.customPrompt = nil
                    }
                }
                .accessibilityIdentifier("settings.cleanupGroups.resetPromptButton")
            }

            TextEditor(text: cleanupGroupPromptBinding(group.id))
                .font(.body)
                .frame(minHeight: 92)
                .accessibilityIdentifier("settings.cleanupGroups.promptEditor")
        }
    }

    private func cleanupGroupAppMembership(_ group: CleanupGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Apps")
                    .font(.headline)
                Spacer()
                Button {
                    chooseAppForCleanupGroup(group.id)
                } label: {
                    Label("Choose .app...", systemImage: "folder")
                }
                .accessibilityIdentifier("settings.cleanupGroups.chooseAppButton")
            }

            if group.isDefault {
                Text("Unassigned apps use this group automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.cleanupGroups.defaultAppsHelp")
                if !group.appMatchers.isEmpty {
                    cleanupGroupAssignedApps(group)
                }
            } else {
                cleanupGroupAssignedApps(group)
                recentAppsPicker(group)
                runningAppsPicker(group)
            }
        }
    }

    @ViewBuilder
    private func cleanupGroupAssignedApps(_ group: CleanupGroup) -> some View {
        if group.appMatchers.isEmpty {
            Text("No apps assigned.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.cleanupGroups.emptyApps")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.appMatchers) { matcher in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(matcher.displayName)
                                .font(.callout)
                                .lineLimit(1)
                            Text(appMatcherDetail(matcher))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            if let membershipKey = matcher.membershipKey {
                                appState.removeAppMatcher(membershipKey: membershipKey, fromCleanupGroupID: group.id)
                            }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(matcher.displayName)")
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("settings.cleanupGroups.assignedAppRow")
                }
            }
        }
    }

    private func recentAppsPicker(_ group: CleanupGroup) -> some View {
        return VStack(alignment: .leading, spacing: 6) {
            Text("Recently used apps")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if recentAppCandidates.isEmpty {
                Text("No recent apps yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.cleanupGroups.emptyRecentApps")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(recentAppCandidates.prefix(12)) { candidate in
                            cleanupAppCandidateRow(
                                candidate,
                                group: group,
                                addButtonIdentifier: "settings.cleanupGroups.recentAppAddButton.\(candidate.id)"
                            )
                        }
                    }
                }
                .frame(maxHeight: 126)
            }
        }
        .accessibilityIdentifier("settings.cleanupGroups.recentApps")
    }

    private func runningAppsPicker(_ group: CleanupGroup) -> some View {
        let recentCandidateIDs = Set(recentAppCandidates.map(\.id))
        let candidates = runningAppCandidates.filter { !recentCandidateIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: 6) {
            Text("Other running apps")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if candidates.isEmpty {
                Text("No other running apps available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(candidates.prefix(12)) { candidate in
                            cleanupAppCandidateRow(
                                candidate,
                                group: group,
                                addButtonIdentifier: "settings.cleanupGroups.runningAppAddButton.\(candidate.id)"
                            )
                        }
                    }
                }
                .frame(maxHeight: 126)
            }
        }
        .accessibilityIdentifier("settings.cleanupGroups.runningApps")
    }

    private func cleanupAppCandidateRow(
        _ candidate: CleanupAppCandidate,
        group: CleanupGroup,
        addButtonIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.displayName)
                    .font(.callout)
                    .lineLimit(1)
                Text(candidate.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("Add") {
                appState.addAppMatcher(candidate.matcher, toCleanupGroupID: group.id)
            }
            .disabled(group.appMatchers.contains { $0.membershipKey == candidate.matcher.membershipKey })
            .accessibilityIdentifier(addButtonIdentifier)
        }
    }

    private var cleanupOpenAIKeySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("OpenAI API key", text: $openAICleanupAPIKey)
                .accessibilityIdentifier("settings.cleanupGroups.openAIAPIKey")
            HStack {
                Button("Save OpenAI key") {
                    saveOpenAICleanupAPIKey()
                }
                .disabled(openAICleanupAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("settings.cleanupGroups.saveOpenAIAPIKeyButton")

                Button("Delete OpenAI key") {
                    KeychainHelper.delete(for: .openAI)
                    openAICleanupAPIKey = ""
                }
                .accessibilityIdentifier("settings.cleanupGroups.deleteOpenAIAPIKeyButton")
            }
        }
    }

    private var cleanupCustomKeySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("Optional cleanup API key", text: $customCleanupAPIKey)
                .accessibilityIdentifier("settings.cleanupGroups.customAPIKey")
            HStack {
                Button("Save cleanup key") {
                    saveCustomCleanupAPIKey()
                }
                .disabled(customCleanupAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("settings.cleanupGroups.saveCustomAPIKeyButton")

                Button("Delete cleanup key") {
                    KeychainHelper.deleteCleanupApiKey(for: .customOpenAICompatibleChat)
                    customCleanupAPIKey = ""
                }
                .accessibilityIdentifier("settings.cleanupGroups.deleteCustomAPIKeyButton")
            }
        }
    }

    private var availableCleanupProviderIDs: [TranscriptCleanupProviderID] {
        [.groq, .openAI, .none, .customOpenAICompatibleChat]
    }

    private var selectedCleanupGroup: CleanupGroup {
        appState.cleanupGroups.first { $0.id == selectedCleanupGroupID }
            ?? appState.defaultCleanupGroup
    }

    private func ensureSelectedCleanupGroupExists() {
        guard !appState.cleanupGroups.contains(where: { $0.id == selectedCleanupGroupID }) else { return }
        selectedCleanupGroupID = appState.defaultCleanupGroup.id
    }

    private func uniqueCleanupGroupName() -> String {
        let baseName = "New group"
        let existingNames = Set(appState.cleanupGroups.map { $0.name.lowercased() })
        guard existingNames.contains(baseName.lowercased()) else { return baseName }
        var suffix = 2
        while existingNames.contains("\(baseName) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(baseName) \(suffix)"
    }

    private func cleanupGroupSummary(_ group: CleanupGroup) -> String {
        let mode = group.processingMode == .raw ? "Raw" : group.cleanupProviderID.displayName
        let appCount = group.isDefault ? "unassigned apps" : "\(group.appMatchers.count) apps"
        return "\(mode) · \(appCount)"
    }

    private func cleanupGroupNameBinding(_ groupID: String) -> Binding<String> {
        Binding(
            get: { appState.cleanupGroups.first { $0.id == groupID }?.name ?? "" },
            set: { name in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.name = name
                }
            }
        )
    }

    private func cleanupGroupEnabledBinding(_ groupID: String) -> Binding<Bool> {
        Binding(
            get: { appState.cleanupGroups.first { $0.id == groupID }?.isEnabled ?? true },
            set: { isEnabled in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.isEnabled = group.isDefault ? true : isEnabled
                }
            }
        )
    }

    private func cleanupGroupModeBinding(_ groupID: String) -> Binding<TranscriptProcessingMode> {
        Binding(
            get: { appState.cleanupGroups.first { $0.id == groupID }?.processingMode ?? .raw },
            set: { mode in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.processingMode = mode.normalizedActiveMode
                    if group.processingMode.usesCleanupProvider, group.cleanupProviderID == .none {
                        group.cleanupProviderID = .groq
                        group.cleanupModel = appState.defaultCleanupModel(for: .groq)
                    }
                }
            }
        )
    }

    private func cleanupGroupProviderBinding(_ groupID: String) -> Binding<TranscriptCleanupProviderID> {
        Binding(
            get: { appState.cleanupGroups.first { $0.id == groupID }?.cleanupProviderID ?? .groq },
            set: { providerID in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.cleanupProviderID = providerID
                    group.cleanupModel = appState.defaultCleanupModel(for: providerID)
                    group.customCleanupBaseURL = providerID == .customOpenAICompatibleChat
                        ? group.customCleanupBaseURL ?? appState.customTranscriptCleanupBaseURL
                        : nil
                }
            }
        )
    }

    private func cleanupGroupModelBinding(_ groupID: String) -> Binding<String> {
        Binding(
            get: { appState.cleanupGroups.first { $0.id == groupID }?.cleanupModel ?? "" },
            set: { model in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.cleanupModel = model
                }
            }
        )
    }

    private func cleanupGroupBaseURLBinding(_ groupID: String) -> Binding<String> {
        Binding(
            get: { appState.cleanupGroups.first { $0.id == groupID }?.customCleanupBaseURL ?? "" },
            set: { baseURL in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.customCleanupBaseURL = baseURL
                }
            }
        )
    }

    private func cleanupGroupPromptBinding(_ groupID: String) -> Binding<String> {
        Binding(
            get: {
                let group = appState.cleanupGroups.first { $0.id == groupID }
                let trimmedPrompt = group?.customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmedPrompt.isEmpty ? TranscriptProcessingMode.cleanUp.defaultPrompt : trimmedPrompt
            },
            set: { prompt in
                appState.updateCleanupGroup(id: groupID) { group in
                    group.customPrompt = prompt
                }
            }
        )
    }

    private func canMoveSelectedCleanupGroup(delta: Int) -> Bool {
        guard !selectedCleanupGroup.isDefault else { return false }
        let nonDefaultIDs = appState.cleanupGroups
            .filter { !$0.isDefault }
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.id)
        guard let index = nonDefaultIDs.firstIndex(of: selectedCleanupGroupID) else { return false }
        return nonDefaultIDs.indices.contains(index + delta)
    }

    private func moveSelectedCleanupGroup(delta: Int) {
        guard !selectedCleanupGroup.isDefault else { return }
        let nonDefaultIDs = appState.cleanupGroups
            .filter { !$0.isDefault }
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.id)
        guard let index = nonDefaultIDs.firstIndex(of: selectedCleanupGroupID) else { return }
        appState.moveCleanupGroup(id: selectedCleanupGroupID, toNonDefaultIndex: index + delta)
    }

    private var runningAppCandidates: [CleanupAppCandidate] {
        var candidates: [CleanupAppCandidate] = []
        var seenKeys: Set<String> = []
        for application in NSWorkspace.shared.runningApplications where application.activationPolicy == .regular {
            guard let candidate = CleanupAppCandidate(application: application),
                  RunningAppCandidatePolicy.allows(candidate.matcher),
                  seenKeys.insert(candidate.id).inserted else {
                continue
            }
            candidates.append(candidate)
        }
        return candidates.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    private var recentAppCandidates: [CleanupAppCandidate] {
        var candidates: [CleanupAppCandidate] = []
        var seenKeys: Set<String> = []
        for topApp in usageEventStore.topApps(limit: 24) {
            guard let candidate = CleanupAppCandidate(topApp: topApp),
                  seenKeys.insert(candidate.id).inserted else {
                continue
            }
            candidates.append(candidate)
        }
        return candidates
    }

    private func chooseAppForCleanupGroup(_ groupID: String) {
        let panel = NSOpenPanel()
        panel.title = "Choose app"
        panel.prompt = "Add"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        let displayName = appDisplayName(for: appURL)
        let matcher = CleanupAppMatcher(
            displayName: displayName,
            bundleIdentifier: Bundle(url: appURL)?.bundleIdentifier,
            appPath: appURL.path
        )
        appState.addAppMatcher(matcher, toCleanupGroupID: groupID)
    }

    private func appDisplayName(for appURL: URL) -> String {
        let bundle = Bundle(url: appURL)
        let displayName = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let bundleName = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
        let fileName = appURL.deletingPathExtension().lastPathComponent
        return [displayName, bundleName, fileName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "Selected app"
    }

    private func appMatcherDetail(_ matcher: CleanupAppMatcher) -> String {
        [matcher.bundleIdentifier, matcher.appPath]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private func vocabularySettings(isCleanupEnabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("Vocabulary")
                    .font(.headline)
                    .accessibilityIdentifier("settings.vocabularySection")
                Text(vocabularyHelpText(isCleanupEnabled: isCleanupEnabled))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.vocabularyHelp")
            }

            Toggle("Apply local corrections on this Mac", isOn: localCorrectionsEnabledBinding)
                .accessibilityIdentifier("settings.localCorrectionsEnabled")
            Text("Runs phrase replacements before Cleanup. Match punctuation between words is optional for each multiword correction. Group rules override a global rule for the same phrase; a longer distinct phrase still wins. Use Exceptions to leave a global phrase unchanged in selected groups. Backtick code and http://, https://, or www. links are left alone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.localCorrectionsHelp")
            if let error = appState.localCorrectionPersistenceError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.localCorrectionsError")
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("Foil wrote", text: $vocabularyWrittenAs)
                        .accessibilityIdentifier("settings.vocabularyCorrectionWrittenAs")
                    TextField("Use this instead", text: $vocabularyCorrectVersion)
                        .accessibilityIdentifier("settings.vocabularyCorrectionCorrectVersion")
                }

                TextField("Optional note", text: $vocabularyNote)
                    .accessibilityIdentifier("settings.vocabularyCorrectionNote")

                HStack {
                    Button {
                        let saved: VocabularyCorrection?
                        if let vocabularyEditingID {
                            saved = appState.updateVocabularyCorrection(
                                id: vocabularyEditingID,
                                writtenAs: vocabularyWrittenAs,
                                correctVersion: vocabularyCorrectVersion,
                                note: vocabularyNote
                            )
                        } else {
                            saved = appState.addVocabularyCorrection(
                                writtenAs: vocabularyWrittenAs,
                                correctVersion: vocabularyCorrectVersion,
                                note: vocabularyNote
                            )
                        }
                        guard saved != nil else { return }
                        clearVocabularyCorrectionForm()
                    } label: {
                        Label(
                            vocabularyEditingID == nil ? "Add correction" : "Save correction",
                            systemImage: vocabularyEditingID == nil ? "plus" : "checkmark"
                        )
                    }
                    .accessibilityIdentifier(
                        vocabularyEditingID == nil
                            ? "settings.addVocabularyCorrectionButton"
                            : "settings.saveVocabularyCorrectionButton"
                    )
                    .disabled(
                        vocabularyWrittenAs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        vocabularyCorrectVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    if vocabularyEditingID != nil {
                        Button("Cancel") {
                            clearVocabularyCorrectionForm()
                        }
                        .accessibilityIdentifier("settings.cancelVocabularyCorrectionEditButton")
                    }
                }
            }

            if appState.vocabularyCorrections.isEmpty {
                Text("No corrections yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.vocabularyCorrectionsEmpty")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(appState.vocabularyCorrections) { correction in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(correction.writtenAs) -> \(correction.correctVersion)")
                                        .font(.callout)
                                        .lineLimit(2)
                                    if let note = correction.note, !note.isEmpty {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    let excludedGroups = suppressedGroupNames(for: correction)
                                    if !excludedGroups.isEmpty {
                                        Text("Off in: \(excludedGroups.joined(separator: ", "))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    vocabularyEditingID = correction.id
                                    vocabularyWrittenAs = correction.writtenAs
                                    vocabularyCorrectVersion = correction.correctVersion
                                    vocabularyNote = correction.note ?? ""
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Edit vocabulary correction")
                                .accessibilityIdentifier("settings.editVocabularyCorrectionButton")

                                Button(role: .destructive) {
                                    if appState.deleteVocabularyCorrection(id: correction.id),
                                       vocabularyEditingID == correction.id {
                                        clearVocabularyCorrectionForm()
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Delete vocabulary correction")
                                .accessibilityIdentifier("settings.deleteVocabularyCorrectionButton")
                            }

                            HStack(spacing: 8) {
                                Picker("Local scope", selection: localCorrectionScopeBinding(correction)) {
                                    Text("Off").tag("__off__")
                                    Text("Everywhere").tag("__global__")
                                    ForEach(appState.cleanupGroups.filter(\.isEnabled)) { group in
                                        Text(group.isDefault ? "Unassigned apps" : group.name).tag(group.id)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 150)
                                .accessibilityLabel("Local correction scope")
                                .accessibilityIdentifier("settings.localCorrectionScope")

                                if let rule = appState.localCorrectionRule(forVocabularyCorrectionID: correction.id),
                                   rule.enabled, rule.group == nil {
                                    Menu("Exceptions") {
                                        ForEach(appState.cleanupGroups.filter(\.isEnabled)) { group in
                                            Toggle(group.isDefault ? "Unassigned apps" : group.name,
                                                   isOn: localCorrectionSuppressionBinding(correction, groupID: group.id))
                                        }
                                    }
                                    .accessibilityIdentifier("settings.localCorrectionExceptions")
                                }
                                Spacer()
                            }

                            if appState.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.enabled == true {
                                HStack(spacing: 14) {
                                    Toggle("Match case", isOn: localCorrectionCaseBinding(correction))
                                        .accessibilityIdentifier("settings.localCorrectionCaseSensitive")
                                    Toggle("Match punctuation between words", isOn: localCorrectionPunctuationBinding(correction))
                                        .disabled(!LocalCorrectionEngine.supportsPunctuationVariants(correction.writtenAs))
                                        .help("For a multiword spoken form, match spaces or punctuation between words, such as super base and super-base.")
                                        .accessibilityIdentifier("settings.localCorrectionPunctuationVariants")
                                }
                                .toggleStyle(.checkbox)
                                .font(.caption)
                                .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if appState.canUndoVocabularyCorrectionDeletion {
                Button("Undo last correction deletion") {
                    _ = appState.undoVocabularyCorrectionDeletion()
                }
                .accessibilityIdentifier("settings.undoVocabularyCorrectionDeletionButton")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Preview local corrections")
                    .font(.subheadline.weight(.medium))
                TextField("Try a transcript", text: $localCorrectionPreviewInput)
                    .accessibilityIdentifier("settings.localCorrectionPreviewInput")
                if !localCorrectionPreviewInput.isEmpty {
                    let preview = appState.previewLocalCorrections(
                        localCorrectionPreviewInput,
                        activeGroupID: selectedCleanupGroupID
                    )
                    Text(preview.text)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("settings.localCorrectionPreviewOutput")
                    Text("Revision \(appState.localCorrectionSnapshot.revision) · \(preview.replacementCount) replacement\(preview.replacementCount == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.localCorrectionPreviewSummary")
                    if preview.fallbackReason == .inputTooLarge {
                        Text("Local corrections are skipped above 64 KiB; the original text is kept intact.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("settings.localCorrectionPreviewFallback")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Preferred terms")
                Picker("Terms apply in", selection: $preferredTermScopeID) {
                    Text("Everywhere").tag("global")
                    ForEach(appState.cleanupGroups) { group in
                        Text(group.name + (group.isEnabled ? "" : " (off)")).tag(group.id)
                    }
                    ForEach(unavailableTermScopeIDs, id: \.self) { id in
                        Text("Unavailable group (\(id.prefix(8)))").tag(id)
                    }
                }
                .accessibilityIdentifier("settings.preferredTermsScope")
                TextEditor(text: Binding(
                    get: { preferredTermDrafts[preferredTermScopeID] ?? currentPreferredTermsText },
                    set: {
                        if preferredTermDrafts[preferredTermScopeID] == nil {
                            preferredTermBaselines[preferredTermScopeID] = currentPreferredTermsText
                        }
                        preferredTermDrafts[preferredTermScopeID] = $0
                    }
                ))
                    .font(.body)
                    .frame(minHeight: 72)
                    .accessibilityIdentifier("settings.preferredTermsEditor")
                HStack {
                    Button("Save terms") {
                        if appState.setPreferredTermsText(preferredTermDrafts[preferredTermScopeID] ?? currentPreferredTermsText,
                                                          scopeID: preferredTermScopeID == "global" ? nil : preferredTermScopeID,
                                                          expectedText: preferredTermBaselines[preferredTermScopeID]) {
                            preferredTermDrafts.removeValue(forKey: preferredTermScopeID)
                            preferredTermBaselines.removeValue(forKey: preferredTermScopeID)
                        }
                    }
                    .disabled(preferredTermDrafts[preferredTermScopeID] == nil || preferredTermDrafts[preferredTermScopeID] == currentPreferredTermsText)
                    .accessibilityIdentifier("settings.savePreferredTerms")
                    if preferredTermDrafts[preferredTermScopeID] != nil {
                        Button("Discard edits") {
                            preferredTermDrafts.removeValue(forKey: preferredTermScopeID)
                            preferredTermBaselines.removeValue(forKey: preferredTermScopeID)
                            _ = appState.setPreferredTermsText(currentPreferredTermsText,
                                                              scopeID: preferredTermScopeID == "global" ? nil : preferredTermScopeID)
                        }
                    }
                }
                Text("One term per line. Save after editing. Preferred terms guide Cleanup; they do not replace text in Raw mode. Global terms also apply in each enabled group.")
                    .font(.caption).foregroundStyle(.secondary)
                if let error = appState.vocabularyTermPersistenceError {
                    Text(error).font(.caption).foregroundStyle(.red)
                        .accessibilityIdentifier("settings.preferredTermsError")
                }
            }
        }
    }

    private var currentPreferredTermsText: String {
        appState.preferredTermsText(scopeID: preferredTermScopeID == "global" ? nil : preferredTermScopeID)
    }

    private var unavailableTermScopeIDs: [String] {
        let available = Set(appState.cleanupGroups.map(\.id))
        return Set(appState.vocabularyTerms.compactMap(\.scopeID)).subtracting(available).sorted()
    }

    private func vocabularyHelpText(isCleanupEnabled: Bool) -> String {
        if isCleanupEnabled {
            return "Corrections can run instantly on this Mac and also teach Cleanup what Foil wrote and what it should use instead. Preferred terms tell Cleanup which names and phrases to preserve."
        }
        return "Corrections can run instantly on this Mac in Raw mode. You can also use them as guidance when a Cleanup profile is selected."
    }

    private func clearVocabularyCorrectionForm() {
        vocabularyEditingID = nil
        vocabularyWrittenAs = ""
        vocabularyCorrectVersion = ""
        vocabularyNote = ""
    }

    private var localCorrectionsEnabledBinding: Binding<Bool> {
        Binding(
            get: { appState.localCorrectionSnapshot.isEnabled },
            set: { enabled in
                _ = try? appState.setLocalCorrectionsEnabled(enabled)
            }
        )
    }

    private func localCorrectionScopeBinding(_ correction: VocabularyCorrection) -> Binding<String> {
        Binding(
            get: {
                guard let rule = appState.localCorrectionRule(forVocabularyCorrectionID: correction.id),
                      rule.enabled else {
                    return "__off__"
                }
                guard let groupID = rule.group else { return "__global__" }
                return appState.cleanupGroups.contains { $0.id == groupID && $0.isEnabled }
                    ? groupID
                    : "__off__"
            },
            set: { scope in
                if scope == "__off__" {
                    _ = try? appState.disableVocabularyLocalCorrection(id: correction.id)
                } else {
                    _ = try? appState.setVocabularyCorrectionLocalScope(
                        id: correction.id,
                        groupID: scope == "__global__" ? nil : scope
                    )
                }
            }
        )
    }

    private func localCorrectionCaseBinding(_ correction: VocabularyCorrection) -> Binding<Bool> {
        Binding(
            get: {
                appState.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.caseSensitive ?? false
            },
            set: { caseSensitive in
                _ = try? appState.setVocabularyLocalCorrectionCaseSensitive(
                    id: correction.id,
                    caseSensitive: caseSensitive
                )
            }
        )
    }

    private func localCorrectionPunctuationBinding(_ correction: VocabularyCorrection) -> Binding<Bool> {
        Binding(
            get: {
                appState.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.matchPunctuationVariants ?? false
            },
            set: { matchPunctuationVariants in
                _ = try? appState.setVocabularyLocalCorrectionMatchPunctuationVariants(
                    id: correction.id,
                    matchPunctuationVariants: matchPunctuationVariants
                )
            }
        )
    }

    private func localCorrectionSuppressionBinding(
        _ correction: VocabularyCorrection,
        groupID: String
    ) -> Binding<Bool> {
        Binding(
            get: { appState.isVocabularyCorrectionSuppressed(id: correction.id, in: groupID) },
            set: { suppressed in
                _ = try? appState.setVocabularyCorrectionSuppressed(
                    id: correction.id, in: groupID, suppressed: suppressed
                )
            }
        )
    }

    private func suppressedGroupNames(for correction: VocabularyCorrection) -> [String] {
        appState.cleanupGroups.filter {
            $0.isEnabled && appState.isVocabularyCorrectionSuppressed(id: correction.id, in: $0.id)
        }.map { $0.isDefault ? "Unassigned apps" : $0.name }
    }

    private var selectedLocalWhisperSetupModel: LocalWhisperSetupModel {
        LocalWhisperSetupModel.option(id: appState.localWhisperSetupModelID)
    }

    private var providerPrivacySummary: String {
        switch appState.effectiveTranscriptionMode {
        case .managedLocal:
            "Audio stays on this Mac for transcription. Raw transcript is the default; if Cleanup is enabled, transcript text is sent separately to its selected cleanup provider."
        case .groq:
            "Audio is sent to Groq for transcription. Raw transcript is the default; Cleanup profile sends transcript text to the cleanup provider selected below."
        case .openAI:
            "Audio is sent to OpenAI for Whisper transcription. Raw transcript is the default; Cleanup profile sends transcript text to the cleanup provider selected below."
        case .externalLocal:
            "Audio is sent to the external server at the local address below. Foil cannot verify its loaded model. Cleanup may separately send transcript text to its selected provider."
        case .custom:
            "Audio is sent to the OpenAI-compatible endpoint you configure below. Raw transcript is the default; Cleanup profile sends transcript text to the cleanup provider selected below."
        }
    }

    private var effectiveModeBinding: Binding<AppState.EffectiveTranscriptionMode> {
        Binding(get: { appState.effectiveTranscriptionMode },
                set: { appState.selectTranscriptionMode($0) })
    }

    private var selectedLocalWhisperSetupCommands: LocalWhisperSetupCommands {
        LocalWhisperSetupCommands(model: selectedLocalWhisperSetupModel)
    }

    private var localWhisperSetupHelper: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()

            Picker("Local model", selection: $appState.localWhisperSetupModelID) {
                ForEach(LocalWhisperSetupModel.all) { option in
                    Text(option.displayName).tag(option.id)
                }
            }
            .accessibilityIdentifier("settings.localWhisperSetupModelPicker")

            Text("\(selectedLocalWhisperSetupModel.languageScope). \(selectedLocalWhisperSetupModel.diskGuidance). \(selectedLocalWhisperSetupModel.performanceGuidance)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.localWhisperSetupModelGuidance")

            Text(selectedLocalWhisperSetupCommands.modelSelectionExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.localWhisperSetupModelExplanation")

            localWhisperServerControl

            commandBlock(
                title: "Install whisper.cpp",
                command: selectedLocalWhisperSetupCommands.cloneCommand,
                identifier: "settings.localWhisperCloneCommand"
            )

            commandBlock(
                title: "Build server",
                command: selectedLocalWhisperSetupCommands.buildCommand,
                identifier: "settings.localWhisperBuildCommand"
            )

            commandBlock(
                title: "Install FFmpeg for audio conversion",
                command: selectedLocalWhisperSetupCommands.ffmpegInstallCommand,
                identifier: "settings.localWhisperFFmpegInstallCommand"
            )

            commandBlock(
                title: "Download model",
                command: selectedLocalWhisperSetupCommands.downloadCommand,
                identifier: "settings.localWhisperDownloadCommand"
            )

            commandBlock(
                title: "Start server",
                command: selectedLocalWhisperSetupCommands.startServerCommand,
                identifier: "settings.localWhisperStartServerCommand"
            )
        }
    }

    private var localWhisperServerControl: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    onStartLocalWhisperServer?(appState.localWhisperSetupModelID)
                } label: {
                    Label("Start server", systemImage: "play.fill")
                }
                .disabled(
                    appState.localWhisperServerState.isStarting
                        || canStopFoilLocalWhisperServer
                        || onStartLocalWhisperServer == nil
                )
                .accessibilityIdentifier("settings.localWhisperStartServerButton")

                if canStopFoilLocalWhisperServer {
                    Button(role: .destructive) {
                        onStopLocalWhisperServer?()
                    } label: {
                        Label("Stop server", systemImage: "stop.fill")
                    }
                    .disabled(onStopLocalWhisperServer == nil)
                    .accessibilityIdentifier("settings.localWhisperStopServerButton")
                }

                localWhisperServerStatus
            }

            Toggle("Start automatically when Foil launches", isOn: $appState.autoStartLocalWhisperServer)
                .accessibilityIdentifier("settings.localWhisperAutoStartToggle")

            Text("After the one-time install commands below, Foil runs whisper-server in the background—no Terminal window is needed for everyday use. Foil stops the server when you quit.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.localWhisperStartServerHelp")
        }
    }

    private var canStopFoilLocalWhisperServer: Bool {
        switch appState.localWhisperServerState {
        case .starting, .running:
            true
        default:
            false
        }
    }

    @ViewBuilder
    private var localWhisperServerStatus: some View {
        switch appState.localWhisperServerState {
        case .idle:
            Text("Not started from Foil")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        case .starting(let modelName):
            ProgressView("Starting \(modelName)...")
                .controlSize(.small)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        case .running(let baseURL):
            Label("Running at \(baseURL)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        case .alreadyRunning(let baseURL):
            Label("Already reachable at \(baseURL)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        case .missingBinary(let path):
            Label("Missing whisper-server at \(path)", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        case .missingModel(let path):
            Label("Missing model at \(URL(fileURLWithPath: path).lastPathComponent)", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        case .failed(let message):
            Label(message, systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityIdentifier("settings.localWhisperServerStatus")
        }
    }

    private func commandBlock(title: String, command: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption)
                    .fontWeight(.semibold)
                Spacer()
                Button("Copy") {
                    copyToPasteboard(command)
                }
                .accessibilityIdentifier("\(identifier).copyButton")
            }

            Text(command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
            // Text already exposes `command` as its accessibility label. Applying
            // the same explicit label recurses in macOS 27 during XCUI snapshots.
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func copySetupReport() {
        if let onCopySetupReport {
            onCopySetupReport()
        } else {
            copyToPasteboard(DiagnosticLog.setupReportText(appState: appState))
        }
    }

    private var apiKeyStatusLabel: String {
        if appState.hasApiKey { return "Saved" }
        return appState.selectedTranscriptionProvider.requiresAPIKey ? "Missing" : "Optional"
    }

    private var apiKeyStatusImage: String {
        if appState.hasApiKey { return "checkmark.circle.fill" }
        return appState.selectedTranscriptionProvider.requiresAPIKey ? "exclamationmark.circle" : "minus.circle"
    }

    private var apiKeyStatusColor: Color {
        if appState.hasApiKey { return .green }
        return appState.selectedTranscriptionProvider.requiresAPIKey ? .orange : .secondary
    }

    private var providerConnectionTestRow: some View {
        HStack {
            Button("Test connection") {
                Task {
                    await appState.testSelectedProviderConnection()
                }
            }
            .disabled(appState.providerConnectionTestState.isRunning)
            .accessibilityIdentifier("settings.testProviderConnectionButton")

            providerConnectionStatus
        }
    }

    @ViewBuilder
    private var providerConnectionStatus: some View {
        switch appState.providerConnectionTestState {
        case .idle:
            Text("Not tested")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.providerConnectionStatus")
        case .running:
            ProgressView("Testing...")
                .controlSize(.small)
                .accessibilityIdentifier("settings.providerConnectionStatus")
        case .succeeded(let message):
            Label(message, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityIdentifier("settings.providerConnectionStatus")
        case .warning(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityIdentifier("settings.providerConnectionStatus")
        case .failed(let message):
            Label(message, systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .accessibilityIdentifier("settings.providerConnectionStatus")
        }
    }

    private func saveCustomCleanupAPIKey() {
        do {
            try KeychainHelper.saveCleanupApiKey(customCleanupAPIKey, for: .customOpenAICompatibleChat)
            customCleanupAPIKey = ""
        } catch {
            appState.cleanupConnectionTestState = .failed("Could not save cleanup API key: \(error.localizedDescription)")
        }
    }

    private func saveOpenAICleanupAPIKey() {
        do {
            try KeychainHelper.save(apiKey: openAICleanupAPIKey, for: .openAI)
            openAICleanupAPIKey = ""
        } catch {
            appState.cleanupConnectionTestState = .failed("Could not save OpenAI API key: \(error.localizedDescription)")
        }
    }

    private var providerConnectionHelp: String {
        switch appState.selectedTranscriptionProviderPresetID {
        case .localWhisperCPP:
            "Start the local whisper-server first. If the test cannot reach it, copy the Start server command below and run it in Terminal."
        case .openAIWhisper:
            "Use Add API Key to save and test your OpenAI key before recording."
        case .customOpenAICompatible:
            "Use Test connection after changing the base URL or model. The server must expose /v1/audio/transcriptions."
        case .groq:
            ""
        }
    }

    private var pasteSettings: some View {
        Form {
            Toggle("Keep final text on clipboard", isOn: $appState.keepOnClipboard)
                .accessibilityIdentifier("settings.keepClipboardToggle")
        }
        .formStyle(.grouped)
    }

    private var privacySettings: some View {
        Form {
            Section("Usage Metrics") {
                Toggle("Collect usage metrics", isOn: usageMetricsBinding)
                    .accessibilityIdentifier("settings.usageMetricsToggle")
                LabeledContent("Retained usage sessions", value: "\(usageMetricsSummary.totalSessions)")
                    .accessibilityIdentifier("settings.usageMetricsRetainedSessions")
                Text("Usage metrics store local word counts, session counts, and app names for Insights. This control is separate from transcript history retention.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.usageMetricsHelp")
                Button("Delete Usage Metrics", action: deleteUsageMetrics)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("settings.deleteUsageMetricsButton")
                    .disabled(usageMetricsSummary.totalSessions == 0)
            }

            Section("Local Data") {
                Picker("History retention", selection: retentionBinding) {
                    Text("Off — stop saving new transcripts").tag(0)
                    Text("Last 100 records").tag(100)
                    Text("Last 500 records").tag(500)
                    Text("Last 1000 records").tag(1000)
                }
                .accessibilityIdentifier("settings.historyRetentionPicker")
                Text("Turning history off stops future storage. Existing records stay until you choose Clear History. The last result remains available to copy until Foil quits or you clear history.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error = history.preferencesError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(FoilTheme.statusWarning)
                        .accessibilityIdentifier("settings.historyPreferencesError")
                }
                LabeledContent("Stored records", value: "\(history.records.count)")
                LabeledContent("Retained failed audio", value: "\(history.retainedFailedAudioCount)")
                Text("History is stored locally on this Mac. Successful audio files are deleted after transcription. Failed audio may be retained in Application Support only so you can retry it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Storage") {
                Button("Open App Data Folder") {
                    openAppDataFolder()
                }
                .accessibilityIdentifier("settings.openDataFolderButton")
            }

            Section("Support") {
                Button {
                    copySetupReport()
                } label: {
                    Label("Copy Setup Report", systemImage: "doc.on.clipboard")
                }
                .accessibilityIdentifier("settings.copySetupReportButton")

                Button {
                    onExportDiagnostics?()
                } label: {
                    Label("Export Diagnostics...", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("settings.exportDiagnosticsButton")
                .disabled(onExportDiagnostics == nil)
            }

            Section("Clear Local Data") {
                Button("Clear History", role: .destructive) {
                    isShowingClearHistoryConfirmation = true
                }
                .accessibilityIdentifier("settings.clearHistoryButton")
                .disabled(!history.canClear)
                Button("Clear Failed Audio", role: .destructive) {
                    history.clearRetainedFailedAudio()
                }
                .accessibilityIdentifier("settings.clearRetainedAudioButton")
                .disabled(history.retainedFailedAudioCount == 0)
            }
        }
        .formStyle(.grouped)
    }

    private var usageMetricsBinding: Binding<Bool> {
        Binding(
            get: { appState.usageMetricsEnabled },
            set: { enabled in
                appState.usageMetricsEnabled = enabled
                usageEventStore.isEnabled = enabled
                usageMetricsRefreshCounter += 1
            }
        )
    }

    private func deleteUsageMetrics() {
        _ = usageEventStore.deleteAll()
        usageMetricsRefreshCounter += 1
    }

    private var usageMetricsSummary: UsageSummary {
        _ = usageMetricsRefreshCounter
        return usageEventStore.summary()
    }

    private var whatsNewSettings: some View {
        Form {
            Section("Current Version") {
                HStack(alignment: .firstTextBaseline) {
                    Text("Installed")
                    Spacer()
                    Text(AppBrand.succinctVersionDisplay)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("settings.whatsNew.versionText")

                    checkForUpdatesButton(accessibilityIdentifier: "settings.whatsNew.checkForUpdatesButton")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(ReleaseNotes.recent) { note in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(note.title)
                                    .font(.headline)
                                Text(note.date)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(note.highlights, id: \.self) { highlight in
                                    Label(highlight, systemImage: "checkmark.circle")
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .labelStyle(.titleAndIcon)
                                }
                            }
                        }
                        .accessibilityIdentifier("settings.whatsNew.release.\(note.id)")

                        if note.id != ReleaseNotes.recent.last?.id {
                            Divider()
                        }
                    }
                }
                .accessibilityIdentifier("settings.whatsNew.list")
            } header: {
                Text("What's New")
            } footer: {
                Text("Release notes are bundled with Foil and updated during release prep.")
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("settings.whatsNew")
    }

    private func checkForUpdatesButton(accessibilityIdentifier: String) -> some View {
        Button("Check for Updates…") {
            sparkleUpdater.checkForUpdates()
        }
        .disabled(!sparkleUpdater.canCheckForUpdates)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var experimentalSettings: some View {
        Form {
            Section("Paste Routing") {
                Text(ExperimentalCopy.pasteRoutingPurpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle(ExperimentalCopy.pasteTargetTitle, isOn: $appState.asyncPasteEnabled)
                    .accessibilityIdentifier("settings.asyncPasteToggle")
                Text(appState.asyncPasteEnabled ? ExperimentalCopy.pasteTargetOnDescription : ExperimentalCopy.pasteTargetOffDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle(ExperimentalCopy.queuedPasteTitle, isOn: $appState.queuedPasteEnabled)
                    .accessibilityIdentifier("settings.queuedPasteToggle")
                    .onChange(of: appState.queuedPasteEnabled) { _, _ in onHotkeyChanged?() }
                Text(ExperimentalCopy.queuedPasteDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if appState.queuedPasteEnabled {
                    Picker("Queue mode", selection: $appState.queuedPasteMode) {
                        ForEach(QueuedPasteMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("settings.queuedPasteModePicker")

                    Text("Delivery shortcut: \(appState.queuedPasteDeliveryShortcutLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.queuedPasteDeliveryShortcut")

                    if appState.queuedPasteDeliveryShortcutConflictsWithRecordingHotkey {
                        Label(ExperimentalCopy.queuedPasteShortcutConflict, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("settings.queuedPasteDeliveryShortcutConflict")
                    }
                }
                Toggle(ExperimentalCopy.backgroundPasteTitle, isOn: $appState.experimentalSkyLightPasteEnabled)
                    .accessibilityIdentifier("settings.experimentalSkyLightPasteToggle")
                Text(ExperimentalCopy.backgroundPasteDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Local Bridge") {
                Toggle(ExperimentalCopy.localBridgeTitle, isOn: $appState.localBridgeEnabled)
                    .accessibilityIdentifier("settings.localBridgeToggle")
                Text(ExperimentalCopy.localBridgeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.localBridgeDescription")

                HStack {
                    Button(ExperimentalCopy.pairIPhoneTitle) {
                        appState.beginLocalBridgePairing()
                    }
                    .disabled(!appState.localBridgeEnabled)
                    .accessibilityIdentifier("settings.localBridgePairIPhoneButton")

                    Button(ExperimentalCopy.approveFixtureIPhoneTitle) {
                        appState.approveFixtureLocalBridgePairing()
                    }
                    .disabled(!appState.localBridgeEnabled || appState.localBridgePairingSession == nil)
                    .accessibilityIdentifier("settings.localBridgeApproveFixtureButton")

                    Button(ExperimentalCopy.revokeIPhoneTitle, role: .destructive) {
                        appState.revokeLocalBridgePairing()
                    }
                    .disabled(!appState.localBridgeEnabled || appState.localBridgeTrustedPeer == nil)
                    .accessibilityIdentifier("settings.localBridgeRevokeButton")

                    Button(ExperimentalCopy.runMockBridgeRequestTitle) {
                        appState.runFixtureLocalBridgeTranscription()
                    }
                    .disabled(!appState.localBridgeEnabled)
                    .accessibilityIdentifier("settings.localBridgeMockRequestButton")
                }

                LabeledContent("State", value: appState.localBridgePairingState.rawValue)
                    .accessibilityIdentifier("settings.localBridgePairingState")
                LabeledContent("Status", value: appState.localBridgeStatusMessage)
                    .accessibilityIdentifier("settings.localBridgeStatus")

                if let session = appState.localBridgePairingSession {
                    LabeledContent("Code", value: session.code)
                        .accessibilityIdentifier("settings.localBridgePairingCode")
                    LabeledContent("Candidate", value: "Fixture iPhone")
                        .accessibilityIdentifier("settings.localBridgePairingCandidate")
                }

                if let payload = appState.localBridgePairingPayloadText {
                    HStack(alignment: .top, spacing: 12) {
                        if let qrCode = Self.qrCodeImage(from: payload) {
                            Image(nsImage: qrCode)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 96, height: 96)
                                .accessibilityIdentifier("settings.localBridgePairingQRCode")
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Pairing payload")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(payload)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityIdentifier("settings.localBridgePairingPayload")
                }

                if let trustedPeer = appState.localBridgeTrustedPeer {
                    LabeledContent("Trusted iPhone", value: trustedPeer.displayName)
                        .accessibilityIdentifier("settings.localBridgeTrustedPeer")
                }

                if let receipt = appState.localBridgeLastReceipt {
                    LabeledContent("Route", value: receipt.routeID.rawValue)
                        .accessibilityIdentifier("settings.localBridgeReceiptRoute")
                    LabeledContent("Audio to cloud", value: receipt.audioReachedCloudProvider ? "yes" : "no")
                        .accessibilityIdentifier("settings.localBridgeReceiptAudioCloud")
                }
            }

            #if DEBUG
            Section("Debug") {
                Toggle("Mock transcription", isOn: $appState.mockTranscriptionEnabled)
                    .accessibilityIdentifier("settings.mockToggle")
            }
            #endif
        }
        .formStyle(.grouped)
    }

    private static func qrCodeImage(from payload: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else { return nil }

        let scaledImage = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let representation = NSCIImageRep(ciImage: scaledImage)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }

    private var retentionBinding: Binding<Int> {
        Binding(
            get: { history.isPersistenceEnabled ? history.retentionLimit : 0 },
            set: { value in
                if value == 0 {
                    history.isPersistenceEnabled = false
                } else {
                    history.isPersistenceEnabled = true
                    history.retentionLimit = value
                }
            }
        )
    }

    private func openAppDataFolder() {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { return }
        let dir = appSupport.appendingPathComponent(AppBrand.applicationSupportDirectoryName, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }
}

private struct CleanupAppCandidate: Identifiable {
    let id: String
    let displayName: String
    let detail: String
    let matcher: CleanupAppMatcher

    init?(application: NSRunningApplication) {
        let displayName = (application.localizedName ?? application.bundleURL?.deletingPathExtension().lastPathComponent ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleIdentifier = application.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let appPath = application.bundleURL?.path.trimmingCharacters(in: .whitespacesAndNewlines)
        let matcher = CleanupAppMatcher(
            displayName: displayName.isEmpty ? bundleIdentifier ?? appPath ?? "Running app" : displayName,
            bundleIdentifier: bundleIdentifier,
            appPath: appPath
        )
        guard let normalizedMatcher = matcher.normalized(),
              let membershipKey = normalizedMatcher.membershipKey else {
            return nil
        }
        self.id = membershipKey
        self.displayName = normalizedMatcher.displayName
        self.detail = [normalizedMatcher.bundleIdentifier, normalizedMatcher.appPath]
            .compactMap { $0 }
            .joined(separator: " · ")
        self.matcher = normalizedMatcher
    }

    init?(topApp: UsageTopApp) {
        let matcher = CleanupAppMatcher(
            displayName: topApp.displayName,
            bundleIdentifier: topApp.bundleIdentifier
        )
        guard let normalizedMatcher = matcher.normalized(),
              let membershipKey = normalizedMatcher.membershipKey else {
            return nil
        }
        self.id = membershipKey
        self.displayName = normalizedMatcher.displayName
        self.detail = normalizedMatcher.bundleIdentifier ?? "Usage metrics"
        self.matcher = normalizedMatcher
    }
}
