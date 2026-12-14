import AVFoundation
import Foundation
import Observation

@MainActor @Observable
final class AppState {
    enum EffectiveTranscriptionMode: String, CaseIterable, Identifiable {
        case managedLocal, groq, openAI, externalLocal, custom
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .managedLocal: "On this Mac — managed"
            case .groq: "Groq"
            case .openAI: "OpenAI Whisper"
            case .externalLocal: "External local server — advanced"
            case .custom: "Custom OpenAI-compatible"
            }
        }
    }

    static let resumeSetupNotification = Notification.Name("Foil.resumeSetup")

    var onboardingStep = 0 {
        didSet { Self.defaults.set(onboardingStep, forKey: "onboardingStep") }
    }
    var onboardingPracticeActive = false
    var onboardingTranscript: String?
    var onboardingInsertionConfirmed = false

    /// Used only when opening first-run setup; never replaces an existing choice.
    func recommendLocalForFirstRun() {
        guard !wasProviderConfiguredAtLaunch else { return }
        wasProviderConfiguredAtLaunch = true
        managedLocalRequested = true
        resetProviderConnectionTest()
        refreshApiKeyState()
    }

    private var wasProviderConfiguredAtLaunch = true

    var hasPracticeTranscript: Bool {
        !(onboardingTranscript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    enum Status: Equatable {
        case idle
        case startingRecording
        case recording
        case transcribing
        case error(String)
    }

    enum TransientResult: Equatable {
        case pasted(PasteDelivery)
        case clipboardFallback
    }

    enum TranscriptionStage: Equatable {
        case transcribingAudio
        case cleaningTranscript
        case pasting
    }

    enum PermissionState: Equatable {
        case unknown
        case ready
        case needsAction(String)
    }

    enum SetupCheckState: Equatable {
        case idle
        case running
        case passed(Date)
        case failed(String)
    }

    enum ProviderConnectionTestState: Equatable {
        case idle
        case running
        case succeeded(String)
        case warning(String)
        case failed(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    enum LocalWhisperServerState: Equatable {
        case idle
        case starting(String)
        case running(String)
        case alreadyRunning(String)
        case missingBinary(String)
        case missingModel(String)
        case failed(String)

        var isStarting: Bool {
            if case .starting = self { return true }
            return false
        }
    }

    enum SessionTone: Equatable {
        case neutral
        case active
        case progress
        case success
        case warning
    }

    enum SessionAction: Equatable {
        case retry
        case openAccessibility
        case openMicrophone
        case openRecordingSettings
        case addKey
        case pasteAgain
        case copy

        var title: String {
            switch self {
            case .retry: "Retry"
            case .openAccessibility, .openMicrophone: "Open"
            case .openRecordingSettings: "Recording Settings"
            case .addKey: "Add Key"
            case .pasteAgain: "Again"
            case .copy: "Copy"
            }
        }
    }

    struct SessionPresentation: Equatable {
        let title: String
        let detail: String
        let timerText: String?
        let systemImage: String
        let tone: SessionTone
        let primaryAction: SessionAction?
    }

    private(set) var status: Status = .idle

    // MARK: - Timer state

    var recordingStartTime: Date?
    var recordingDuration: TimeInterval = 0
    var transcribingIconFrame: Int = 0
    var lastPasteSummary: String?
    var capturedTargetName: String?
    var feedbackMessage: String?
    var clipboardFeedback: String?
    var transientResult: TransientResult?
    var transcriptionStage: TranscriptionStage?
    private(set) var audioLevelHistory: [Float] = Array(repeating: 0, count: 18)
    var floatingStatusTransientVisible = false
    var floatingStatusDismissed = false
    var accessibilityState: PermissionState = .unknown
    var microphoneState: PermissionState = .unknown
    private(set) var recordingInputFailure: RecordingInputFailure?
    var apiKeyState: PermissionState = .unknown
    var setupCheckState: SetupCheckState = .idle
    var setupCheckSuccessDetail = "Ready to record"
    private var providerConnectionTestBackingState: ProviderConnectionTestState = .idle
    @ObservationIgnored private var providerConnectionTestIdentity: ProviderConnectionIdentity?
    var providerConnectionTestState: ProviderConnectionTestState {
        get {
            guard providerConnectionTestBackingState != .idle,
                  let providerConnectionTestIdentity else {
                return providerConnectionTestBackingState
            }
            guard providerConnectionTestIdentity == selectedProviderConnectionIdentity else { return .idle }
            return providerConnectionTestBackingState
        }
        set { setProviderConnectionTestState(newValue, identity: selectedProviderConnectionIdentity) }
    }
    #if DEBUG
    @ObservationIgnored var providerConnectionValidationDidComplete: (() async -> Void)?
    #endif
    var cleanupConnectionTestState: ProviderConnectionTestState = .idle
    var localWhisperServerState: LocalWhisperServerState = .idle
    var activeLocalWhisperModelID: LocalWhisperSetupModelID?
    let managedLocalRuntime = ManagedLocalRuntime()
    private(set) var managedLocalModels: ManagedLocalModelCoordinator?
    @ObservationIgnored private var managedLocalInventoryTask: Task<Void, Never>?
    @ObservationIgnored private var managedLocalActivationGeneration = UUID()
    var managedLocalRestoreError: String?
    var managedDictationLanguage: ManagedDictationLanguage = .unanswered {
        didSet { Self.defaults.set(managedDictationLanguage.rawValue, forKey: "managedDictationLanguage") }
    }
    var managedLocalEnabled = false {
        didSet {
            Self.defaults.set(managedLocalEnabled, forKey: "managedLocalEnabled")
            if managedLocalEnabled, !managedLocalRequested { managedLocalRequested = true }
        }
    }
    var managedLocalRequested = false {
        didSet { Self.defaults.set(managedLocalRequested, forKey: "managedLocalRequested") }
    }

    var effectiveTranscriptionMode: EffectiveTranscriptionMode {
        if managedLocalRequested { return .managedLocal }
        switch selectedTranscriptionProviderPresetID {
        case .groq: return .groq
        case .openAIWhisper: return .openAI
        case .localWhisperCPP: return .externalLocal
        case .customOpenAICompatible: return .custom
        }
    }

    func selectTranscriptionMode(_ mode: EffectiveTranscriptionMode) {
        guard mode != .managedLocal else {
            let isEnteringManagedMode = !managedLocalRequested
            if isEnteringManagedMode { managedLocalActivationGeneration = UUID() }
            managedLocalRequested = true
            resetProviderConnectionTest()
            refreshApiKeyState()
            if isEnteringManagedMode { refreshManagedLocalInventory() }
            return
        }
        managedLocalInventoryTask?.cancel()
        managedLocalActivationGeneration = UUID()
        managedLocalModels?.cancel()
        managedLocalRequested = false
        if managedLocalEnabled { deactivateManagedLocalModel() }
        switch mode {
        case .managedLocal: break
        case .groq: selectedTranscriptionProviderPresetID = .groq
        case .openAI: selectedTranscriptionProviderPresetID = .openAIWhisper
        case .externalLocal: selectedTranscriptionProviderPresetID = .localWhisperCPP
        case .custom: selectedTranscriptionProviderPresetID = .customOpenAICompatible
        }
        onboardingTranscript = nil
        resetProviderConnectionTest()
        refreshApiKeyState()
    }

    /// Activating managed mode keeps the prior cloud/custom/external choices intact.
    func activateManagedLocalModel(_ model: ManagedLocalModel) {
        Self.defaults.set(["path": model.url.path, "id": model.id, "sha256": model.sha256,
            "size": String(model.size)], forKey: "managedLocalModel")
        managedLocalEnabled = true
        managedLocalRequested = true
        managedLocalRestoreError = nil
        resetProviderConnectionTest()
        refreshApiKeyState()
    }

    func savedManagedLocalModel() throws -> ManagedLocalModel {
        guard let coordinator = managedLocalModels, let selected = coordinator.selectedID,
              let model = coordinator.installed.first(where: { $0.id == selected }) else {
            throw ManagedLocalModelStore.Failure.legacyMigration
        }
        return model
    }

    func restoreManagedLocalModel() async throws {
        guard let coordinator = managedLocalModels else { throw ManagedLocalModelStore.Failure.unavailable }
        // An explicit restore supersedes the passive inventory refresh that is
        // started when managed mode is entered.
        managedLocalInventoryTask?.cancel()
        managedLocalInventoryTask = nil
        let activationGeneration = managedLocalActivationGeneration
        managedLocalRestoreError = nil
        do {
            try await coordinator.restore()
            guard managedLocalRequested,
                  managedLocalActivationGeneration == activationGeneration,
                  coordinator.activeID != nil else {
                if coordinator.activeID != nil { coordinator.deactivate() }
                throw CancellationError()
            }
            managedLocalEnabled = true
            managedLocalRestoreError = nil
            resetProviderConnectionTest(); refreshApiKeyState()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            managedLocalRestoreError = error.localizedDescription
            throw error
        }
    }

    func installAndSelectManagedLocalModel(_ id: String) async throws {
        guard let coordinator = managedLocalModels else { throw ManagedLocalModelStore.Failure.unavailable }
        managedLocalRestoreError = nil
        try await coordinator.installAndSelect(id)
        // A provider change may have deactivated the runtime while this call
        // resumed. It must never re-enable managed mode after that choice.
        guard coordinator.activeID == id, coordinator.state == .idle else { throw CancellationError() }
        managedLocalEnabled = true
        managedLocalRestoreError = nil
        resetProviderConnectionTest(); refreshApiKeyState()
    }

    func cancelManagedLocalModelOperation() {
        managedLocalActivationGeneration = UUID()
        managedLocalModels?.cancel()
    }

    private func refreshManagedLocalInventory() {
        managedLocalInventoryTask?.cancel()
        managedLocalInventoryTask = Task { @MainActor [weak self] in
            guard let self, let coordinator = self.managedLocalModels else { return }
            do {
                // A cancelled passive refresh may not begin a coordinator
                // operation after an explicit restore has superseded it.
                try Task.checkCancellation()
                self.managedLocalRestoreError = nil
                try await coordinator.refresh()
                self.managedLocalRestoreError = nil
            } catch is CancellationError {
                return
            } catch {
                self.managedLocalRestoreError = error.localizedDescription
            }
        }
    }

    func removeManagedLocalModel(_ id: String) async throws {
        guard let coordinator = managedLocalModels else { throw ManagedLocalModelStore.Failure.unavailable }
        try await coordinator.remove(id)
    }

    func deactivateManagedLocalModel() {
        managedLocalActivationGeneration = UUID()
        managedLocalRequested = false
        managedLocalEnabled = false
        managedLocalModels?.deactivate()
        managedLocalRuntime.stop()
        resetProviderConnectionTest()
        refreshApiKeyState()
    }

    static let noMicrophoneDetectedMessage = "No microphone detected"
    static let selectedMicrophoneUnavailableMessage = "Selected microphone unavailable"
    static let microphonePromptTimedOutMessage = "Open Microphone privacy and allow \(AppBrand.name)"

    // MARK: - UserDefaults-backed preferences
    //
    // These are stored properties so that @Observable can track mutations.
    // Each didSet syncs the value back to UserDefaults for persistence.

    private static var defaults: UserDefaults {
        if let acceptance = AppDelegate.managedLocalAcceptanceConfiguration(),
           let defaults = UserDefaults(suiteName: acceptance.defaultsSuiteName) {
            return defaults
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            return uiTestingDefaults
        }
        return .standard
    }

    static var uiTestingDefaults: UserDefaults {
        if Bundle.main.bundleIdentifier != AppBrand.productionBundleIdentifier {
            return .standard
        }
        return UserDefaults(suiteName: "com.neonwatty.Foil.UITests") ?? .standard
    }

    static func uiTestingDefaultsDomainName(bundleIdentifier: String?) -> String {
        bundleIdentifier == AppBrand.productionBundleIdentifier
            ? "com.neonwatty.Foil.UITests"
            : bundleIdentifier ?? "com.neonwatty.Foil.UITests"
    }

    private static var defaultsDomainName: String {
        if let acceptance = AppDelegate.managedLocalAcceptanceConfiguration() {
            return acceptance.defaultsSuiteName
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            return uiTestingDefaultsDomainName(bundleIdentifier: Bundle.main.bundleIdentifier)
        }
        return Bundle.main.bundleIdentifier ?? "com.neonwatty.Foil"
    }

    private static let vocabularyCorrectionsKey = "transcriptCleanupVocabularyCorrections"
    private static let deletedVocabularyCorrectionUndoKey = "deletedVocabularyCorrectionUndo"
    private static let vocabularyTermsKey = "transcriptCleanupVocabularyTerms"
    private static let cleanupGroupsKey = "cleanupGroups"
    private static let usageMetricsEnabledKey = "usageMetricsEnabled"
    private static let agentAccessEnabledKey = "agentAccessEnabled"

    private static var localBridgeDeviceName: String {
        Host.current().localizedName ?? "This Mac"
    }

    let localPairingBridgeService: LocalPairingBridgeService
    private let localCorrectionStore: LocalCorrectionStore
    @ObservationIgnored private var vocabularyCorrectionCoordinator: VocabularyCorrectionCoordinator?
    private let preferenceDefaults: UserDefaults
    private let agentAccessDefaults: UserDefaults
    var localCorrectionStorageFile: URL { localCorrectionStore.fileURL }

    var agentAccessEnabled = false {
        didSet { agentAccessDefaults.set(agentAccessEnabled, forKey: Self.agentAccessEnabledKey) }
    }
    var agentAccessPresentationState: AgentAccessPresentationState = .off
    var agentAccessErrorMessage: String?
    var agentAccessBootstrapCommand = ""
    var agentAccessBatches: [VocabularyBatchRecord] = []
    var agentAccessBatchPreviews: [String: VocabularyBatchPreview] = [:]
    var agentAccessBatchErrorMessage: String?
    @ObservationIgnored var agentAccessBatchRevisionDidRequest: ((String, VocabularyBatchRequest) -> Void)?
    @ObservationIgnored var agentAccessBatchApplyDidRequest: ((String, VocabularyBatchRequest) -> Void)?
    @ObservationIgnored var agentAccessBatchTransitionDidRequest: ((String, AgentAccessProposalState) -> Void)?
    var agentAccessProposals: [VocabularyProposal] = []
    var agentAccessProposalPreviews: [String: AgentAccessPreviewResponse] = [:]
    var agentAccessStaleProposalIDs: Set<String> = []
    var agentAccessProposalInboxErrorMessage: String?
    var agentAccessActions: [AgentAccessActionRecord] = []
    var agentAccessActionErrorMessage: String?
    var agentAccessGrants: [AgentAccessGrantSummary] = []
    var agentAccessGrantUses: [AgentAccessGrantUse] = []
    var agentAccessGrantErrorMessage: String?
    var agentAccessPendingActionCount: Int {
        agentAccessActions.lazy.filter { $0.state == .pending || $0.state == .approvedPendingApply }.count
    }
    var agentAccessPendingProposalCount: Int {
        agentAccessProposals.lazy.filter { $0.state == .pending }.count
    }
    var agentAccessPendingApprovalCount: Int {
        agentAccessPendingProposalCount + agentAccessPendingActionCount + agentAccessBatches.filter { $0.state == .pending }.count
    }
    var appliedVocabularyProposalReceipts: [VocabularyAppliedProposalReceipt] {
        vocabularyCorrectionCoordinator?.loadedCatalog?.snapshot.appliedProposalReceipts ?? []
    }
    @ObservationIgnored var agentAccessPreferenceDidChange: ((Bool) -> Void)?
    @ObservationIgnored var agentAccessReadModelDidChange: (() -> Void)?
    @ObservationIgnored var agentAccessProposalRevisionDidRequest: ((String, VocabularyProposalScope, [VocabularyProposalCorrection]) -> Void)?
    @ObservationIgnored var agentAccessProposalTransitionDidRequest: ((String, AgentAccessProposalState) -> Void)?
    @ObservationIgnored var agentAccessProposalApplyDidRequest: ((String) -> Void)?
    @ObservationIgnored var agentAccessActionDecisionDidRequest: ((String, Bool) -> Void)?
    @ObservationIgnored var agentAccessPairingDidRequest: ((String, String, Bool) -> String?)?
    @ObservationIgnored var agentAccessGrantRevokeDidRequest: ((String) -> Void)?
    var canStartAgentAccess: Bool { agentAccessPreferenceDidChange != nil }

    func setAgentAccessEnabled(_ enabled: Bool, notifyController: Bool = true) {
        agentAccessEnabled = enabled
        if notifyController { agentAccessPreferenceDidChange?(enabled) }
    }

    func reviseAgentAccessProposal(
        id: String,
        scope: VocabularyProposalScope,
        corrections: [VocabularyProposalCorrection]
    ) {
        agentAccessProposalRevisionDidRequest?(id, scope, corrections)
    }

    func transitionAgentAccessProposal(id: String, to state: AgentAccessProposalState) {
        agentAccessProposalTransitionDidRequest?(id, state)
    }

    func applyAgentAccessProposal(id: String) {
        agentAccessProposalApplyDidRequest?(id)
    }

    func decideAgentAccessAction(id: String, approve: Bool) {
        agentAccessActionDecisionDidRequest?(id, approve)
    }

    func pairAgentForVocabularyEdits(name: String, groupID: String, allowPreferredTerms: Bool = false) -> String? {
        agentAccessPairingDidRequest?(name, groupID, allowPreferredTerms)
    }

    func revokeAgentAccessGrant(id: String) {
        agentAccessGrantRevokeDidRequest?(id)
    }

    var soundEffectsEnabled: Bool = true {
        didSet { Self.defaults.set(soundEffectsEnabled, forKey: "soundEffectsEnabled") }
    }

    var recordingEndSoundCue: RecordingSoundCue = .defaultEnd {
        didSet { Self.defaults.set(recordingEndSoundCue.rawValue, forKey: "recordingEndSoundCue") }
    }

    var selectedModel: String = "whisper-large-v3-turbo" {
        didSet {
            preferenceDefaults.set(selectedModel, forKey: "whisperModel")
            resetProviderConnectionTest()
        }
    }

    var localWhisperSetupModelID: LocalWhisperSetupModelID = .baseEN {
        didSet { Self.defaults.set(localWhisperSetupModelID.rawValue, forKey: "localWhisperSetupModel") }
    }

    var autoStartLocalWhisperServer = true {
        didSet { Self.defaults.set(autoStartLocalWhisperServer, forKey: "autoStartLocalWhisperServer") }
    }

    var selectedTranscriptionProviderID: TranscriptionProviderID = .groq {
        didSet {
            Self.defaults.set(selectedTranscriptionProviderID.rawValue, forKey: "transcriptionProvider")
            guard !isSynchronizingProviderSelection else { return }
            isSynchronizingProviderSelection = true
            selectedTranscriptionProviderPresetID = Self.defaultPresetID(for: selectedTranscriptionProviderID)
            isSynchronizingProviderSelection = false
            handleTranscriptionProviderSelectionChanged()
        }
    }

    var selectedTranscriptionProviderPresetID: TranscriptionProviderPresetID = .groq {
        didSet {
            Self.defaults.set(selectedTranscriptionProviderPresetID.rawValue, forKey: "transcriptionProviderPreset")
            guard !isSynchronizingProviderSelection else { return }
            isSynchronizingProviderSelection = true
            selectedTranscriptionProviderID = selectedTranscriptionProviderPreset.providerID
            isSynchronizingProviderSelection = false
            handleTranscriptionProviderSelectionChanged()
        }
    }

    var customTranscriptionBaseURL: String = "http://127.0.0.1:8080/v1" {
        didSet {
            preferenceDefaults.set(customTranscriptionBaseURL, forKey: "customTranscriptionBaseURL")
            resetProviderConnectionTest()
        }
    }

    var customTranscriptionModel: String = "whisper-1" {
        didSet {
            Self.defaults.set(customTranscriptionModel, forKey: "customTranscriptionModel")
            resetProviderConnectionTest()
        }
    }

    var selectedAudioFormat: AudioFormat = .m4a {
        didSet { Self.defaults.set(selectedAudioFormat.rawValue, forKey: "audioFormat") }
    }

    var selectedLanguage: Language = .auto {
        didSet { Self.defaults.set(selectedLanguage.rawValue, forKey: "language") }
    }

    var transcriptProcessingMode: TranscriptProcessingMode = .raw {
        didSet {
            let normalizedMode = transcriptProcessingMode.normalizedActiveMode
            guard transcriptProcessingMode == normalizedMode else {
                transcriptProcessingMode = normalizedMode
                return
            }
            Self.defaults.set(transcriptProcessingMode.rawValue, forKey: "transcriptProcessingMode")
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var transcriptCleanupModel: String = "llama-3.1-8b-instant" {
        didSet {
            Self.defaults.set(transcriptCleanupModel, forKey: "transcriptCleanupModel")
            resetCleanupConnectionTest()
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var openAITranscriptCleanupModel: String = "gpt-5.4-mini" {
        didSet {
            Self.defaults.set(openAITranscriptCleanupModel, forKey: "openAITranscriptCleanupModel")
            resetCleanupConnectionTest()
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var transcriptCleanupProviderID: TranscriptCleanupProviderID = .groq {
        didSet {
            Self.defaults.set(transcriptCleanupProviderID.rawValue, forKey: "transcriptCleanupProvider")
            resetCleanupConnectionTest()
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var customTranscriptCleanupBaseURL: String = "http://127.0.0.1:11434/v1" {
        didSet {
            Self.defaults.set(customTranscriptCleanupBaseURL, forKey: "customTranscriptCleanupBaseURL")
            resetCleanupConnectionTest()
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var customTranscriptCleanupModel: String = "llama3.1:8b" {
        didSet {
            Self.defaults.set(customTranscriptCleanupModel, forKey: "customTranscriptCleanupModel")
            resetCleanupConnectionTest()
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var customCleanupPrompt: String = "" {
        didSet {
            Self.defaults.set(customCleanupPrompt, forKey: "customCleanupPrompt.cleanUp")
            updateDefaultCleanupGroupFromLegacySettings()
        }
    }

    var customRewritePrompt: String = "" {
        didSet { Self.defaults.set(customRewritePrompt, forKey: "customCleanupPrompt.rewriteClearly") }
    }

    var customBulletPrompt: String = "" {
        didSet { Self.defaults.set(customBulletPrompt, forKey: "customCleanupPrompt.bulletize") }
    }

    var customNumberedPrompt: String = "" {
        didSet { Self.defaults.set(customNumberedPrompt, forKey: "customCleanupPrompt.numbered") }
    }

    var customSummaryPrompt: String = "" {
        didSet { Self.defaults.set(customSummaryPrompt, forKey: "customCleanupPrompt.summarize") }
    }

    /// Compatibility editor for global terms. Scoped terms are never flattened into it.
    var preferredTermsText: String {
        get { preferredTermsText(scopeID: nil) }
        set { _ = setPreferredTermsText(newValue, scopeID: nil) }
    }

    var vocabularyCorrections: [VocabularyCorrection] = [] {
        didSet {
            if vocabularyCorrectionCoordinator == nil {
                Self.saveVocabularyCorrections(vocabularyCorrections)
            }
            agentAccessReadModelDidChange?()
        }
    }

    private struct DeletedVocabularyCorrectionUndo: Codable, Equatable {
        let correction: VocabularyCorrection
        let rule: LocalCorrectionRule?
        let suppressions: [LocalCorrectionRule]?
    }

    private var deletedVocabularyCorrectionUndo: DeletedVocabularyCorrectionUndo?
    var canUndoVocabularyCorrectionDeletion: Bool { deletedVocabularyCorrectionUndo != nil }

    private(set) var localCorrectionSnapshot = LocalCorrectionSnapshot()
    private(set) var localCorrectionPersistenceError: String?
    private var compiledLocalCorrections = try! LocalCorrectionEngine.compile([])

    private(set) var vocabularyTerms: [VocabularyTerm] = []
    private(set) var vocabularyTermPersistenceError: String?

    private var isSynchronizingCleanupGroups = false

    var cleanupGroups: [CleanupGroup] = [] {
        didSet {
            guard !isSynchronizingCleanupGroups else { return }
            isSynchronizingCleanupGroups = true
            let normalized = CleanupGroupResolver.normalizedGroups(cleanupGroups)
            if cleanupGroups != normalized {
                cleanupGroups = normalized
            }
            Self.saveCleanupGroups(cleanupGroups)
            syncLegacyCleanupFieldsFromDefaultGroup()
            isSynchronizingCleanupGroups = false
            agentAccessReadModelDidChange?()
        }
    }

    var keepOnClipboard: Bool = false {
        didSet { Self.defaults.set(keepOnClipboard, forKey: "keepOnClipboard") }
    }

    var usageMetricsEnabled: Bool = true {
        didSet { Self.defaults.set(usageMetricsEnabled, forKey: Self.usageMetricsEnabledKey) }
    }

    var showIdleIndicator: Bool = false {
        didSet { Self.defaults.set(showIdleIndicator, forKey: "showIdleIndicator") }
    }

    var showFloatingStatus: Bool = false {
        didSet {
            Self.defaults.set(showFloatingStatus, forKey: "showFloatingStatus")
            if showFloatingStatus {
                floatingStatusDismissed = false
            }
        }
    }

    var asyncPasteEnabled: Bool = false {
        didSet { Self.defaults.set(asyncPasteEnabled, forKey: "asyncPasteEnabled") }
    }

    var queuedPasteEnabled: Bool = false {
        didSet { Self.defaults.set(queuedPasteEnabled, forKey: "queuedPasteEnabled") }
    }

    var queuedPasteMode: QueuedPasteMode = .stepThrough {
        didSet { Self.defaults.set(queuedPasteMode.rawValue, forKey: "queuedPasteMode") }
    }

    static let queuedPasteDeliveryShortcut = QueuedPasteDeliveryShortcut.default

    var queuedPasteDeliveryShortcutLabel: String {
        Self.queuedPasteDeliveryShortcut.displayName
    }

    var queuedPasteDeliveryShortcutConflictsWithRecordingHotkey: Bool {
        guard hotkeyChoice == .custom else { return false }
        return Self.queuedPasteDeliveryShortcut.conflictsWithCustomRecordingShortcut(
            keyCode: customHotkeyKeyCode,
            modifiers: customHotkeyModifiers
        )
    }

    var experimentalSkyLightPasteEnabled: Bool = false {
        didSet { Self.defaults.set(experimentalSkyLightPasteEnabled, forKey: "experimentalSkyLightPasteEnabled") }
    }

    var pauseBrowserMediaWhileRecording: Bool = false {
        didSet { Self.defaults.set(pauseBrowserMediaWhileRecording, forKey: "pauseBrowserMediaWhileRecording") }
    }

    var otherAudioPolicyDiagnosticDescription: String {
        pauseBrowserMediaWhileRecording ? "pause supported browser media" : "unaffected"
    }

    var localBridgeEnabled: Bool = false {
        didSet {
            Self.defaults.set(localBridgeEnabled, forKey: "localBridgeEnabled")
            localPairingBridgeService.setEnabled(
                localBridgeEnabled,
                appState: self,
                deviceName: Self.localBridgeDeviceName
            )
            if !localBridgeEnabled {
                localBridgePairingState = .unpaired
                localBridgePairingSession = nil
                localBridgeTrustedPeer = nil
                localBridgeLastReceipt = nil
                localBridgeStatusMessage = "Local bridge off"
            } else {
                syncLocalBridgePresentationAfterEnable()
            }
        }
    }

    var localBridgePairingState: LocalBridgePairingState = .unpaired
    var localBridgePairingSession: LocalBridgePairingSession?
    var localBridgeTrustedPeer: LocalBridgeTrustedPeer?
    var localBridgeLastReceipt: RouteReceipt?
    var localBridgeStatusMessage = "Local bridge off"
    var localBridgePairingPayloadText: String? {
        guard let localBridgePairingSession else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(localBridgePairingSession) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    #if DEBUG
    var mockTranscriptionEnabled: Bool = false {
        didSet { Self.defaults.set(mockTranscriptionEnabled, forKey: "mockTranscriptionEnabled") }
    }
    #endif

    var recordingMode: HotkeyMonitor.RecordingMode = .hold {
        didSet { Self.defaults.set(recordingMode.rawValue, forKey: "recordingMode") }
    }

    var hotkeyChoice: HotkeyMonitor.HotkeyChoice = .rightCommand {
        didSet { Self.defaults.set(hotkeyChoice.rawValue, forKey: "hotkeyChoice") }
    }

    var customHotkeyKeyCode: UInt16 = 0 {
        didSet { Self.defaults.set(Int(customHotkeyKeyCode), forKey: "customHotkeyKeyCode") }
    }

    var customHotkeyModifiers: UInt64 = 0 {
        didSet { Self.defaults.set(customHotkeyModifiers, forKey: "customHotkeyModifiers") }
    }

    var customHotkeyLabel: String = "" {
        didSet { Self.defaults.set(customHotkeyLabel, forKey: "customHotkeyLabel") }
    }

    struct RecordingInputFailure {
        let device: AudioRecorder.AudioDevice?
        let builtInMicrophone: AudioRecorder.AudioDevice?

        var message: String {
            if let device { return "Couldn’t start the microphone on \(device.name)." }
            return "Couldn’t start the microphone."
        }

        var retryTitle: String {
            device.map { "Retry \($0.name)" } ?? "Retry microphone"
        }
    }

    var recordingInputPreferenceDescription: String {
        selectedInputDeviceUID ?? "Automatic"
    }

    var selectedInputDeviceUID: String? {
        didSet {
            if let uid = selectedInputDeviceUID {
                Self.defaults.set(uid, forKey: "selectedInputDeviceUID")
            } else {
                Self.defaults.removeObject(forKey: "selectedInputDeviceUID")
            }
            if oldValue != selectedInputDeviceUID { recordingInputSelectionDidChange() }
        }
    }

    private var isSynchronizingProviderSelection = false

    var selectedProviderUsesSharedApiKey: Bool {
        !managedLocalRequested && selectedTranscriptionProviderPresetID != .localWhisperCPP
    }

    var selectedProviderApiKey: String? {
        guard selectedProviderUsesSharedApiKey else { return nil }
        return KeychainHelper.readApiKey(for: selectedTranscriptionProviderID)
    }

    var hasApiKey: Bool { selectedProviderApiKey != nil }

    var selectedTranscriptionProviderPreset: TranscriptionProviderPreset {
        switch selectedTranscriptionProviderPresetID {
        case .groq:
            return .groq
        case .openAIWhisper:
            return .openAIWhisper
        case .localWhisperCPP:
            return .localWhisperCPP
        case .customOpenAICompatible:
            return .customOpenAICompatible(
                baseURL: customTranscriptionBaseURLValue,
                model: customTranscriptionModel
            )
        }
    }

    var selectedTranscriptionProvider: TranscriptionProvider {
        if managedLocalRequested { return .managedLocal(session: managedLocalRuntime.session) }
        switch selectedTranscriptionProviderPresetID {
        case .groq:
            var provider = TranscriptionProvider.groq
            provider = TranscriptionProvider(
                id: provider.id,
                displayName: provider.displayName,
                baseURL: provider.baseURL,
                transcriptionModel: selectedModel,
                requiresAPIKey: provider.requiresAPIKey,
                supportsModelValidation: provider.supportsModelValidation,
                supportsTranscriptProcessing: provider.supportsTranscriptProcessing
            )
            return provider
        case .openAIWhisper:
            return .openAIWhisper
        case .localWhisperCPP:
            let preset = TranscriptionProviderPreset.localWhisperCPP
            return .openAICompatible(
                baseURL: preset.baseURL!,
                model: preset.model,
                displayName: preset.displayName,
                requiresAPIKey: preset.requiresAPIKey,
                lineBreakPolicy: .joinWhisperSegments
            )
        case .customOpenAICompatible:
            let fallback = URL(string: "http://127.0.0.1:8080/v1")!
            let baseURL = customTranscriptionBaseURLValue ?? fallback
            return .openAICompatible(
                baseURL: baseURL,
                model: customTranscriptionModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "whisper-1"
                    : customTranscriptionModel,
                displayName: "Custom OpenAI-compatible",
                requiresAPIKey: false
            )
        }
    }

    var selectedTranscriptionModel: String {
        selectedTranscriptionProvider.transcriptionModel
    }

    var customTranscriptCleanupBaseURLValue: URL? {
        let trimmed = customTranscriptCleanupBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return nil
        }
        return url
    }

    private func customCleanupBaseURLValue(for group: CleanupGroup) -> URL? {
        let trimmed = group.customCleanupBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return nil
        }
        return url
    }

    var selectedTranscriptCleanupProvider: TranscriptCleanupProvider {
        provider(for: defaultCleanupGroup)
    }

    private func provider(for group: CleanupGroup) -> TranscriptCleanupProvider {
        switch group.cleanupProviderID {
        case .none:
            return .none
        case .groq:
            return .groq(model: group.cleanupModel)
        case .openAI:
            return .openAI(model: group.cleanupModel)
        case .customOpenAICompatibleChat:
            guard let baseURL = customCleanupBaseURLValue(for: group) else {
                return .none
            }
            return .customOpenAICompatibleChat(
                baseURL: baseURL,
                model: group.cleanupModel
            )
        }
    }

    var supportsSelectedTranscriptProcessing: Bool {
        selectedTranscriptCleanupProvider.id != .none
    }

    var effectiveTranscriptProcessingMode: TranscriptProcessingMode {
        defaultCleanupGroup.processingMode == .raw || !supportsSelectedTranscriptProcessing ? .raw : defaultCleanupGroup.processingMode
    }

    var canRecleanHistoryTranscripts: Bool {
        effectiveTranscriptProcessingMode != .raw && selectedTranscriptCleanupProvider.id != .none
    }

    var canTransformHistoryTranscripts: Bool {
        selectedTranscriptCleanupProvider.id != .none
    }

    var preferredTerms: [String] { preferredTerms(for: nil) }

    func preferredTerms(for groupID: String?) -> [String] {
        let enabledGroup = groupID.flatMap { id in cleanupGroups.first { $0.id == id && $0.isEnabled }?.id }
        return PreferredTermPolicy.effective(vocabularyTerms, groupID: enabledGroup)
    }

    func preferredTermsText(scopeID: String?) -> String {
        vocabularyTerms.filter { $0.scopeID == scopeID }.map(\.term).joined(separator: "\n")
    }

    @discardableResult
    func setPreferredTermsText(_ text: String, scopeID: String?, expectedText: String? = nil) -> Bool {
        if let expectedText, expectedText != preferredTermsText(scopeID: scopeID) {
            vocabularyTermPersistenceError = "Terms changed while you were editing. Keep a copy of your edits, then discard edits to reload the current terms."
            return false
        }
        let existing = vocabularyTerms.filter { $0.scopeID == scopeID }
        var seen = Set<String>()
        let terms = text.components(separatedBy: .newlines).compactMap { line -> VocabularyTerm? in
            let value = PreferredTermPolicy.normalized(line)
            let identity = PreferredTermPolicy.identity(value)
            guard !value.isEmpty, seen.insert(identity).inserted else { return nil }
            if var old = existing.first(where: { PreferredTermPolicy.identity($0.term) == identity }) {
                if old.term != value { old.term = value; old.updatedAt = Date() }
                return old
            }
            return VocabularyTerm(term: value, scopeID: scopeID)
        }
        if terms == existing { return saveVocabularyTerms(vocabularyTerms) }
        // An unavailable group stays editable for removing/moving old terms, but cannot gain new entries.
        if let scopeID, !cleanupGroups.contains(where: { $0.id == scopeID && $0.isEnabled }),
           terms.contains(where: { candidate in !existing.contains(candidate) }) {
            vocabularyTermPersistenceError = "Choose an enabled Cleanup Group before adding or changing terms."
            return false
        }
        return saveVocabularyTerms(vocabularyTerms.filter { $0.scopeID != scopeID } + terms)
    }

    @discardableResult
    private func saveVocabularyTerms(_ terms: [VocabularyTerm]) -> Bool {
        guard vocabularyCorrectionCoordinator == nil || vocabularyCorrectionCoordinator?.loadedCatalog != nil else {
            vocabularyTermPersistenceError = "Vocabulary could not be loaded. Stored files were left unchanged; resolve the catalog error before editing terms."
            return false
        }
        guard PreferredTermPolicy.validChanges(terms, from: vocabularyTerms) else {
            vocabularyTermPersistenceError = "Enter distinct terms of up to 256 characters, without control characters."
            return false
        }
        guard terms != vocabularyTerms else { vocabularyTermPersistenceError = nil; return true }
        do {
            if let vocabularyCorrectionCoordinator {
                let loaded = try vocabularyCorrectionCoordinator.save(
                    vocabularyCorrections: vocabularyCorrections,
                    vocabularyTerms: terms,
                    localCorrectionsEnabled: localCorrectionSnapshot.isEnabled,
                    rules: localCorrectionSnapshot.rules
                )
                publishVocabularyCatalog(loaded)
            } else {
                // Unit-test/legacy fallback. Production always activates the atomic catalog.
                let data = try JSONEncoder().encode(terms)
                preferenceDefaults.set(data, forKey: Self.vocabularyTermsKey)
                preferenceDefaults.set(terms.filter { $0.scopeID == nil }.map(\.term).joined(separator: "\n"),
                                       forKey: "transcriptCleanupPreferredTerms")
                vocabularyTerms = terms
                agentAccessReadModelDidChange?()
            }
            vocabularyTermPersistenceError = nil
            return true
        } catch {
            vocabularyTermPersistenceError = "Vocabulary terms could not be saved. Your previous terms are unchanged."
            return false
        }
    }

    var defaultCleanupGroup: CleanupGroup {
        cleanupGroups.first(where: \.isDefault) ?? CleanupGroup.defaultGroup()
    }

    func defaultCleanupModel(for providerID: TranscriptCleanupProviderID) -> String {
        switch providerID {
        case .none:
            ""
        case .groq:
            "llama-3.1-8b-instant"
        case .openAI:
            "gpt-5.4-mini"
        case .customOpenAICompatibleChat:
            "llama3.1:8b"
        }
    }

    func resolveCleanupGroup(for appContext: CleanupAppContext?) -> CleanupGroupResolution {
        CleanupGroupResolver.resolve(
            appContext: appContext,
            groups: cleanupGroups,
            providerFactory: { [weak self] group in
                self?.provider(for: group) ?? .none
            }
        )
    }

    func localCorrectionExecutionSnapshot() -> LocalCorrectionExecutionSnapshot {
        LocalCorrectionExecutionSnapshot(
            revision: localCorrectionSnapshot.revision,
            enabled: localCorrectionSnapshot.isEnabled,
            compiled: compiledLocalCorrections
        )
    }

    private func publishVocabularyCatalog(_ loaded: LoadedVocabularyCatalog) {
        vocabularyTerms = loaded.snapshot.vocabularyTerms
        vocabularyTermPersistenceError = nil
        vocabularyCorrections = loaded.snapshot.vocabularyCorrections
        localCorrectionSnapshot = LocalCorrectionSnapshot(
            revision: loaded.snapshot.revision,
            isEnabled: loaded.snapshot.localCorrectionsEnabled,
            rules: loaded.snapshot.rules
        )
        compiledLocalCorrections = loaded.compiledLocalCorrections
        localCorrectionPersistenceError = nil
        agentAccessReadModelDidChange?()
    }

    @discardableResult
    private func saveVocabularyCatalogIfActive(
        corrections: [VocabularyCorrection],
        rules: [LocalCorrectionRule]
    ) throws -> Bool {
        guard let vocabularyCorrectionCoordinator else { return false }
        let loaded = try vocabularyCorrectionCoordinator.save(
            vocabularyCorrections: corrections,
            localCorrectionsEnabled: localCorrectionSnapshot.isEnabled,
            rules: rules
        )
        publishVocabularyCatalog(loaded)
        return true
    }

    @discardableResult
    func applyReviewedVocabularyBatch(_ record: VocabularyBatchRecord, authorize: () throws -> Void = {}) throws -> VocabularyAppliedProposalReceipt {
        guard let vocabularyCorrectionCoordinator else { throw VocabularyCorrectionCoordinatorError.notActivated }
        let result = try vocabularyCorrectionCoordinator.applyBatch(record, scopes: cleanupGroups.map {
            .init(id: $0.id, name: $0.name, isDefault: $0.isDefault, isEnabled: $0.isEnabled)
        }, authorize: authorize)
        publishVocabularyCatalog(result.loaded)
        return result.receipt
    }

    func applyReviewedVocabularyProposal(
        _ proposal: VocabularyProposal,
        currentSnapshotToken: String
    ) throws -> (receipt: VocabularyAppliedProposalReceipt, wasReplay: Bool) {
        guard let vocabularyCorrectionCoordinator else {
            throw VocabularyCorrectionCoordinatorError.notActivated
        }
        let result = try vocabularyCorrectionCoordinator.apply(
            proposal: proposal,
            currentSnapshotToken: currentSnapshotToken,
            enabledScopeIDs: Set(cleanupGroups.filter(\.isEnabled).map(\.id))
        )
        publishVocabularyCatalog(result.loaded)
        return (result.receipt, result.wasReplay)
    }

    @discardableResult
    func saveLocalCorrections(
        _ rules: [LocalCorrectionRule],
        isEnabled: Bool? = nil
    ) throws -> LocalCorrectionSnapshot {
        do {
            if let vocabularyCorrectionCoordinator {
                let loaded = try vocabularyCorrectionCoordinator.save(
                    vocabularyCorrections: vocabularyCorrections,
                    localCorrectionsEnabled: isEnabled ?? localCorrectionSnapshot.isEnabled,
                    rules: rules
                )
                publishVocabularyCatalog(loaded)
                return localCorrectionSnapshot
            }
            let saved = try localCorrectionStore.save(
                rules: rules,
                isEnabled: isEnabled,
                expectedSnapshot: localCorrectionSnapshot
            )
            localCorrectionSnapshot = saved.snapshot
            compiledLocalCorrections = saved.compiled
            localCorrectionPersistenceError = nil
            agentAccessReadModelDidChange?()
            return saved.snapshot
        } catch {
            if let validationError = error as? LocalCorrectionValidationError {
                localCorrectionPersistenceError = validationError.description
            } else {
                localCorrectionPersistenceError = "Could not save local corrections. The previous rules are still active."
            }
            throw error
        }
    }

    @discardableResult
    func setLocalCorrectionsEnabled(_ enabled: Bool) throws -> LocalCorrectionSnapshot {
        try saveLocalCorrections(localCorrectionSnapshot.rules, isEnabled: enabled)
    }

    func localCorrectionRule(forVocabularyCorrectionID id: UUID) -> LocalCorrectionRule? {
        localCorrectionSnapshot.rules.first { $0.id == Self.localRuleID(for: id) }
    }

    func isVocabularyCorrectionSuppressed(id: UUID, in groupID: String) -> Bool {
        localCorrectionSnapshot.rules.contains {
            $0.id == Self.suppressionRuleID(for: id, groupID: groupID) && $0.enabled && $0.suppressesGlobal
        }
    }

    @discardableResult
    func setVocabularyCorrectionSuppressed(
        id: UUID,
        in groupID: String,
        suppressed: Bool
    ) throws -> LocalCorrectionSnapshot? {
        guard let correction = vocabularyCorrections.first(where: { $0.id == id }),
              cleanupGroups.contains(where: { $0.id == groupID && $0.isEnabled }),
              let globalRule = localCorrectionRule(forVocabularyCorrectionID: id),
              globalRule.enabled, globalRule.group == nil else { return nil }
        if suppressed == isVocabularyCorrectionSuppressed(id: id, in: groupID) {
            return localCorrectionSnapshot
        }
        let suppressionID = Self.suppressionRuleID(for: id, groupID: groupID)
        var rules = localCorrectionSnapshot.rules.filter { $0.id != suppressionID }
        if suppressed {
            rules.append(LocalCorrectionRule(
                id: suppressionID,
                source: correction.writtenAs,
                replacement: correction.writtenAs,
                group: groupID,
                enabled: true,
                caseSensitive: globalRule.caseSensitive,
                matchPunctuationVariants: globalRule.matchPunctuationVariants,
                suppressesGlobal: true
            ))
        }
        return try saveLocalCorrections(rules)
    }

    @discardableResult
    func setVocabularyCorrectionLocalScope(
        id: UUID,
        groupID: String?,
        preserveEnabled: Bool = false
    ) throws -> LocalCorrectionSnapshot? {
        guard let correction = vocabularyCorrections.first(where: { $0.id == id }) else { return nil }
        guard groupID == nil || cleanupGroups.contains(where: { $0.id == groupID && $0.isEnabled }) else {
            return nil
        }
        let ruleID = Self.localRuleID(for: id)
        var rules = localCorrectionSnapshot.rules
        if groupID != nil {
            rules.removeAll { $0.id.hasPrefix(Self.suppressionRulePrefix(for: id)) }
        }
        let existingIndex = rules.firstIndex { $0.id == ruleID }
        let rule = LocalCorrectionRule(
            id: ruleID,
            source: correction.writtenAs,
            replacement: correction.correctVersion,
            group: groupID,
            enabled: preserveEnabled ? (existingIndex.map { rules[$0].enabled } ?? false) : true,
            caseSensitive: existingIndex.map { rules[$0].caseSensitive } ?? false,
            matchPunctuationVariants: existingIndex.map { rules[$0].matchPunctuationVariants } ?? false
        )
        if let existingIndex {
            rules[existingIndex] = rule
        } else {
            rules.append(rule)
        }
        return try saveLocalCorrections(rules)
    }

    @discardableResult
    func disableVocabularyLocalCorrection(id: UUID) throws -> LocalCorrectionSnapshot? {
        let ruleID = Self.localRuleID(for: id)
        var rules = localCorrectionSnapshot.rules
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return nil }
        let current = rules[index]
        rules.removeAll { $0.id.hasPrefix(Self.suppressionRulePrefix(for: id)) }
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return nil }
        rules[index] = LocalCorrectionRule(
            id: current.id,
            source: current.source,
            replacement: current.replacement,
            group: current.group,
            enabled: false,
            caseSensitive: current.caseSensitive,
            matchPunctuationVariants: current.matchPunctuationVariants,
            suppressesGlobal: current.suppressesGlobal
        )
        return try saveLocalCorrections(rules)
    }

    @discardableResult
    func setVocabularyLocalCorrectionCaseSensitive(
        id: UUID,
        caseSensitive: Bool
    ) throws -> LocalCorrectionSnapshot? {
        let ruleID = Self.localRuleID(for: id)
        var rules = localCorrectionSnapshot.rules
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return nil }
        let current = rules[index]
        rules[index] = LocalCorrectionRule(
            id: current.id,
            source: current.source,
            replacement: current.replacement,
            group: current.group,
            enabled: current.enabled,
            caseSensitive: caseSensitive,
            matchPunctuationVariants: current.matchPunctuationVariants,
            suppressesGlobal: current.suppressesGlobal
        )
        for suppressionIndex in rules.indices where rules[suppressionIndex].id.hasPrefix(Self.suppressionRulePrefix(for: id)) {
            let suppression = rules[suppressionIndex]
            rules[suppressionIndex] = LocalCorrectionRule(
                id: suppression.id,
                source: suppression.source,
                replacement: suppression.replacement,
                group: suppression.group,
                enabled: suppression.enabled,
                caseSensitive: caseSensitive,
                matchPunctuationVariants: suppression.matchPunctuationVariants,
                suppressesGlobal: true
            )
        }
        return try saveLocalCorrections(rules)
    }

    @discardableResult
    func setVocabularyLocalCorrectionMatchPunctuationVariants(
        id: UUID,
        matchPunctuationVariants: Bool
    ) throws -> LocalCorrectionSnapshot? {
        let ruleID = Self.localRuleID(for: id)
        var rules = localCorrectionSnapshot.rules
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return nil }
        let current = rules[index]
        rules[index] = LocalCorrectionRule(
            id: current.id,
            source: current.source,
            replacement: current.replacement,
            group: current.group,
            enabled: current.enabled,
            caseSensitive: current.caseSensitive,
            matchPunctuationVariants: matchPunctuationVariants,
            suppressesGlobal: current.suppressesGlobal
        )
        for suppressionIndex in rules.indices where rules[suppressionIndex].id.hasPrefix(Self.suppressionRulePrefix(for: id)) {
            let suppression = rules[suppressionIndex]
            rules[suppressionIndex] = LocalCorrectionRule(
                id: suppression.id,
                source: suppression.source,
                replacement: suppression.replacement,
                group: suppression.group,
                enabled: suppression.enabled,
                caseSensitive: suppression.caseSensitive,
                matchPunctuationVariants: matchPunctuationVariants,
                suppressesGlobal: true
            )
        }
        return try saveLocalCorrections(rules)
    }

    func previewLocalCorrections(_ text: String, activeGroupID: String?) -> LocalCorrectionResult {
        LocalCorrectionEngine.correct(
            text,
            activeGroup: activeGroupID,
            enabled: localCorrectionSnapshot.isEnabled,
            compiled: compiledLocalCorrections
        )
    }

    func setCleanupGroups(_ groups: [CleanupGroup]) {
        cleanupGroups = groups
    }

    @discardableResult
    func createCleanupGroup(named name: String, id: String = UUID().uuidString) -> CleanupGroup {
        if let existing = cleanupGroups.first(where: { $0.id == id }) { return existing }
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextSortOrder = (cleanupGroups.map(\.sortOrder).max() ?? 0) + 1
        let group = CleanupGroup(
            id: id,
            name: normalizedName.isEmpty ? "Cleanup Group" : normalizedName,
            sortOrder: max(1, nextSortOrder)
        )
        cleanupGroups.append(group)
        return cleanupGroups.first { $0.id == group.id } ?? group
    }

    @discardableResult
    func updateCleanupGroup(id groupID: String, mutate: (inout CleanupGroup) -> Void) -> Bool {
        var updatedGroups = cleanupGroups
        guard let index = updatedGroups.firstIndex(where: { $0.id == groupID }) else { return false }
        let wasDefault = updatedGroups[index].isDefault
        mutate(&updatedGroups[index])
        updatedGroups[index].isDefault = wasDefault
        updatedGroups[index].updatedAt = Date()
        if !updatedGroups[index].isEnabled,
           !disableLocalCorrections(scopedTo: groupID) {
            return false
        }
        cleanupGroups = updatedGroups
        return true
    }

    @discardableResult
    func deleteCleanupGroup(id groupID: String) -> Bool {
        guard groupID != CleanupGroup.defaultGroupID,
              let index = cleanupGroups.firstIndex(where: { $0.id == groupID && !$0.isDefault }) else {
            return false
        }
        guard disableLocalCorrections(scopedTo: groupID) else { return false }
        var updatedGroups = cleanupGroups
        updatedGroups.remove(at: index)
        cleanupGroups = updatedGroups
        return true
    }

    private func disableLocalCorrections(scopedTo groupID: String) -> Bool {
        let disabledScopedRules = Self.disablingLocalCorrections(
            localCorrectionSnapshot.rules,
            scopedTo: groupID
        )
        guard disabledScopedRules != localCorrectionSnapshot.rules else { return true }
        do {
            try saveLocalCorrections(disabledScopedRules)
            return true
        } catch {
            return false
        }
    }

    func moveCleanupGroup(id groupID: String, toNonDefaultIndex targetIndex: Int) {
        guard groupID != CleanupGroup.defaultGroupID else { return }
        var nonDefaultGroups = cleanupGroups
            .filter { !$0.isDefault && $0.id != CleanupGroup.defaultGroupID }
            .sorted { $0.sortOrder < $1.sortOrder }
        guard let currentIndex = nonDefaultGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let group = nonDefaultGroups.remove(at: currentIndex)
        let boundedIndex = min(max(0, targetIndex), nonDefaultGroups.count)
        nonDefaultGroups.insert(group, at: boundedIndex)
        var reorderedGroups = [defaultCleanupGroup]
        for index in nonDefaultGroups.indices {
            nonDefaultGroups[index].sortOrder = index + 1
            nonDefaultGroups[index].updatedAt = Date()
            reorderedGroups.append(nonDefaultGroups[index])
        }
        cleanupGroups = reorderedGroups
    }

    func addAppMatcher(_ matcher: CleanupAppMatcher, toCleanupGroupID groupID: String) {
        var updatedGroups = cleanupGroups
        guard let normalizedMatcher = matcher.normalized(),
              let matcherKey = normalizedMatcher.membershipKey else { return }
        guard let index = updatedGroups.firstIndex(where: { $0.id == groupID }) else { return }
        for groupIndex in updatedGroups.indices {
            updatedGroups[groupIndex].appMatchers.removeAll { $0.membershipKey == matcherKey }
        }
        updatedGroups[index].appMatchers.append(normalizedMatcher)
        updatedGroups[index].updatedAt = Date()
        cleanupGroups = updatedGroups
    }

    func removeAppMatcher(membershipKey: String, fromCleanupGroupID groupID: String) {
        guard !membershipKey.isEmpty else { return }
        var updatedGroups = cleanupGroups
        guard let index = updatedGroups.firstIndex(where: { $0.id == groupID }) else { return }
        updatedGroups[index].appMatchers.removeAll { $0.membershipKey == membershipKey }
        updatedGroups[index].updatedAt = Date()
        cleanupGroups = updatedGroups
    }

    @discardableResult
    func addVocabularyCorrection(
        writtenAs: String,
        correctVersion: String,
        note: String? = nil,
        sourceRecordID: UUID? = nil,
        sourceAppName: String? = nil
    ) -> VocabularyCorrection? {
        let normalizedWrittenAs = writtenAs.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCorrectVersion = correctVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = Self.normalizedOptionalText(note)
        let normalizedSourceAppName = Self.normalizedOptionalText(sourceAppName)
        guard !normalizedWrittenAs.isEmpty,
              !normalizedCorrectVersion.isEmpty,
              normalizedWrittenAs != normalizedCorrectVersion else {
            return nil
        }

        if let existing = vocabularyCorrections.first(where: {
            $0.writtenAs.caseInsensitiveCompare(normalizedWrittenAs) == .orderedSame &&
                $0.correctVersion.caseInsensitiveCompare(normalizedCorrectVersion) == .orderedSame
        }) {
            return existing
        }

        let correction = VocabularyCorrection(
            writtenAs: normalizedWrittenAs,
            correctVersion: normalizedCorrectVersion,
            note: normalizedNote,
            sourceRecordID: sourceRecordID,
            sourceAppName: normalizedSourceAppName
        )
        do {
            if try !saveVocabularyCatalogIfActive(
                corrections: vocabularyCorrections + [correction],
                rules: localCorrectionSnapshot.rules
            ) {
                vocabularyCorrections.append(correction)
            }
        } catch {
            localCorrectionPersistenceError = "Could not save the Vocabulary correction. The previous catalog is still active."
            return nil
        }
        return correction
    }

    @discardableResult
    func updateVocabularyCorrection(
        id: UUID,
        writtenAs: String,
        correctVersion: String,
        note: String? = nil
    ) -> VocabularyCorrection? {
        guard let index = vocabularyCorrections.firstIndex(where: { $0.id == id }) else { return nil }
        let normalizedWrittenAs = writtenAs.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCorrectVersion = correctVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedWrittenAs.isEmpty,
              !normalizedCorrectVersion.isEmpty,
              normalizedWrittenAs != normalizedCorrectVersion else {
            return nil
        }
        if vocabularyCorrections.contains(where: {
            $0.id != id &&
                $0.writtenAs.caseInsensitiveCompare(normalizedWrittenAs) == .orderedSame &&
                $0.correctVersion.caseInsensitiveCompare(normalizedCorrectVersion) == .orderedSame
        }) {
            return nil
        }

        var updatedRules = localCorrectionSnapshot.rules
        if let localIndex = updatedRules.firstIndex(where: {
            $0.id == Self.localRuleID(for: id)
        }) {
            let current = updatedRules[localIndex]
            updatedRules[localIndex] = LocalCorrectionRule(
                id: current.id,
                source: normalizedWrittenAs,
                replacement: normalizedCorrectVersion,
                group: current.group,
                enabled: current.enabled,
                caseSensitive: current.caseSensitive,
                matchPunctuationVariants: current.matchPunctuationVariants &&
                    LocalCorrectionEngine.supportsPunctuationVariants(normalizedWrittenAs)
            )
        }
        for suppressionIndex in updatedRules.indices where
            updatedRules[suppressionIndex].id.hasPrefix(Self.suppressionRulePrefix(for: id)) {
            let suppression = updatedRules[suppressionIndex]
            updatedRules[suppressionIndex] = LocalCorrectionRule(
                id: suppression.id,
                source: normalizedWrittenAs,
                replacement: normalizedWrittenAs,
                group: suppression.group,
                enabled: suppression.enabled,
                caseSensitive: suppression.caseSensitive,
                matchPunctuationVariants: suppression.matchPunctuationVariants &&
                    LocalCorrectionEngine.supportsPunctuationVariants(normalizedWrittenAs),
                suppressesGlobal: true
            )
        }
        var updatedCorrections = vocabularyCorrections
        updatedCorrections[index].writtenAs = normalizedWrittenAs
        updatedCorrections[index].correctVersion = normalizedCorrectVersion
        updatedCorrections[index].note = Self.normalizedOptionalText(note)
        updatedCorrections[index].updatedAt = Date()
        do {
            if try saveVocabularyCatalogIfActive(
                corrections: updatedCorrections,
                rules: updatedRules
            ) {
                return updatedCorrections[index]
            }
            if updatedRules != localCorrectionSnapshot.rules {
                try saveLocalCorrections(updatedRules)
            }
            vocabularyCorrections = updatedCorrections
            return updatedCorrections[index]
        } catch {
            localCorrectionPersistenceError = "Could not update the Vocabulary correction. The previous catalog is still active."
            return nil
        }
    }

    @discardableResult
    func deleteVocabularyCorrection(id: UUID) -> Bool {
        guard let correction = vocabularyCorrections.first(where: { $0.id == id }) else { return false }
        let ruleID = Self.localRuleID(for: id)
        let rule = localCorrectionSnapshot.rules.first(where: { $0.id == ruleID })
        let nextUndo = DeletedVocabularyCorrectionUndo(
            correction: correction,
            rule: rule,
            suppressions: localCorrectionSnapshot.rules.filter {
                $0.id.hasPrefix(Self.suppressionRulePrefix(for: id))
            }
        )
        let updatedCorrections = vocabularyCorrections.filter { $0.id != id }
        let updatedRules = localCorrectionSnapshot.rules.filter {
            $0.id != ruleID && !$0.id.hasPrefix(Self.suppressionRulePrefix(for: id))
        }
        do {
            if try !saveVocabularyCatalogIfActive(
                corrections: updatedCorrections,
                rules: updatedRules
            ) {
                if updatedRules != localCorrectionSnapshot.rules { try saveLocalCorrections(updatedRules) }
                vocabularyCorrections = updatedCorrections
            }
        } catch {
            localCorrectionPersistenceError = "Could not delete the Vocabulary correction. The previous catalog is still active."
            return false
        }
        deletedVocabularyCorrectionUndo = nextUndo
        Self.saveDeletedVocabularyCorrectionUndo(nextUndo)
        return true
    }

    @discardableResult
    func undoVocabularyCorrectionDeletion() -> Bool {
        guard let undo = deletedVocabularyCorrectionUndo else { return false }
        let correctionAlreadyPresent = vocabularyCorrections.contains { $0.id == undo.correction.id }
        guard correctionAlreadyPresent || !vocabularyCorrections.contains(where: {
            $0.writtenAs.caseInsensitiveCompare(undo.correction.writtenAs) == .orderedSame &&
                $0.correctVersion.caseInsensitiveCompare(undo.correction.correctVersion) == .orderedSame
        }) else {
            deletedVocabularyCorrectionUndo = nil
            Self.saveDeletedVocabularyCorrectionUndo(nil)
            return false
        }
        var updatedRules = localCorrectionSnapshot.rules
        let restoredRules = Self.reconciledLocalCorrectionRules(
            [undo.rule].compactMap { $0 } + (undo.suppressions ?? []),
            vocabularyCorrections: nil,
            availableGroupIDs: Set(cleanupGroups.filter(\.isEnabled).map(\.id))
        )
        for rule in restoredRules {
            if !Self.localCorrectionRulesAreByteEquivalent(
                localCorrectionSnapshot.rules.filter { $0.id == rule.id },
                [rule]
            ) {
                if let index = updatedRules.firstIndex(where: { $0.id == rule.id }) {
                    updatedRules[index] = rule
                } else {
                    updatedRules.append(rule)
                }
            }
        }
        var updatedCorrections = vocabularyCorrections
        if !correctionAlreadyPresent { updatedCorrections.append(undo.correction) }
        do {
            if try !saveVocabularyCatalogIfActive(
                corrections: updatedCorrections,
                rules: updatedRules
            ) {
                if updatedRules != localCorrectionSnapshot.rules {
                    try saveLocalCorrections(updatedRules)
                }
                vocabularyCorrections = updatedCorrections
            }
        } catch {
            localCorrectionPersistenceError = "Could not restore the Vocabulary correction. The previous catalog is still active."
            return false
        }
        deletedVocabularyCorrectionUndo = nil
        Self.saveDeletedVocabularyCorrectionUndo(nil)
        return true
    }

    @discardableResult
    func addVocabularyTerm(_ term: String, note: String? = nil, scopeID: String? = nil) -> VocabularyTerm? {
        let normalizedTerm = PreferredTermPolicy.normalized(term)
        guard PreferredTermPolicy.validPhrase(normalizedTerm) else {
            vocabularyTermPersistenceError = "Enter a term of up to 256 characters, without control characters."
            return nil
        }
        if let scopeID, !cleanupGroups.contains(where: { $0.id == scopeID && $0.isEnabled }) {
            vocabularyTermPersistenceError = "Choose an enabled Cleanup Group for this term."
            return nil
        }
        if let existing = vocabularyTerms.first(where: {
            $0.scopeID == scopeID && PreferredTermPolicy.identity($0.term) == PreferredTermPolicy.identity(normalizedTerm)
        }) { return existing }
        let vocabularyTerm = VocabularyTerm(term: normalizedTerm, note: Self.normalizedOptionalText(note), scopeID: scopeID)
        return saveVocabularyTerms(vocabularyTerms + [vocabularyTerm]) ? vocabularyTerm : nil
    }

    func deleteVocabularyTerm(id: UUID) {
        _ = saveVocabularyTerms(vocabularyTerms.filter { $0.id != id })
    }

    func customPrompt(for mode: TranscriptProcessingMode) -> String? {
        guard mode.normalizedActiveMode != .raw else {
            return nil
        }
        let trimmed = defaultCleanupGroup.customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    func resolvedPrompt(for mode: TranscriptProcessingMode) -> String {
        customPrompt(for: mode) ?? mode.defaultPrompt
    }

    func setCustomPrompt(_ prompt: String, for mode: TranscriptProcessingMode) {
        guard mode.normalizedActiveMode != .raw else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        customCleanupPrompt = trimmed
    }

    func resetCustomPrompt(for mode: TranscriptProcessingMode) {
        setCustomPrompt("", for: mode)
    }

    var customTranscriptionBaseURLValue: URL? {
        guard selectedTranscriptionProviderPresetID == .customOpenAICompatible
                || selectedTranscriptionProviderID == .openAICompatible else {
            return nil
        }
        let trimmed = customTranscriptionBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return nil
        }
        return url
    }

    var isSetupReady: Bool {
        areSystemPermissionsReady
            && apiKeyState == .ready
            && (!managedLocalRequested || managedLocalRuntime.session?.isRunning == true)
    }

    var areSystemPermissionsReady: Bool {
        accessibilityState == .ready
            && microphoneState == .ready
    }

    var needsSetupAttention: Bool {
        !isSetupReady
    }

    var isSetupCheckRunning: Bool {
        if case .running = setupCheckState { return true }
        return false
    }

    var isError: Bool {
        if case .error = status { return true }
        return false
    }

    var canStartRecordingControl: Bool {
        status == .idle && isSetupReady && !isSetupCheckRunning
    }

    var canStopRecordingControl: Bool {
        status == .recording
    }

    var canCancelRecordingControl: Bool {
        status == .startingRecording || status == .recording
    }

    var canCancelTranscriptionControl: Bool {
        status == .transcribing
    }

    var shouldShowFloatingStatus: Bool {
        guard !floatingStatusDismissed else { return false }
        // Recovery stays visible even when detailed routine feedback is disabled.
        if isError || transientResult == .clipboardFallback { return true }
        guard showFloatingStatus else { return false }
        if canCancelRecordingControl || status == .transcribing { return true }
        return floatingStatusTransientVisible && transientResult != nil
    }

    var shouldShowLiveAudioSignifier: Bool {
        guard !shouldShowFloatingStatus else { return false }
        if canCancelRecordingControl || status == .transcribing { return true }
        if transientResult != nil && !floatingStatusDismissed { return true }
        return showIdleIndicator && status == .idle
    }

    var recordingResultLabel: String {
        switch transientResult {
        case .pasted(let delivery): delivery.userMessage
        case .clipboardFallback: "Text copied to clipboard. Paste manually when ready."
        case nil: isSetupReady ? "Ready" : "Setup needed"
        }
    }

    var hotkeyDisplayName: String {
        switch hotkeyChoice {
        case .rightCommand: "Right Command"
        case .rightOption: "Right Option"
        case .globeFn: "Globe/Fn"
        case .custom: customHotkeyLabel.isEmpty ? "your shortcut" : customHotkeyLabel
        }
    }

    var dictationInstruction: String {
        recordingMode == .hold
            ? "Hold \(hotkeyDisplayName), speak, then release."
            : "Press \(hotkeyDisplayName) to start and again to stop."
    }

    var menuBarIcon: String {
        switch status {
        case .idle:
            if needsSetupAttention {
                return "exclamationmark.triangle.fill"
            }
            switch transientResult {
            case .pasted(let delivery):
                return delivery.resultSymbol
            case .clipboardFallback:
                return "clipboard"
            case nil:
                return "waveform"
            }
        case .startingRecording:
            return "mic"
        case .recording:
            return "waveform.circle.fill"
        case .transcribing:
            return transcribingIconFrame == 0 ? "ellipsis.circle" : "ellipsis.circle.fill"
        case .error:
            return "exclamationmark.triangle.fill"
        }
    }

    var statusText: String {
        switch status {
        case .idle: isSetupReady ? "Ready" : "Setup needed"
        case .startingRecording: "Opening microphone…"
        case .recording: "Recording..."
        case .transcribing: "Transcribing..."
        case .error(let msg): msg
        }
    }

    var formattedRecordingDuration: String {
        let seconds = Int(recordingDuration)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: - Recording time warning

    static let maxRecordingDuration: TimeInterval = 600
    static let warningThreshold: TimeInterval = 540

    var isApproachingTimeLimit: Bool {
        status == .recording && recordingDuration >= Self.warningThreshold
    }

    var remainingRecordingTime: TimeInterval {
        max(0, Self.maxRecordingDuration - recordingDuration)
    }

    var formattedRemainingTime: String {
        let remaining = Int(remainingRecordingTime)
        return "\(remaining / 60):\(String(format: "%02d", remaining % 60))"
    }

    func sessionPresentation(
        hotkeyLabel: String,
        hasRetryableFailure: Bool,
        hasLastSuccess: Bool
    ) -> SessionPresentation {
        switch status {
        case .idle:
            if let setupPresentation = setupSessionPresentation() {
                return setupPresentation
            }
            if let setupFailurePresentation = setupFailureSessionPresentation() {
                return setupFailurePresentation
            }
            if isNoAudioCapturedFeedback {
                return SessionPresentation(
                    title: noAudioCapturedTitle,
                    detail: noAudioCapturedDetail,
                    timerText: nil,
                    systemImage: "waveform.slash",
                    tone: .warning,
                    primaryAction: .openMicrophone
                )
            }
            switch transientResult {
            case .pasted(let delivery):
                return SessionPresentation(
                    title: lastPasteSummary ?? "Pasted",
                    detail: [
                        delivery.isVerified ? "Delivered" : "If text did not appear, copy your last result",
                        currentTargetDetail,
                        clipboardFeedback
                    ].compactMap { $0 }.joined(separator: " · "),
                    timerText: nil,
                    systemImage: delivery.resultSymbol,
                    tone: delivery.isVerified ? .success : .neutral,
                    primaryAction: hasLastSuccess ? (delivery.isVerified ? .pasteAgain : .copy) : nil
                )
            case .clipboardFallback:
                return SessionPresentation(
                    title: "Fallback: copied to clipboard",
                    detail: "Target unavailable; paste manually when ready",
                    timerText: nil,
                    systemImage: "clipboard",
                    tone: .warning,
                    primaryAction: hasLastSuccess ? .copy : nil
                )
            case nil:
                return SessionPresentation(
                    title: "Ready",
                    detail: "\(hotkeyLabel) · \(readyPasteDetail)",
                    timerText: nil,
                    systemImage: "waveform",
                    tone: .neutral,
                    primaryAction: nil
                )
            }
        case .startingRecording:
            return SessionPresentation(
                title: statusText,
                detail: recordingMode == .hold
                    ? "Release \(hotkeyLabel) to cancel"
                    : "Press \(hotkeyLabel) again to cancel",
                timerText: nil,
                systemImage: menuBarIcon,
                tone: .progress,
                primaryAction: nil
            )
        case .recording:
            let instruction = recordingMode == .hold
                ? "Release \(hotkeyLabel) to send"
                : "Press \(hotkeyLabel) again to stop"
            let target = capturedTargetName.map { "Target: \($0)" }
            return SessionPresentation(
                title: "Recording",
                detail: [target, effectiveTranscriptProcessingMode.displayName, instruction].compactMap { $0 }.joined(separator: " · "),
                timerText: formattedRecordingDuration,
                systemImage: "record.circle",
                tone: .active,
                primaryAction: nil
            )
        case .transcribing:
            return transcriptionSessionPresentation()
        case .error(let message):
            if recordingInputFailure?.message == message {
                return SessionPresentation(
                    title: message,
                    detail: "Retry or choose another microphone",
                    timerText: nil,
                    systemImage: "mic.slash",
                    tone: .warning,
                    primaryAction: nil
                )
            }
            return SessionPresentation(
                title: message,
                detail: errorDetail(for: message, hasRetryableFailure: hasRetryableFailure),
                timerText: nil,
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning,
                primaryAction: errorAction(for: message, hasRetryableFailure: hasRetryableFailure)
            )
        }
    }

    private var noAudioCapturedTitle: String {
        "No audio captured"
    }

    private var noAudioCapturedDetail: String {
        "Try a longer recording or check your microphone input"
    }

    private var isNoAudioCapturedFeedback: Bool {
        feedbackMessage == noAudioCapturedTitle
    }

    private var currentTargetDetail: String {
        capturedTargetName.map { "Target: \($0)" } ?? "Target: current app"
    }

    private var readyPasteDetail: String {
        if queuedPasteEnabled {
            return "Transcripts queue for later paste"
        }
        return asyncPasteEnabled ? "Paste target is captured when recording starts" : "Paste target is the current app"
    }

    private func setupSessionPresentation() -> SessionPresentation? {
        if accessibilityState != .ready {
            return SessionPresentation(
                title: "Setup needed",
                detail: setupDetail(
                    for: accessibilityState,
                    unknown: "Check Accessibility before recording",
                    needsAction: "Enable Accessibility before recording"
                ),
                timerText: nil,
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning,
                primaryAction: .openAccessibility
            )
        }
        if microphoneState != .ready {
            return SessionPresentation(
                title: "Setup needed",
                detail: setupDetail(
                    for: microphoneState,
                    unknown: "Check microphone access before recording",
                    needsAction: microphoneSetupActionDetail
                ),
                timerText: nil,
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning,
                primaryAction: microphoneState == .needsAction(Self.noMicrophoneDetectedMessage)
                    ? .openRecordingSettings : .openMicrophone
            )
        }
        if apiKeyState != .ready {
            return SessionPresentation(
                title: "Setup needed",
                detail: apiKeySetupDetail(),
                timerText: nil,
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning,
                primaryAction: selectedProviderUsesSharedApiKey ? .addKey : .retry
            )
        }
        return nil
    }

    private func setupFailureSessionPresentation() -> SessionPresentation? {
        guard case .failed(let message) = setupCheckState else { return nil }
        return SessionPresentation(
            title: "Setup check failed",
            detail: setupFailureDetail(for: message),
            timerText: nil,
            systemImage: "exclamationmark.triangle.fill",
            tone: .warning,
            primaryAction: setupFailureAction(for: message)
        )
    }

    private func setupFailureDetail(for message: String) -> String {
        if recordingInputFailure?.message == message { return message }
        if message == Self.noMicrophoneDetectedMessage { return "Connect a microphone and try again" }
        if message.localizedCaseInsensitiveContains("local whisper.cpp") {
            return "Start whisper-server on 127.0.0.1:8080, then run setup check again"
        }
        if message.localizedCaseInsensitiveContains("openai-compatible") {
            return "\(message). Check the base URL, server status, and model."
        }
        if message.localizedCaseInsensitiveContains("api key") {
            return "Add or update the \(selectedTranscriptionProvider.displayName) API key"
        }
        if message.localizedCaseInsensitiveContains("microphone") {
            if message == Self.microphonePromptTimedOutMessage {
                return Self.microphonePromptTimedOutMessage
            }
            return "Allow Microphone access or choose a working input device"
        }
        return message
    }

    private func setupFailureAction(for message: String) -> SessionAction? {
        if recordingInputFailure?.message == message { return nil }
        if message == Self.noMicrophoneDetectedMessage { return .openRecordingSettings }
        if message.localizedCaseInsensitiveContains("api key") {
            return .addKey
        }
        if message.localizedCaseInsensitiveContains("microphone") {
            return .openMicrophone
        }
        if message.localizedCaseInsensitiveContains("accessibility") {
            return .openAccessibility
        }
        return nil
    }

    private func apiKeySetupDetail() -> String {
        guard selectedProviderUsesSharedApiKey else {
            return "Check Local whisper.cpp server before recording"
        }
        return switch apiKeyState {
        case .unknown:
            selectedTranscriptionProvider.requiresAPIKey
                ? "Check \(selectedTranscriptionProvider.displayName) API key before recording"
                : "\(selectedTranscriptionProvider.displayName) API key is optional"
        case .needsAction(let message):
            message
        case .ready:
            ""
        }
    }

    private func setupDetail(
        for state: PermissionState,
        unknown: String,
        needsAction: String
    ) -> String {
        switch state {
        case .unknown:
            unknown
        case .needsAction:
            needsAction
        case .ready:
            ""
        }
    }

    private var microphoneSetupActionDetail: String {
        switch microphoneState {
        case .needsAction(let message):
            if message == Self.noMicrophoneDetectedMessage {
                return "Connect or select a working microphone before recording"
            }
            if message == Self.selectedMicrophoneUnavailableMessage {
                return "Choose Automatic or another available input before recording"
            }
            if message == Self.microphonePromptTimedOutMessage {
                return Self.microphonePromptTimedOutMessage
            }
            return "Allow microphone access before recording"
        case .unknown, .ready:
            return ""
        }
    }

    private func transcriptionSessionPresentation() -> SessionPresentation {
        switch transcriptionStage ?? .transcribingAudio {
        case .transcribingAudio:
            return SessionPresentation(
                title: "Transcribing",
                detail: transcriptionDetail,
                timerText: nil,
                systemImage: "waveform.badge.magnifyingglass",
                tone: .progress,
                primaryAction: nil
            )
        case .cleaningTranscript:
            return SessionPresentation(
                title: "Cleaning up",
                detail: "\(selectedTranscriptCleanupProvider.model) · \(transcriptProcessingMode.displayName) · \(currentTargetDetail)",
                timerText: nil,
                systemImage: "sparkles",
                tone: .progress,
                primaryAction: nil
            )
        case .pasting:
            return SessionPresentation(
                title: "Pasting",
                detail: capturedTargetName.map { "Target: \($0)" } ?? "Inserting into current app",
                timerText: nil,
                systemImage: "arrow.down.doc",
                tone: .progress,
                primaryAction: nil
            )
        }
    }

    private var transcriptionDetail: String {
        let baseDetail: String
        switch effectiveTranscriptProcessingMode {
        case .raw:
            baseDetail = "\(selectedTranscriptionProvider.displayName) · \(selectedTranscriptionModel)"
        case .cleanUp, .rewriteClearly, .bulletize, .numbered, .summarize:
            baseDetail = "\(selectedTranscriptionProvider.displayName) · \(effectiveTranscriptProcessingMode.displayName) next"
        }
        return "\(baseDetail) · \(currentTargetDetail)"
    }

    private func errorDetail(for message: String, hasRetryableFailure: Bool) -> String {
        if message == Self.noMicrophoneDetectedMessage { return "Connect a microphone and try again" }
        if message.localizedCaseInsensitiveContains("cannot reach local whisper.cpp")
            || message.localizedCaseInsensitiveContains("could not reach local whisper.cpp") {
            return "Start whisper-server on 127.0.0.1:8080, then try again"
        }
        if message.localizedCaseInsensitiveContains("cannot reach custom openai-compatible")
            || message.localizedCaseInsensitiveContains("could not reach custom openai-compatible")
            || message.localizedCaseInsensitiveContains("invalid provider url") {
            return "Check the transcription server URL in Settings, then try again"
        }
        if message.localizedCaseInsensitiveContains("api key") {
            guard selectedProviderUsesSharedApiKey else {
                return "Start Local whisper.cpp server and test the connection"
            }
            return selectedTranscriptionProvider.requiresAPIKey
                ? "Add a \(selectedTranscriptionProvider.displayName) API key to transcribe"
                : "\(selectedTranscriptionProvider.displayName) API key is optional"
        }
        if message.localizedCaseInsensitiveContains("accessibility") {
            return "Enable \(AppBrand.name) in Privacy & Security"
        }
        if message.localizedCaseInsensitiveContains("microphone") {
            return "Check Microphone privacy or audio input"
        }
        return hasRetryableFailure ? "Audio saved · Retry transcription" : "Open History for details"
    }

    static func accessibilityRecoveryDetail(isDebugBuild: Bool) -> String {
        if isDebugBuild {
            return "Xcode builds have a separate Accessibility identity. Run Foil Dev from Applications. If Foil Dev is already enabled but still fails, remove its old entry and reopen it."
        }
        return "Enable \(AppBrand.name) in Accessibility. Return to \(AppBrand.name). If it is already enabled but still fails, remove the old \(AppBrand.name) entry, quit, and reopen \(AppBrand.name)."
    }

    private func errorAction(for message: String, hasRetryableFailure: Bool) -> SessionAction? {
        if message == Self.noMicrophoneDetectedMessage { return .openRecordingSettings }
        if message.localizedCaseInsensitiveContains("api key") {
            return .addKey
        }
        if message.localizedCaseInsensitiveContains("accessibility") {
            return .openAccessibility
        }
        if message.localizedCaseInsensitiveContains("microphone") {
            return .openMicrophone
        }
        return hasRetryableFailure ? .retry : nil
    }

    init(
        localPairingBridgeService: LocalPairingBridgeService? = nil,
        managedModelRoot: URL? = nil,
        managedModelStore: ManagedLocalModelStore? = nil,
        localCorrectionStore: LocalCorrectionStore? = nil,
        vocabularyCatalogStore: VocabularyCatalogStore? = nil,
        agentAccessDefaults: UserDefaults? = nil,
        initialDefaultsOverride: UserDefaults? = nil
    ) {
        let resolvedDefaults = initialDefaultsOverride ?? Self.defaults
        self.localPairingBridgeService = localPairingBridgeService ?? LocalPairingBridgeService()
        self.localCorrectionStore = localCorrectionStore ?? LocalCorrectionStore()
        self.vocabularyCorrectionCoordinator = nil
        self.preferenceDefaults = resolvedDefaults
        self.agentAccessDefaults = agentAccessDefaults ?? resolvedDefaults

        let defaults = resolvedDefaults
        var persistedPresetRawValue = defaults
            .persistentDomain(forName: Self.defaultsDomainName)?["transcriptionProviderPreset"] as? String
        if ProcessInfo.processInfo.arguments.contains("--reset-defaults") {
            for key in [
                "onboardingStep",
                "soundEffectsEnabled",
                "recordingEndSoundCue",
                "transcriptionProvider",
                "transcriptionProviderPreset",
                "whisperModel",
                "localWhisperSetupModel",
            "autoStartLocalWhisperServer",
                "managedLocalRequested",
                "managedLocalEnabled",
                "customTranscriptionBaseURL",
                "customTranscriptionModel",
                "audioFormat",
                "keepOnClipboard",
                "showLiveFeedbackHUD",
                "showFloatingStatus",
                "showIdleIndicator",
                "asyncPasteEnabled",
                "queuedPasteEnabled",
                "queuedPasteMode",
                "experimentalSkyLightPasteEnabled",
                "pauseBrowserMediaWhileRecording",
                "localBridgeEnabled",
                "mockTranscriptionEnabled",
                "recordingMode",
                "hotkeyChoice",
                "customHotkeyKeyCode",
                "customHotkeyModifiers",
                "customHotkeyLabel",
                "language",
                "transcriptProcessingMode",
                "transcriptCleanupModel",
                "transcriptCleanupProvider",
                "customTranscriptCleanupBaseURL",
                "customTranscriptCleanupModel",
                "customCleanupPrompt.cleanUp",
                "customCleanupPrompt.rewriteClearly",
                "customCleanupPrompt.bulletize",
                "customCleanupPrompt.numbered",
                "customCleanupPrompt.summarize",
                "transcriptCleanupPreferredTerms",
                Self.vocabularyCorrectionsKey,
                Self.deletedVocabularyCorrectionUndoKey,
                Self.vocabularyTermsKey,
                Self.cleanupGroupsKey,
                Self.usageMetricsEnabledKey,
                Self.agentAccessEnabledKey,
                "selectedInputDeviceUID"
            ] {
                defaults.removeObject(forKey: key)
            }
            persistedPresetRawValue = nil
        }

        let storedProviderChoices = defaults.persistentDomain(forName: Self.defaultsDomainName) ?? [:]
        wasProviderConfiguredAtLaunch = storedProviderChoices["transcriptionProviderPreset"] != nil
            || storedProviderChoices["transcriptionProvider"] != nil
        defaults.register(defaults: [
            "soundEffectsEnabled": true,
            "recordingEndSoundCue": RecordingSoundCue.defaultEnd.rawValue,
            "transcriptionProvider": TranscriptionProviderID.groq.rawValue,
            "transcriptionProviderPreset": TranscriptionProviderPresetID.groq.rawValue,
            "whisperModel": "whisper-large-v3-turbo",
            "localWhisperSetupModel": LocalWhisperSetupModel.recommendedDefaultID.rawValue,
            "autoStartLocalWhisperServer": true,
            "customTranscriptionBaseURL": "http://127.0.0.1:8080/v1",
            "customTranscriptionModel": "whisper-1",
            "audioFormat": "m4a",
            "keepOnClipboard": false,
            "showFloatingStatus": false,
            "showIdleIndicator": false,
            "asyncPasteEnabled": false,
            "queuedPasteEnabled": false,
            "queuedPasteMode": QueuedPasteMode.stepThrough.rawValue,
            Self.usageMetricsEnabledKey: true,
            "experimentalSkyLightPasteEnabled": false,
            "pauseBrowserMediaWhileRecording": false,
            "localBridgeEnabled": false,
            "mockTranscriptionEnabled": false,
            "recordingMode": "hold",
            "hotkeyChoice": "rightCommand",
            "language": "auto",
            "transcriptProcessingMode": "raw",
            "transcriptCleanupModel": "llama-3.1-8b-instant",
            "openAITranscriptCleanupModel": "gpt-5.4-mini",
            "transcriptCleanupProvider": "groq",
            "customTranscriptCleanupBaseURL": "http://127.0.0.1:11434/v1",
            "customTranscriptCleanupModel": "llama3.1:8b",
            "customCleanupPrompt.cleanUp": "",
            "customCleanupPrompt.rewriteClearly": "",
            "customCleanupPrompt.bulletize": "",
            "customCleanupPrompt.numbered": "",
            "customCleanupPrompt.summarize": "",
            "transcriptCleanupPreferredTerms": "",
            Self.agentAccessEnabledKey: false
        ])
        self.agentAccessDefaults.register(defaults: [Self.agentAccessEnabledKey: false])

        onboardingStep = min(max(Self.defaults.integer(forKey: "onboardingStep"), 0), 4)
        // Load persisted values into stored properties.
        // didSet does NOT fire during init, so no redundant writes.
        soundEffectsEnabled = defaults.bool(forKey: "soundEffectsEnabled")
        recordingEndSoundCue = RecordingSoundCue(rawValue: defaults.string(forKey: "recordingEndSoundCue") ?? "")
            ?? .defaultEnd
        let persistedProviderID = TranscriptionProviderID(rawValue: defaults.string(forKey: "transcriptionProvider") ?? "") ?? .groq
        let persistedPresetID: TranscriptionProviderPresetID
        if let rawPreset = persistedPresetRawValue,
           let preset = TranscriptionProviderPresetID(rawValue: rawPreset) {
            persistedPresetID = preset
        } else {
            persistedPresetID = Self.defaultPresetID(for: persistedProviderID)
        }
        isSynchronizingProviderSelection = true
        selectedTranscriptionProviderID = persistedProviderID
        selectedTranscriptionProviderPresetID = persistedPresetID
        isSynchronizingProviderSelection = false
        selectedModel = defaults.string(forKey: "whisperModel") ?? "whisper-large-v3-turbo"
        localWhisperSetupModelID = LocalWhisperSetupModelID(
            rawValue: defaults.string(forKey: "localWhisperSetupModel") ?? ""
        ) ?? .baseEN
        autoStartLocalWhisperServer = defaults.bool(forKey: "autoStartLocalWhisperServer")
        managedLocalEnabled = defaults.bool(forKey: "managedLocalEnabled")
        managedLocalRequested = defaults.object(forKey: "managedLocalRequested") == nil
            ? managedLocalEnabled : defaults.bool(forKey: "managedLocalRequested")
        customTranscriptionBaseURL = defaults.string(forKey: "customTranscriptionBaseURL") ?? "http://127.0.0.1:8080/v1"
        customTranscriptionModel = defaults.string(forKey: "customTranscriptionModel") ?? "whisper-1"
        selectedAudioFormat = AudioFormat(rawValue: defaults.string(forKey: "audioFormat") ?? "") ?? .m4a
        selectedLanguage = Language(rawValue: defaults.string(forKey: "language") ?? "") ?? .auto
        let persistedTranscriptProcessingMode = TranscriptProcessingMode(
            rawValue: defaults.string(forKey: "transcriptProcessingMode") ?? ""
        ) ?? .raw
        transcriptProcessingMode = persistedTranscriptProcessingMode.normalizedActiveMode
        if persistedTranscriptProcessingMode != transcriptProcessingMode {
            defaults.set(transcriptProcessingMode.rawValue, forKey: "transcriptProcessingMode")
        }
        transcriptCleanupModel = defaults.string(forKey: "transcriptCleanupModel") ?? "llama-3.1-8b-instant"
        openAITranscriptCleanupModel = defaults.string(forKey: "openAITranscriptCleanupModel") ?? "gpt-5.4-mini"
        transcriptCleanupProviderID = TranscriptCleanupProviderID(
            rawValue: defaults.string(forKey: "transcriptCleanupProvider") ?? ""
        ) ?? .groq
        customTranscriptCleanupBaseURL = defaults.string(forKey: "customTranscriptCleanupBaseURL")
            ?? "http://127.0.0.1:11434/v1"
        customTranscriptCleanupModel = defaults.string(forKey: "customTranscriptCleanupModel") ?? "llama3.1:8b"
        customCleanupPrompt = defaults.string(forKey: "customCleanupPrompt.cleanUp") ?? ""
        customRewritePrompt = defaults.string(forKey: "customCleanupPrompt.rewriteClearly") ?? ""
        customBulletPrompt = defaults.string(forKey: "customCleanupPrompt.bulletize") ?? ""
        customNumberedPrompt = defaults.string(forKey: "customCleanupPrompt.numbered") ?? ""
        customSummaryPrompt = defaults.string(forKey: "customCleanupPrompt.summarize") ?? ""
        let loadedVocabularyCorrections = Self.loadVocabularyCorrections()
        vocabularyCorrections = loadedVocabularyCorrections.corrections
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.processName == "xctest"
        let shouldActivateVocabularyCatalog = vocabularyCatalogStore != nil
            || !isUnitTestHost
            || ProcessInfo.processInfo.arguments.contains("--ui-testing")
        if shouldActivateVocabularyCatalog {
            let catalogStore = vocabularyCatalogStore ?? VocabularyCatalogStore(
                fileURL: self.localCorrectionStore.fileURL
                    .deletingLastPathComponent()
                    .appendingPathComponent(VocabularyCatalogStore.fileName)
            )
            vocabularyCorrectionCoordinator = VocabularyCorrectionCoordinator(
                store: catalogStore,
                legacyVocabularyData: defaults.data(forKey: Self.vocabularyCorrectionsKey),
                legacyLocalCorrectionsData: try? Data(contentsOf: self.localCorrectionStore.fileURL),
                legacyTermsData: defaults.data(forKey: Self.vocabularyTermsKey),
                legacyPreferredTermsText: defaults.string(forKey: "transcriptCleanupPreferredTerms")
            )
        }
        deletedVocabularyCorrectionUndo = Self.loadDeletedVocabularyCorrectionUndo()
        let storedVocabularyTerms = defaults.data(forKey: Self.vocabularyTermsKey)
            .flatMap { try? JSONDecoder().decode([VocabularyTerm].self, from: $0) } ?? []
        vocabularyTerms = storedVocabularyTerms.isEmpty
            ? Self.vocabularyTerms(
                from: Self.normalizedPreferredTerms(from: defaults.string(forKey: "transcriptCleanupPreferredTerms") ?? ""),
                preserving: []
            )
            : storedVocabularyTerms
        cleanupGroups = Self.loadCleanupGroups(
            legacyProcessingMode: transcriptProcessingMode,
            legacyCleanupProviderID: transcriptCleanupProviderID,
            legacyGroqModel: transcriptCleanupModel,
            legacyOpenAIModel: openAITranscriptCleanupModel,
            legacyCustomModel: customTranscriptCleanupModel,
            legacyCustomBaseURL: customTranscriptCleanupBaseURL,
            legacyCustomPrompt: customCleanupPrompt
        )
        syncLegacyCleanupFieldsFromDefaultGroup()
        keepOnClipboard = defaults.bool(forKey: "keepOnClipboard")
        usageMetricsEnabled = defaults.bool(forKey: Self.usageMetricsEnabledKey)
        agentAccessEnabled = self.agentAccessDefaults.bool(forKey: Self.agentAccessEnabledKey)
        showFloatingStatus = defaults.bool(forKey: "showFloatingStatus")
        showIdleIndicator = defaults.bool(forKey: "showIdleIndicator")
        asyncPasteEnabled = defaults.bool(forKey: "asyncPasteEnabled")
        queuedPasteEnabled = defaults.bool(forKey: "queuedPasteEnabled")
        queuedPasteMode = QueuedPasteMode(rawValue: defaults.string(forKey: "queuedPasteMode") ?? "") ?? .stepThrough
        experimentalSkyLightPasteEnabled = defaults.bool(forKey: "experimentalSkyLightPasteEnabled")
        pauseBrowserMediaWhileRecording = defaults.bool(forKey: "pauseBrowserMediaWhileRecording")
        localBridgeEnabled = defaults.bool(forKey: "localBridgeEnabled")
        self.localPairingBridgeService.setEnabled(
            localBridgeEnabled,
            appState: self,
            deviceName: Self.localBridgeDeviceName
        )
        if localBridgeEnabled {
            syncLocalBridgePresentationAfterEnable()
        } else {
            localBridgeStatusMessage = "Local bridge off"
        }
        #if DEBUG
        mockTranscriptionEnabled = defaults.bool(forKey: "mockTranscriptionEnabled")
        #endif
        recordingMode = HotkeyMonitor.RecordingMode(rawValue: defaults.string(forKey: "recordingMode") ?? "") ?? .hold
        hotkeyChoice = HotkeyMonitor.HotkeyChoice(rawValue: defaults.string(forKey: "hotkeyChoice") ?? "") ?? .rightCommand
        customHotkeyKeyCode = UInt16(defaults.integer(forKey: "customHotkeyKeyCode"))
        customHotkeyModifiers = UInt64(bitPattern: Int64(defaults.integer(forKey: "customHotkeyModifiers")))
        customHotkeyLabel = defaults.string(forKey: "customHotkeyLabel") ?? ""
        selectedInputDeviceUID = Self.defaults.string(forKey: "selectedInputDeviceUID")
        isSynchronizingProviderSelection = true
        selectedTranscriptionProviderID = selectedTranscriptionProviderPreset.providerID
        isSynchronizingProviderSelection = false
        syncCleanupProviderWithTranscriptionPreset()
        managedDictationLanguage = ManagedDictationLanguage(rawValue:
            defaults.string(forKey: "managedDictationLanguage") ?? "") ?? .unanswered
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = managedModelRoot ?? support
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.neonwatty.Foil")
            .appendingPathComponent("ManagedModels")
        do {
            managedLocalModels = ManagedLocalModelCoordinator(runtime: managedLocalRuntime,
                store: try managedModelStore ?? ManagedLocalModelStore(root: root))
        } catch { managedLocalRestoreError = error.localizedDescription }
        do {
            if let vocabularyCorrectionCoordinator {
                let loaded = try vocabularyCorrectionCoordinator.activate()
                publishVocabularyCatalog(loaded)
                localCorrectionPersistenceError = nil
            } else {
                let loaded = try self.localCorrectionStore.loadCompiled()
                let reconciledRules = Self.reconciledLocalCorrectionRules(
                    loaded.snapshot.rules,
                    vocabularyCorrections: loadedVocabularyCorrections.canReconcile
                        ? vocabularyCorrections
                        : nil,
                    availableGroupIDs: Set(cleanupGroups.filter(\.isEnabled).map(\.id))
                )
                if Self.localCorrectionRulesAreByteEquivalent(reconciledRules, loaded.snapshot.rules) {
                    localCorrectionSnapshot = loaded.snapshot
                    compiledLocalCorrections = loaded.compiled
                } else {
                    let saved = try self.localCorrectionStore.save(
                        rules: reconciledRules,
                        isEnabled: loaded.snapshot.isEnabled,
                        expectedSnapshot: loaded.snapshot
                    )
                    localCorrectionSnapshot = saved.snapshot
                    compiledLocalCorrections = saved.compiled
                }
                localCorrectionPersistenceError = nil
            }
        } catch {
            if error as? VocabularyCatalogStoreError == .writeFailed,
               let recovered = try? vocabularyCorrectionCoordinator?.readOnlyMigrationRecovery() {
                publishVocabularyCatalog(recovered)
                let message = "Vocabulary migration could not be saved. Existing terms and corrections remain available; resolve the catalog error and restart Foil before editing Vocabulary."
                vocabularyTermPersistenceError = message
                localCorrectionPersistenceError = message
            } else {
                if vocabularyCorrectionCoordinator != nil {
                    vocabularyTerms = []
                    vocabularyTermPersistenceError = "Vocabulary could not be loaded. Stored files were left unchanged; resolve the catalog error before editing terms."
                }
                localCorrectionSnapshot = LocalCorrectionSnapshot()
                compiledLocalCorrections = try! LocalCorrectionEngine.compile([])
                if error as? VocabularyCatalogStoreError == .legacySourcesChanged {
                    vocabularyCorrections = []
                    localCorrectionPersistenceError = "Vocabulary changed in an older Foil version. Both copies were left unchanged; reconcile them before using local corrections."
                } else {
                    localCorrectionPersistenceError = "Local corrections could not be read, so they are off. The existing file was left unchanged."
                }
            }
        }
    }

    private static func defaultPresetID(for providerID: TranscriptionProviderID) -> TranscriptionProviderPresetID {
        switch providerID {
        case .groq:
            .groq
        case .openAI:
            .openAIWhisper
        case .openAICompatible:
            .customOpenAICompatible
        }
    }

    private static func normalizedPreferredTerms(from text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { term in
                let key = term.lowercased()
                guard !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }
    }

    private static func normalizedOptionalText(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func localRuleID(for vocabularyCorrectionID: UUID) -> String {
        "vocabulary:\(vocabularyCorrectionID.uuidString.lowercased())"
    }

    private static func suppressionRulePrefix(for vocabularyCorrectionID: UUID) -> String {
        "suppression:\(vocabularyCorrectionID.uuidString.lowercased()):"
    }

    private static func suppressionRuleID(for vocabularyCorrectionID: UUID, groupID: String) -> String {
        suppressionRulePrefix(for: vocabularyCorrectionID) + groupID
    }

    private static func reconciledLocalCorrectionRules(
        _ rules: [LocalCorrectionRule],
        vocabularyCorrections: [VocabularyCorrection]?,
        availableGroupIDs: Set<String>
    ) -> [LocalCorrectionRule] {
        let correctionsByRuleID = vocabularyCorrections.map {
            Dictionary(uniqueKeysWithValues: $0.map { (localRuleID(for: $0.id), $0) })
        }
        return rules.compactMap { rule in
            var reconciledRule = rule
            if rule.id.hasPrefix("vocabulary:"), let correctionsByRuleID {
                guard let correction = correctionsByRuleID[rule.id] else { return nil }
                if !Self.stringsAreByteEquivalent(rule.source, correction.writtenAs) ||
                    !Self.stringsAreByteEquivalent(rule.replacement, correction.correctVersion) {
                    reconciledRule = LocalCorrectionRule(
                        id: rule.id,
                        source: correction.writtenAs,
                        replacement: correction.correctVersion,
                        group: rule.group,
                        enabled: rule.enabled,
                        caseSensitive: rule.caseSensitive,
                        matchPunctuationVariants: rule.matchPunctuationVariants &&
                            LocalCorrectionEngine.supportsPunctuationVariants(correction.writtenAs),
                        suppressesGlobal: rule.suppressesGlobal
                    )
                }
            }
            if rule.id.hasPrefix("suppression:"), let vocabularyCorrections {
                let suffix = String(rule.id.dropFirst("suppression:".count))
                guard let separator = suffix.firstIndex(of: ":"),
                      let correctionID = UUID(uuidString: String(suffix[..<separator])),
                      let correction = vocabularyCorrections.first(where: { $0.id == correctionID }),
                      let groupID = rule.group,
                      String(suffix[suffix.index(after: separator)...]) == groupID else { return nil }
                if rule.source != correction.writtenAs || rule.replacement != correction.writtenAs ||
                   !rule.suppressesGlobal {
                    reconciledRule = LocalCorrectionRule(
                        id: rule.id,
                        source: correction.writtenAs,
                        replacement: correction.writtenAs,
                        group: groupID,
                        enabled: rule.enabled,
                        caseSensitive: rule.caseSensitive,
                        matchPunctuationVariants: rule.matchPunctuationVariants &&
                            LocalCorrectionEngine.supportsPunctuationVariants(correction.writtenAs),
                        suppressesGlobal: true
                    )
                }
            }
            guard reconciledRule.enabled,
                  let groupID = reconciledRule.group,
                  !availableGroupIDs.contains(groupID) else {
                return reconciledRule
            }
            return LocalCorrectionRule(
                id: reconciledRule.id,
                source: reconciledRule.source,
                replacement: reconciledRule.replacement,
                group: reconciledRule.group,
                enabled: false,
                caseSensitive: reconciledRule.caseSensitive,
                matchPunctuationVariants: reconciledRule.matchPunctuationVariants,
                suppressesGlobal: reconciledRule.suppressesGlobal
            )
        }
    }

    private static func stringsAreByteEquivalent(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    private static func localCorrectionRulesAreByteEquivalent(
        _ lhs: [LocalCorrectionRule],
        _ rhs: [LocalCorrectionRule]
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            stringsAreByteEquivalent(left.id, right.id) &&
                stringsAreByteEquivalent(left.source, right.source) &&
                stringsAreByteEquivalent(left.replacement, right.replacement) &&
                left.enabled == right.enabled &&
                left.caseSensitive == right.caseSensitive &&
                left.matchPunctuationVariants == right.matchPunctuationVariants &&
                left.suppressesGlobal == right.suppressesGlobal &&
                optionalStringsAreByteEquivalent(left.group, right.group)
        }
    }

    private static func optionalStringsAreByteEquivalent(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case let (.some(left), .some(right)):
            stringsAreByteEquivalent(left, right)
        case (.none, .none):
            true
        default:
            false
        }
    }

    private static func disablingLocalCorrections(
        _ rules: [LocalCorrectionRule],
        scopedTo groupID: String
    ) -> [LocalCorrectionRule] {
        rules.compactMap { rule in
            if rule.group == groupID && rule.suppressesGlobal { return nil }
            guard rule.group == groupID, rule.enabled else { return rule }
            return LocalCorrectionRule(
                id: rule.id,
                source: rule.source,
                replacement: rule.replacement,
                group: rule.group,
                enabled: false,
                caseSensitive: rule.caseSensitive,
                matchPunctuationVariants: rule.matchPunctuationVariants,
                suppressesGlobal: rule.suppressesGlobal
            )
        }
    }

    private static func vocabularyTerms(from terms: [String], preserving existing: [VocabularyTerm]) -> [VocabularyTerm] {
        let byLowercase = Dictionary(uniqueKeysWithValues: existing.map { ($0.term.lowercased(), $0) })
        return terms.map { term in
            byLowercase[term.lowercased()] ?? VocabularyTerm(term: term)
        }
    }

    private static func loadVocabularyCorrections() -> (
        corrections: [VocabularyCorrection],
        canReconcile: Bool
    ) {
        guard let data = defaults.data(forKey: vocabularyCorrectionsKey) else {
            return ([], true)
        }
        guard let corrections = try? JSONDecoder().decode([VocabularyCorrection].self, from: data) else {
            return ([], false)
        }
        return (normalizedVocabularyCorrections(corrections), true)
    }

    private static func loadDeletedVocabularyCorrectionUndo() -> DeletedVocabularyCorrectionUndo? {
        guard let data = defaults.data(forKey: deletedVocabularyCorrectionUndoKey) else { return nil }
        return try? JSONDecoder().decode(DeletedVocabularyCorrectionUndo.self, from: data)
    }

    private static func saveVocabularyCorrections(_ corrections: [VocabularyCorrection]) {
        guard let data = try? JSONEncoder().encode(normalizedVocabularyCorrections(corrections)) else { return }
        defaults.set(data, forKey: vocabularyCorrectionsKey)
    }

    private static func saveDeletedVocabularyCorrectionUndo(_ undo: DeletedVocabularyCorrectionUndo?) {
        guard let undo else {
            defaults.removeObject(forKey: deletedVocabularyCorrectionUndoKey)
            return
        }
        guard let data = try? JSONEncoder().encode(undo) else { return }
        defaults.set(data, forKey: deletedVocabularyCorrectionUndoKey)
    }

    private static func loadCleanupGroups(
        legacyProcessingMode: TranscriptProcessingMode,
        legacyCleanupProviderID: TranscriptCleanupProviderID,
        legacyGroqModel: String,
        legacyOpenAIModel: String,
        legacyCustomModel: String,
        legacyCustomBaseURL: String,
        legacyCustomPrompt: String
    ) -> [CleanupGroup] {
        if let data = defaults.data(forKey: cleanupGroupsKey),
           let groups = try? JSONDecoder().decode([CleanupGroup].self, from: data),
           !groups.isEmpty {
            let normalized = CleanupGroupResolver.normalizedGroups(groups)
            saveCleanupGroups(normalized)
            return normalized
        }

        let cleanupModel: String
        switch legacyCleanupProviderID {
        case .none:
            cleanupModel = ""
        case .groq:
            cleanupModel = legacyGroqModel
        case .openAI:
            cleanupModel = legacyOpenAIModel
        case .customOpenAICompatibleChat:
            cleanupModel = legacyCustomModel
        }

        let defaultGroup = CleanupGroup.defaultGroup(
            processingMode: legacyProcessingMode,
            cleanupProviderID: legacyCleanupProviderID,
            cleanupModel: cleanupModel,
            customCleanupBaseURL: legacyCleanupProviderID == .customOpenAICompatibleChat ? legacyCustomBaseURL : nil,
            customPrompt: legacyCustomPrompt
        )
        let normalized = CleanupGroupResolver.normalizedGroups([defaultGroup])
        saveCleanupGroups(normalized)
        return normalized
    }

    private static func saveCleanupGroups(_ groups: [CleanupGroup]) {
        guard let data = try? JSONEncoder().encode(CleanupGroupResolver.normalizedGroups(groups)) else { return }
        defaults.set(data, forKey: cleanupGroupsKey)
    }

    private func updateDefaultCleanupGroupFromLegacySettings() {
        guard !isSynchronizingCleanupGroups, !cleanupGroups.isEmpty else { return }
        isSynchronizingCleanupGroups = true
        var updatedGroups = cleanupGroups
        let defaultIndex = updatedGroups.firstIndex(where: \.isDefault) ?? 0
        var defaultGroup = updatedGroups[defaultIndex]
        defaultGroup.processingMode = transcriptProcessingMode.normalizedActiveMode
        defaultGroup.cleanupProviderID = transcriptCleanupProviderID
        defaultGroup.cleanupModel = cleanupModel(for: transcriptCleanupProviderID)
        defaultGroup.customCleanupBaseURL = transcriptCleanupProviderID == .customOpenAICompatibleChat
            ? customTranscriptCleanupBaseURL
            : nil
        defaultGroup.customPrompt = customCleanupPrompt
        defaultGroup.updatedAt = Date()
        updatedGroups[defaultIndex] = defaultGroup
        cleanupGroups = CleanupGroupResolver.normalizedGroups(updatedGroups)
        Self.saveCleanupGroups(cleanupGroups)
        isSynchronizingCleanupGroups = false
    }

    private func syncLegacyCleanupFieldsFromDefaultGroup() {
        guard !cleanupGroups.isEmpty else { return }
        let group = defaultCleanupGroup
        transcriptProcessingMode = group.processingMode
        transcriptCleanupProviderID = group.cleanupProviderID
        switch group.cleanupProviderID {
        case .none:
            break
        case .groq:
            transcriptCleanupModel = group.cleanupModel
        case .openAI:
            openAITranscriptCleanupModel = group.cleanupModel
        case .customOpenAICompatibleChat:
            customTranscriptCleanupModel = group.cleanupModel
            customTranscriptCleanupBaseURL = group.customCleanupBaseURL ?? customTranscriptCleanupBaseURL
        }
        customCleanupPrompt = group.customPrompt ?? ""
    }

    private func cleanupModel(for providerID: TranscriptCleanupProviderID) -> String {
        switch providerID {
        case .none:
            defaultCleanupModel(for: providerID)
        case .groq:
            transcriptCleanupModel
        case .openAI:
            openAITranscriptCleanupModel
        case .customOpenAICompatibleChat:
            customTranscriptCleanupModel
        }
    }

    private static func normalizedVocabularyCorrections(_ corrections: [VocabularyCorrection]) -> [VocabularyCorrection] {
        var seen = Set<String>()
        var seenIDs = Set<UUID>()
        return corrections.compactMap { correction in
            let writtenAs = correction.writtenAs.trimmingCharacters(in: .whitespacesAndNewlines)
            let correctVersion = correction.correctVersion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !writtenAs.isEmpty,
                  !correctVersion.isEmpty,
                  writtenAs != correctVersion else {
                return nil
            }
            let key = "\(writtenAs.lowercased())\u{1f}\(correctVersion.lowercased())"
            guard !seen.contains(key), !seenIDs.contains(correction.id) else { return nil }
            seen.insert(key)
            seenIDs.insert(correction.id)
            var normalized = correction
            normalized.writtenAs = writtenAs
            normalized.correctVersion = correctVersion
            normalized.note = normalizedOptionalText(correction.note)
            normalized.sourceAppName = normalizedOptionalText(correction.sourceAppName)
            return normalized
        }
    }

    private func syncCleanupProviderWithTranscriptionPreset() {
        // Cleanup provider routing is independent from the STT provider.
    }

    private func handleTranscriptionProviderSelectionChanged() {
        managedLocalInventoryTask?.cancel()
        managedLocalModels?.cancel()
        if managedLocalRequested || managedLocalEnabled {
            managedLocalRequested = false
            deactivateManagedLocalModel()
        }
        syncCleanupProviderWithTranscriptionPreset()
        resetProviderConnectionTest()
        refreshApiKeyState()
        clearProviderScopedErrorPresentation()
    }

    private func clearProviderScopedErrorPresentation() {
        guard case .error = status else { return }
        clearError()
        transcriptionStage = nil
        feedbackMessage = nil
        clipboardFeedback = nil
        floatingStatusTransientVisible = false
    }

    func setStatus(_ newStatus: Status) {
        status = newStatus
        switch newStatus {
        case .idle:
            transcriptionStage = nil
            resetAudioLevels()
            break
        case .startingRecording, .recording:
            transcriptionStage = nil
            resetAudioLevels()
            floatingStatusDismissed = false
            floatingStatusTransientVisible = false
            transientResult = nil
            feedbackMessage = statusText
            lastPasteSummary = nil
            clipboardFeedback = nil
        case .transcribing:
            floatingStatusDismissed = false
            floatingStatusTransientVisible = false
            transcriptionStage = transcriptionStage ?? .transcribingAudio
            feedbackMessage = "Sending audio..."
        case .error(let message):
            transcriptionStage = nil
            resetAudioLevels()
            floatingStatusDismissed = false
            floatingStatusTransientVisible = false
            transientResult = nil
            feedbackMessage = message
        }
    }

    func showError(_ message: String) {
        status = .error(message)
        transcriptionStage = nil
        resetAudioLevels()
        feedbackMessage = message
        transientResult = nil
        floatingStatusDismissed = false
        floatingStatusTransientVisible = false
    }

    func recordNoAudioCaptured() {
        status = .idle
        transcriptionStage = nil
        resetAudioLevels()
        transientResult = nil
        feedbackMessage = noAudioCapturedTitle
        lastPasteSummary = nil
        clipboardFeedback = noAudioCapturedDetail
        floatingStatusDismissed = false
        floatingStatusTransientVisible = true
    }

    func updateAccessibilityState(
        isTrusted: Bool,
        message: String = "Enable Accessibility"
    ) {
        accessibilityState = isTrusted
            ? .ready
            : .needsAction(message)
    }

    func updateMicrophoneState(isReady: Bool, message: String = "Allow microphone access") {
        microphoneState = isReady ? .ready : .needsAction(message)
    }

    @discardableResult
    func recordInputStartFailure(
        device: AudioRecorder.AudioDevice?,
        authorizationStatus: AVAuthorizationStatus,
        availableInputs: [AudioRecorder.AudioDevice]
    ) -> String {
        switch authorizationStatus {
        case .denied, .restricted:
            clearRecordingInputFailure()
            let message = "Allow microphone access"
            updateMicrophoneState(isReady: false, message: message)
            return message
        case .notDetermined:
            clearRecordingInputFailure()
            microphoneState = .unknown
            return "Check microphone access"
        default:
            break
        }

        guard !availableInputs.isEmpty else {
            clearRecordingInputFailure()
            let message = Self.noMicrophoneDetectedMessage
            updateMicrophoneState(isReady: false, message: message)
            return message
        }

        let fallback = availableInputs.first { $0.transport == .builtIn && $0.uid != device?.uid }
        if authorizationStatus == .authorized { updateMicrophoneState(isReady: true) }
        let failure = RecordingInputFailure(device: device, builtInMicrophone: fallback)
        recordingInputFailure = failure
        return failure.message
    }

    func useBuiltInMicrophoneAfterFailure() {
        guard !isSetupCheckRunning, let device = recordingInputFailure?.builtInMicrophone else { return }
        selectedInputDeviceUID = device.uid
        clearRecordingInputFailure()
        feedbackMessage = "Foil will use \(device.name) for the next recording."
    }

    func clearRecordingInputFailure() {
        guard let failure = recordingInputFailure else { return }
        recordingInputFailure = nil
        if status == .error(failure.message) { clearError() }
        if feedbackMessage == failure.message { feedbackMessage = nil }
        if setupCheckState == .failed(failure.message) { setupCheckState = .idle }
    }

    private func recordingInputSelectionDidChange() {
        clearRecordingInputFailure()
        if case .passed = setupCheckState { setupCheckState = .idle }
    }

    func applySetupHealth(
        accessibilityTrusted: Bool,
        microphoneAuthorizationStatus: AVAuthorizationStatus
    ) {
        updateAccessibilityState(isTrusted: accessibilityTrusted)
        if accessibilityTrusted {
            clearResolvedAccessibilityWarnings()
        }
        switch microphoneAuthorizationStatus {
        case .authorized:
            updateMicrophoneState(isReady: true)
        case .denied, .restricted:
            clearRecordingInputFailure()
            updateMicrophoneState(isReady: false, message: "Allow microphone access")
        case .notDetermined:
            clearRecordingInputFailure()
            microphoneState = .unknown
        @unknown default:
            microphoneState = .unknown
        }
    }

    private func clearResolvedAccessibilityWarnings() {
        if case .error(let message) = status,
           message.caseInsensitiveCompare("Enable Accessibility in Settings") == .orderedSame {
            status = .idle
        }
        if case .failed(let message) = setupCheckState,
           message.caseInsensitiveCompare("Enable Accessibility") == .orderedSame {
            setupCheckState = .idle
        }
    }

    func applyInputDeviceHealth(
        availableInputDevices: [AudioRecorder.AudioDevice],
        selectedInputDeviceUID: String? = nil
    ) {
        guard microphoneState == .ready else { return }
        if availableInputDevices.isEmpty {
            updateMicrophoneState(isReady: false, message: Self.noMicrophoneDetectedMessage)
            return
        }
        if let selectedInputDeviceUID,
           !availableInputDevices.contains(where: { $0.uid == selectedInputDeviceUID }) {
            DiagnosticLog.write(
                "SetupHealth: selected microphone unavailable uid=\(selectedInputDeviceUID) fallbackAvailable=true"
            )
        }
    }

    func refreshApiKeyState() {
        if selectedTranscriptionProvider.requiresAPIKey {
            apiKeyState = hasApiKey ? .ready : .needsAction("Add \(selectedTranscriptionProvider.displayName) API key")
        } else {
            apiKeyState = .ready
        }
    }

    func resetProviderConnectionTest() {
        setProviderConnectionTestState(.idle, identity: nil)
    }

    func resetCleanupConnectionTest() {
        cleanupConnectionTestState = .idle
    }

    func beginLocalBridgePairing() {
        guard localBridgeEnabled else {
            localBridgeStatusMessage = "Turn on Local Bridge first"
            return
        }
        do {
            let session = try localPairingBridgeService.beginPairing()
            localBridgePairingSession = session
            localBridgePairingState = localPairingBridgeService.pairingState
            localBridgeStatusMessage = "Pairing code \(session.code)"
        } catch {
            localBridgeStatusMessage = "Pairing unavailable"
        }
    }

    func approveFixtureLocalBridgePairing() {
        guard localBridgeEnabled else {
            localBridgeStatusMessage = "Turn on Local Bridge first"
            return
        }
        guard localPairingBridgeService.activePairingSession != nil else {
            localBridgeStatusMessage = "Start Pair iPhone first"
            return
        }
        do {
            let peer = try localPairingBridgeService.approvePairing(
                iphonePeerID: "fixture-iphone-public-id",
                displayName: "Fixture iPhone"
            )
            localBridgeTrustedPeer = peer
            localBridgePairingSession = nil
            localBridgePairingState = localPairingBridgeService.pairingState
            localBridgeStatusMessage = "Paired with \(peer.displayName)"
        } catch {
            localBridgeStatusMessage = "Pairing approval unavailable"
        }
    }

    func revokeLocalBridgePairing() {
        guard localBridgeEnabled else {
            localBridgeStatusMessage = "Turn on Local Bridge first"
            return
        }
        localPairingBridgeService.revokePairing()
        localBridgePairingSession = nil
        localBridgeTrustedPeer = nil
        localBridgeLastReceipt = nil
        localBridgePairingState = localPairingBridgeService.pairingState
        localBridgeStatusMessage = "Pairing revoked"
    }

    func runFixtureLocalBridgeTranscription() {
        guard localBridgeEnabled else {
            localBridgeStatusMessage = "Turn on Local Bridge first"
            return
        }
        do {
            let request = LocalBridgeTranscriptionStart(
                requestID: "fixture-transcription-request",
                audio: LocalBridgeAudioDescriptor(
                    format: selectedAudioFormat.rawValue,
                    durationMilliseconds: 1_200,
                    byteCount: 12_288
                ),
                requestedRouteID: .macSelected,
                languageHint: selectedLanguage == .auto ? nil : selectedLanguage.rawValue,
                cleanupRouteID: .macDefault
            )
            let response = try localPairingBridgeService.handleMockTranscription(
                request,
                appState: self,
                macDeviceName: Host.current().localizedName ?? "This Mac"
            )
            switch response {
            case .complete(let complete):
                localBridgeLastReceipt = complete.routeReceipt
                localBridgeStatusMessage = "Mock request complete via \(complete.routeReceipt.routeDisplayName)"
            case .failed(let failure):
                localBridgeLastReceipt = failure.routeReceipt
                localBridgeStatusMessage = failure.error.displayMessage
            }
            localBridgePairingState = localPairingBridgeService.pairingState
        } catch LocalPairingBridgeServiceError.pairingRequired {
            localBridgeStatusMessage = "Pair iPhone and approve first"
        } catch {
            localBridgeStatusMessage = "Mock request unavailable"
        }
    }

    private func syncLocalBridgePresentationAfterEnable() {
        localBridgePairingState = localPairingBridgeService.pairingState
        localBridgeTrustedPeer = localPairingBridgeService.trustedPeer
        if let peer = localBridgeTrustedPeer {
            localBridgeStatusMessage = "Paired with \(peer.displayName)"
        } else {
            localBridgeStatusMessage = "Ready to pair"
        }
    }

    func testSelectedProviderConnection(
        service: TranscriptionService = TranscriptionService(),
        apiKey: String? = nil
    ) async {
        guard selectedTranscriptionProvider.id == .openAICompatible else {
            providerConnectionTestState = .warning("Connection test is only needed for custom or local providers.")
            return
        }

        if !selectedTranscriptionProvider.isManagedLocal,
           selectedTranscriptionProviderPresetID == .customOpenAICompatible,
           customTranscriptionBaseURLValue == nil {
            providerConnectionTestState = .failed("Invalid base URL. Use an http:// or https:// URL.")
            return
        }

        let identity = selectedProviderConnectionIdentity
        setProviderConnectionTestState(.running, identity: identity)
        let key = apiKey ?? selectedProviderApiKey
        do {
            let result = try await service
                .withProvider(selectedTranscriptionProvider)
                .validateProviderConfiguration(
                    apiKey: key,
                    requiredModels: [selectedTranscriptionModel]
                )
            #if DEBUG
            if let providerConnectionValidationDidComplete { await providerConnectionValidationDidComplete() }
            #endif
            switch result {
            case .modelsValidated:
                guard selectedProviderConnectionIdentity == identity else { return }
                if identity.mode == .managedLocal {
                    guard let activeID = managedLocalModels?.activeID else { return }
                    setProviderConnectionTestState(.succeeded(
                        "Owned local session ready. \(ManagedLocalPresentation.name(for: activeID)) is active at \(ManagedLocalPresentation.serviceAddress)."
                    ), identity: identity)
                } else {
                    setProviderConnectionTestState(.succeeded(
                        "Server reachable. Model \(selectedTranscriptionModel) is available."
                    ), identity: identity)
                }
            case .reachableWithoutModelValidation:
                guard selectedProviderConnectionIdentity == identity else { return }
                guard identity.mode != .managedLocal else { return }
                setProviderConnectionTestState(localWhisperModelStatusWithoutServerModelList,
                                               identity: identity)
            }
        } catch TranscriptionService.TranscriptionError.modelUnavailable(let model) {
            guard selectedProviderConnectionIdentity == identity else { return }
            setProviderConnectionTestState(.failed("Server reachable, but model \(model) was not listed."),
                                           identity: identity)
        } catch TranscriptionService.TranscriptionError.invalidProviderURL {
            guard selectedProviderConnectionIdentity == identity else { return }
            setProviderConnectionTestState(.failed("Invalid base URL. Use an http:// or https:// URL."),
                                           identity: identity)
        } catch is URLError {
            guard selectedProviderConnectionIdentity == identity else { return }
            setProviderConnectionTestState(.failed(providerConnectionUnreachableMessage), identity: identity)
        } catch {
            guard selectedProviderConnectionIdentity == identity else { return }
            setProviderConnectionTestState(.failed("Connection test failed: \(error.localizedDescription)"),
                                           identity: identity)
        }
    }

    private func setProviderConnectionTestState(_ state: ProviderConnectionTestState,
                                                identity: ProviderConnectionIdentity?) {
        providerConnectionTestBackingState = state
        providerConnectionTestIdentity = state == .idle ? nil : identity
    }

    private struct ProviderConnectionIdentity: Equatable {
        let mode: EffectiveTranscriptionMode
        let preset: TranscriptionProviderPresetID
        let baseURL: String?
        let model: String
        let managedSessionID: UUID?
    }

    private var selectedProviderConnectionIdentity: ProviderConnectionIdentity {
        ProviderConnectionIdentity(
            mode: effectiveTranscriptionMode,
            preset: selectedTranscriptionProviderPresetID,
            baseURL: selectedTranscriptionProvider.baseURL.absoluteString,
            model: selectedTranscriptionModel,
            managedSessionID: managedLocalRuntime.session?.isRunning == true
                ? managedLocalRuntime.session?.id : nil
        )
    }

    private var localWhisperModelStatusWithoutServerModelList: ProviderConnectionTestState {
        guard selectedTranscriptionProviderPresetID == .localWhisperCPP else {
            return .warning("Server reachable. Model availability was not checked.")
        }
        guard let activeLocalWhisperModelID else {
            let selectedModel = LocalWhisperSetupModel.option(id: localWhisperSetupModelID)
            return .warning(
                "Server reachable. Selected: \(selectedModel.displayName). whisper.cpp does not report its loaded model, so Foil cannot verify an externally started server."
            )
        }
        let model = LocalWhisperSetupModel.option(id: activeLocalWhisperModelID)
        return .succeeded("Server reachable. Foil is using \(model.displayName) (\(model.ggmlFilename)).")
    }

    func testSelectedCleanupProviderConnection(
        service: TranscriptionService = TranscriptionService(),
        apiKey: String? = nil
    ) async {
        let provider = selectedTranscriptCleanupProvider
        if provider.id == .customOpenAICompatibleChat, customTranscriptCleanupBaseURLValue == nil {
            cleanupConnectionTestState = .failed("Invalid base URL. Use an http:// or https:// URL.")
            return
        }
        guard provider.id != .none else {
            cleanupConnectionTestState = .warning("Select a cleanup provider before testing.")
            return
        }

        cleanupConnectionTestState = .running
        let key = apiKey ?? cleanupProviderAPIKey(for: provider.id)
        if provider.requiresAPIKey, (key?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            cleanupConnectionTestState = .failed(missingCleanupProviderAPIKeyMessage(for: provider.id))
            return
        }

        do {
            let result = try await service.validateCleanupProviderConfiguration(provider: provider, apiKey: key)
            switch result {
            case .modelsValidated:
                cleanupConnectionTestState = .succeeded("Cleanup server reachable. Model \(provider.model) is available.")
            case .reachableWithoutModelValidation:
                cleanupConnectionTestState = .warning("Cleanup server reachable. Model availability was not checked.")
            }
        } catch TranscriptionService.TranscriptionError.modelUnavailable(let model) {
            cleanupConnectionTestState = .failed("Cleanup server reachable, but model \(model) was not listed.")
        } catch TranscriptionService.TranscriptionError.invalidProviderURL {
            cleanupConnectionTestState = .failed("Invalid base URL. Use an http:// or https:// URL.")
        } catch is URLError {
            cleanupConnectionTestState = .failed(cleanupProviderUnreachableMessage(for: provider.id))
        } catch {
            cleanupConnectionTestState = .failed("Cleanup connection test failed: \(error.localizedDescription)")
        }
    }

    private func missingCleanupProviderAPIKeyMessage(for providerID: TranscriptCleanupProviderID) -> String {
        switch providerID {
        case .none:
            "Select a cleanup provider before testing."
        case .groq:
            "Add a Groq API key before testing cleanup."
        case .openAI:
            "Add an OpenAI API key before testing cleanup."
        case .customOpenAICompatibleChat:
            "Save a cleanup API key before testing this endpoint."
        }
    }

    private func cleanupProviderAPIKey(for providerID: TranscriptCleanupProviderID) -> String? {
        switch providerID {
        case .none:
            nil
        case .groq:
            KeychainHelper.readApiKey(for: .groq)
        case .openAI:
            KeychainHelper.readApiKey(for: .openAI)
        case .customOpenAICompatibleChat:
            KeychainHelper.readCleanupApiKey(for: .customOpenAICompatibleChat)
        }
    }

    private func cleanupProviderUnreachableMessage(for providerID: TranscriptCleanupProviderID) -> String {
        switch providerID {
        case .none:
            "Select a cleanup provider before testing."
        case .groq:
            "Could not reach Groq. Check your network connection."
        case .openAI:
            "Could not reach OpenAI. Check your network connection."
        case .customOpenAICompatibleChat:
            "Could not reach custom cleanup endpoint. Check that the server is running."
        }
    }

    private var providerConnectionUnreachableMessage: String {
        switch selectedTranscriptionProviderPresetID {
        case .localWhisperCPP:
            "Could not reach Local whisper.cpp. Start whisper-server on 127.0.0.1:8080 and try again."
        case .openAIWhisper:
            "Could not reach OpenAI. Check your network connection."
        case .customOpenAICompatible:
            "Could not reach Custom OpenAI-compatible. Check the base URL, server status, and network access."
        case .groq:
            "Could not reach \(selectedTranscriptionProvider.displayName). Check your network connection."
        }
    }

    func startSetupCheck() {
        setupCheckState = .running
    }

    func completeSetupCheck(detail: String = "Ready to record") {
        setupCheckSuccessDetail = detail
        setupCheckState = .passed(Date())
    }

    func failSetupCheck(_ message: String) {
        setupCheckState = .failed(message)
    }

    func clearError() {
        if case .error = status {
            status = .idle
        }
    }

    func recordPaste(_ delivery: PasteDelivery) {
        resetAudioLevels()
        lastPasteSummary = delivery.userMessage
        feedbackMessage = delivery.userMessage
        clipboardFeedback = delivery == .clipboardFallback
            ? "Text is on the clipboard"
            : (keepOnClipboard ? "Text kept on clipboard" : "Clipboard restored")
        transientResult = delivery == .clipboardFallback ? .clipboardFallback : .pasted(delivery)
        floatingStatusDismissed = false
        floatingStatusTransientVisible = true
    }

    func recordTargetCapture(_ target: PasteTarget?) {
        if let target {
            capturedTargetName = target.appName.isEmpty ? "Unknown app" : target.appName
            feedbackMessage = "Target: \(capturedTargetName!)"
        } else if asyncPasteEnabled || queuedPasteEnabled {
            capturedTargetName = nil
            feedbackMessage = "Target unavailable"
        } else {
            capturedTargetName = nil
        }
    }

    func clearTransientFeedback() {
        capturedTargetName = nil
        feedbackMessage = nil
        clipboardFeedback = nil
        transientResult = nil
        resetAudioLevels()
        floatingStatusTransientVisible = false
        floatingStatusDismissed = false
    }

    func hideFloatingStatus() {
        floatingStatusDismissed = true
    }

    func expireTransientSuccess() {
        guard case .idle = status else { return }
        if case .pasted = transientResult {
            transientResult = nil
            floatingStatusTransientVisible = false
        }
    }

    func recordAudioLevel(_ level: Float) {
        guard status == .recording else { return }
        let boundedLevel = min(max(level.isFinite ? level : 0, 0), 1)
        let smoothedLevel = max(boundedLevel, (audioLevelHistory.last ?? 0) * 0.45)
        audioLevelHistory.append(smoothedLevel)
        let maxSamples = 18
        if audioLevelHistory.count > maxSamples {
            audioLevelHistory.removeFirst(audioLevelHistory.count - maxSamples)
        }
    }

    func resetAudioLevels() {
        audioLevelHistory = Array(repeating: 0, count: 18)
    }
}
