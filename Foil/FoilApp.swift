import AVFoundation
import AVFAudio
import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

// Only the status-item panel should close for a paste. NSApp.keyWindow
// can be a different Foil window when the panel is nonactivating.
private struct StudioWindowAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismissMenu() {
        // Closing the underlying window directly leaves MenuBarExtra thinking
        // it's still presented. Toggle Foil's own status item instead.
        func statusButton(in view: NSView) -> NSStatusBarButton? {
            if let button = view as? NSStatusBarButton { return button }
            for subview in view.subviews {
                if let button = statusButton(in: subview) { return button }
            }
            return nil
        }
        let buttons = NSApp.windows.compactMap { $0.contentView.flatMap(statusButton) }
        guard buttons.count == 1 else { return }
        buttons[0].performClick(nil)
    }
}

@main
struct FoilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.openWindow) private var openWindow

    private var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-testing")
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                appState: appDelegate.appState,
                queuedPasteQueue: appDelegate.queuedPasteQueue,
                history: appDelegate.history,
                onRetry: { [weak appDelegate] in appDelegate?.retryLast() },
                onRetryRecord: { [weak appDelegate] record in appDelegate?.retryRecord(record) },
                onPasteLast: { [weak appDelegate] in
                    appDelegate?.pasteLastFromStudio()
                },
                onPasteText: { [weak appDelegate] text in appDelegate?.paste(text: text) },
                onStartRecording: { [weak appDelegate] in appDelegate?.startRecordingFromControl() },
                onStopRecording: { [weak appDelegate] in appDelegate?.stopRecordingFromControl() },
                onCancelRecording: { [weak appDelegate] in appDelegate?.cancelRecordingFromControl() },
                onCancelTranscription: { [weak appDelegate] in appDelegate?.cancelTranscriptionFromControl() },
                onHotkeyChanged: { [weak appDelegate] in appDelegate?.applyHotkeyConfig() },
                onOpenAccessibility: { [weak appDelegate] in appDelegate?.openAccessibilitySettings() },
                onOpenMicrophone: { [weak appDelegate] in appDelegate?.openMicrophoneSettings() },
                onCheckMicrophone: { [weak appDelegate] in appDelegate?.checkMicrophonePermission() },
                onRefreshSetupHealth: { [weak appDelegate] in appDelegate?.refreshSetupHealthForVisibleMenu() },
                onRunSetupCheck: { [weak appDelegate] in appDelegate?.runSetupCheck() },
                onRetryRecordingInput: { [weak appDelegate] in appDelegate?.retryRecordingInput() },
                onCopySetupReport: { [weak appDelegate] in appDelegate?.copySetupReportToClipboard() }
            )
            .foilAppearance(appDelegate.appState.theme)
            .background(StudioWindowAnchor(view: appDelegate.studioAnchor))
        } label: {
            HStack(spacing: 3) {
                Image(nsImage: FoilMenuMark.image)
                    .accessibilityLabel(AppBrand.name)
                appDelegate.menuBarLabel
                if appDelegate.appState.wifiDictation.isRunning {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .accessibilityLabel("iPhone dictation sharing on")
                }
            }
        }
        .menuBarExtraStyle(.window)

        Window(AppBrand.name, id: "main") {
            FoilAppShellView(
                appState: appDelegate.appState,
                queuedPasteQueue: appDelegate.queuedPasteQueue,
                history: appDelegate.history,
                usageEventStore: appDelegate.usageEventStore,
                onRetryRecord: { [weak appDelegate] record in appDelegate?.retryRecord(record) },
                onPasteText: { [weak appDelegate] text in appDelegate?.paste(text: text) },
                onSaveAndRecleanVocabularyCorrection: { [weak appDelegate] writtenAs, correctVersion, note, sourceRecordID, sourceAppName in
                    guard let appDelegate else { return .cleanupUnavailable }
                    return await appDelegate.saveVocabularyCorrectionAndRecleanHistoryRecord(
                        writtenAs: writtenAs,
                        correctVersion: correctVersion,
                        note: note,
                        sourceRecordID: sourceRecordID,
                        sourceAppName: sourceAppName
                    )
                },
                onTransformTranscript: { [weak appDelegate] transformKind, sourceRecordID, text, sourceAppName in
                    guard let appDelegate else { return .cleanupUnavailable }
                    return await appDelegate.transformHistoryRecord(
                        transformKind: transformKind,
                        sourceRecordID: sourceRecordID,
                        text: text,
                        sourceAppName: sourceAppName
                    )
                },
                onHotkeyChanged: { [weak appDelegate] in appDelegate?.applyHotkeyConfig() },
                onCopySetupReport: { [weak appDelegate] in appDelegate?.copySetupReportToClipboard() },
                onExportDiagnostics: { [weak appDelegate] in appDelegate?.exportDiagnostics() },
                onStartLocalWhisperServer: { [weak appDelegate] modelID in
                    appDelegate?.startLocalWhisperServer(modelID: modelID)
                },
                onStopLocalWhisperServer: { [weak appDelegate] in
                    appDelegate?.stopLocalWhisperServer()
                },
                onStartRecording: { [weak appDelegate] in appDelegate?.startRecordingFromControl() },
                onStopRecording: { [weak appDelegate] in appDelegate?.stopRecordingFromControl() },
                onCancelRecording: { [weak appDelegate] in appDelegate?.cancelRecordingFromControl() },
                onCancelTranscription: { [weak appDelegate] in appDelegate?.cancelTranscriptionFromControl() },
                onPasteLast: { [weak appDelegate] in appDelegate?.pasteLastSuccess() }
            )
            .foilAppearance(appDelegate.appState.theme)
        }
        .defaultSize(width: 940, height: 640)
        .defaultPosition(.center)

        Window("\(AppBrand.name) Setup", id: "api-key-setup") {
            if appDelegate.appState.selectedProviderUsesSharedApiKey {
                ApiKeySetupView(
                    provider: appDelegate.appState.selectedTranscriptionProvider,
                    onSaved: { [weak appDelegate] in
                        appDelegate?.appState.refreshApiKeyState()
                    },
                    validateApiKey: { [weak appDelegate] key in
                        guard let appDelegate else { return }
                        try await appDelegate.validateSelectedProviderApiKey(key)
                    }
                )
                .foilAppearance(appDelegate.appState.theme)
            } else {
                FoilSetupSurface(width: 430, minHeight: 260) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .center, spacing: 12) {
                            FoilCylinderMark(size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Local whisper.cpp")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(FoilTheme.deepTeal)
                                Text("Local transcription setup")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        FoilSetupPanel {
                            Text("This preset uses the local server configured in Settings and does not save or send credentials.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .foilAppearance(appDelegate.appState.theme)
                .accessibilityIdentifier("apiKeySetup.localServerMessage")
            }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("History", id: "history") {
            HistoryPopoverView(
                history: appDelegate.history,
                onRetry: { [weak appDelegate] record in appDelegate?.retryRecord(record) },
                onPaste: { [weak appDelegate] text in appDelegate?.paste(text: text) },
                onSaveVocabularyTerm: { [weak appDelegate] term, note in
                    appDelegate?.appState.addVocabularyTerm(term, note: note)
                },
                onSaveVocabularyCorrection: { [weak appDelegate] writtenAs, correctVersion, note, sourceRecordID, sourceAppName in
                    appDelegate?.appState.addVocabularyCorrection(
                        writtenAs: writtenAs,
                        correctVersion: correctVersion,
                        note: note,
                        sourceRecordID: sourceRecordID,
                        sourceAppName: sourceAppName
                    )
                },
                onSaveAndRecleanVocabularyCorrection: { [weak appDelegate] writtenAs, correctVersion, note, sourceRecordID, sourceAppName in
                    guard let appDelegate else { return .cleanupUnavailable }
                    return await appDelegate.saveVocabularyCorrectionAndRecleanHistoryRecord(
                        writtenAs: writtenAs,
                        correctVersion: correctVersion,
                        note: note,
                        sourceRecordID: sourceRecordID,
                        sourceAppName: sourceAppName
                    )
                },
                onTransformTranscript: { [weak appDelegate] transformKind, sourceRecordID, text, sourceAppName in
                    guard let appDelegate else { return .cleanupUnavailable }
                    return await appDelegate.transformHistoryRecord(
                        transformKind: transformKind,
                        sourceRecordID: sourceRecordID,
                        text: text,
                        sourceAppName: sourceAppName
                    )
                },
                canSaveAndRecleanVocabularyCorrection: appDelegate.appState.canRecleanHistoryTranscripts,
                canTransformHistoryTranscripts: appDelegate.appState.canTransformHistoryTranscripts,
                showsHeader: true
            )
            .foilAppearance(appDelegate.appState.theme)
        }
        .defaultSize(width: 620, height: 560)

        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    FoilAppSection.request(.general)
                    openWindow(id: "main")
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(after: .help) {
                Button("Copy Setup Report") {
                    appDelegate.copySetupReportToClipboard()
                }
                .keyboardShortcut("c", modifiers: [.command, .option])

                Button("Export Diagnostics...") {
                    appDelegate.exportDiagnostics()
                }
                .keyboardShortcut("d", modifiers: [.command, .option])
            }
        }
    }
}

protocol SetupPermissionProviding {
    var accessibilityTrusted: Bool { get }
    var microphoneAuthorizationStatus: AVAuthorizationStatus { get }
    func requestMicrophoneAccess() async -> MicrophoneAccessRequestResult
}

enum MicrophoneAccessRequestResult: Equatable {
    case granted
    case denied
    case timedOut

    var isReady: Bool {
        self == .granted
    }
}

struct SystemSetupPermissionProvider: SetupPermissionProviding {
    private let microphoneRequestTimeout: TimeInterval = 15

    var accessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    var microphoneAuthorizationStatus: AVAuthorizationStatus {
        Self.microphoneAuthorizationStatus(for: AVAudioApplication.shared.recordPermission)
    }

    static func microphoneAuthorizationStatus(
        for recordPermission: AVAudioApplication.recordPermission,
        fallbackStatus: @autoclosure () -> AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    ) -> AVAuthorizationStatus {
        switch recordPermission {
        case .granted:
            return .authorized
        case .denied:
            return .denied
        case .undetermined:
            return .notDetermined
        @unknown default:
            return fallbackStatus()
        }
    }

    func requestMicrophoneAccess() async -> MicrophoneAccessRequestResult {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var didResume = false

            func resumeOnce(_ result: MicrophoneAccessRequestResult) {
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: result)
            }

            AVAudioApplication.requestRecordPermission { granted in
                resumeOnce(granted ? .granted : .denied)
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + microphoneRequestTimeout) {
                DiagnosticLog.write("MicrophonePermission: requestAccess timed out after \(microphoneRequestTimeout)s")
                resumeOnce(.timedOut)
            }
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    struct ManagedLocalAcceptanceConfiguration: Equatable {
        let root: URL
        var modelRoot: URL { root.appendingPathComponent("ManagedModels", isDirectory: true) }
        var historyRoot: URL { root.appendingPathComponent("History", isDirectory: true) }
        var credentialsRoot: URL { root.appendingPathComponent("Credentials", isDirectory: true) }
        var localCorrectionsFile: URL {
            root.appendingPathComponent("LocalCorrections", isDirectory: true)
                .appendingPathComponent(LocalCorrectionStore.fileName)
        }
        var defaultsSuiteName: String {
            let suffix = root.path.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character(String($0)) : "_" }
            return "com.neonwatty.Foil.ManagedLocalAcceptance." + String(suffix)
        }
    }

    struct TestingStorageConfiguration: Equatable {
        let root: URL
        var agentAccessRoot: URL { FileManager.default.temporaryDirectory }
        var agentAccessDirectoryName: String {
            let digest = SHA256.hash(data: Data(root.lastPathComponent.utf8))
                .prefix(4)
                .map { String(format: "%02x", $0) }
                .joined()
            return digest
        }
        var modelRoot: URL { root.appendingPathComponent("ManagedModels", isDirectory: true) }
        var historyRoot: URL { root.appendingPathComponent("History", isDirectory: true) }
        var credentialsRoot: URL { root.appendingPathComponent("Credentials", isDirectory: true) }
        var localCorrectionsFile: URL {
            root.appendingPathComponent("LocalCorrections", isDirectory: true)
                .appendingPathComponent(LocalCorrectionStore.fileName)
        }
        var defaultsSuiteName: String {
            let suffix = root.path.unicodeScalars.map {
                CharacterSet.alphanumerics.contains($0) ? Character(String($0)) : "_"
            }
            return "com.neonwatty.Foil.UITests." + String(suffix)
        }
    }

    static func testingStorageConfiguration(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        processIdentifier: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> TestingStorageConfiguration? {
        guard isTestingProcess(arguments: arguments, environment: environment) else { return nil }
        let rawIdentifier = environment["FOIL_UITEST_SESSION_ID"] ?? "process-\(processIdentifier)"
        let identifier = rawIdentifier.unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) ? Character(String($0)) : "_"
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoilTests", isDirectory: true)
            .appendingPathComponent(String(identifier), isDirectory: true)
        return TestingStorageConfiguration(root: root)
    }

    static func managedLocalAcceptanceConfiguration(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ManagedLocalAcceptanceConfiguration? {
        #if DEBUG
        guard arguments.contains("--managed-local-gui-acceptance"),
              let path = environment["FOIL_MANAGED_LOCAL_ACCEPTANCE_ROOT"],
              path.hasPrefix("/"), !path.isEmpty else { return nil }
        return ManagedLocalAcceptanceConfiguration(root: URL(fileURLWithPath: path, isDirectory: true))
        #else
        return nil
        #endif
    }

    let appState: AppState
    let history: TranscriptionHistory
    let usageEventStore: UsageEventStore

    private let hotkeyMonitor = HotkeyMonitor()
    private let audioRecorder = AudioRecorder()
    private let transcriptionService = TranscriptionService()
    private let textInserter = TextInserter()
    private let soundPlayer = SoundPlayer()
    private let singleInstanceGuard: SingleInstanceGuarding
    private let setupPermissionProvider: SetupPermissionProviding
    private let localWhisperServerController: LocalWhisperServerController
    lazy var queuedPasteQueue = QueuedPasteQueue { [weak self] text, target in
        guard let self, let pasteController = self.pasteController else {
            return .clipboardFallback
        }
        return await pasteController.pasteQueued(text: text, target: target)
    }
    private lazy var browserMediaController = BrowserMediaController(
        isEnabled: { [weak self] in self?.appState.pauseBrowserMediaWhileRecording == true }
    )
    private var retryingRecordID: UUID?

    private var sparkleUpdater: SparkleUpdater!
    private var recordingController: RecordingController!
    private var transcriptionController: TranscriptionController!
    fileprivate let studioAnchor = NSView()
    private var pasteController: PasteController!
    private var transcribingTimer: Timer?
    private var floatingStatusPanel: NSPanel?
    private var floatingStatusSyncTimer: Timer?
    private var transientSuccessAutoHideTimer: Timer?
    private var setupRefreshTask: Task<Void, Never>?
    private var transcriptionTask: Task<Void, Never>?
    private var localWhisperStartupTask: Task<Void, Never>?
    private var localWhisperStartupID: UUID?
    private var managedLocalStartupTask: Task<Void, Never>?
    private var agentAccessController: AgentAccessController?
    private var recordingCleanupAppContext: CleanupAppContext?
    private var recordingProcessingSnapshot: TranscriptProcessingSnapshot?
    private var uiTestingController: UITestingController?
    private var onboardingWindow: NSWindow?
    private var recordingIsOnboardingPractice = false
    private var appShellWindow: NSWindow?
    private var liveAudioSignifierPanel: NSPanel?
    private var launchDefaults: UserDefaults {
        if let acceptance = Self.managedLocalAcceptanceConfiguration(),
           let defaults = UserDefaults(suiteName: acceptance.defaultsSuiteName) {
            return defaults
        }
        if Self.testingStorageConfiguration() != nil,
           ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            return AppState.uiTestingDefaults
        }
        if let testing = Self.testingStorageConfiguration(),
           let defaults = UserDefaults(suiteName: testing.defaultsSuiteName) {
            return defaults
        }
        return .standard
    }
    private var hasCompletedOnboarding: Bool {
        get { launchDefaults.bool(forKey: "hasCompletedOnboarding") }
        set { launchDefaults.set(newValue, forKey: "hasCompletedOnboarding") }
    }

    override convenience init() {
        self.init(singleInstanceGuard: SingleInstanceGuard())
    }

    init(
        singleInstanceGuard: SingleInstanceGuarding,
        setupPermissionProvider: SetupPermissionProviding = SystemSetupPermissionProvider(),
        localWhisperServerController: LocalWhisperServerController? = nil
    ) {
        self.singleInstanceGuard = singleInstanceGuard
        self.setupPermissionProvider = setupPermissionProvider
        self.localWhisperServerController = localWhisperServerController ?? LocalWhisperServerController()
        let acceptance = Self.managedLocalAcceptanceConfiguration()
        let testing = Self.testingStorageConfiguration()
        #if DEBUG
        if (Self.isTestingProcess() || acceptance != nil), KeychainHelper.storageDirectoryOverride == nil {
            let storage = acceptance?.credentialsRoot ?? testing?.credentialsRoot
                ?? FileManager.default.temporaryDirectory
                    .appendingPathComponent("foil-test-credentials-\(ProcessInfo.processInfo.processIdentifier)")
            try? FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            KeychainHelper.storageDirectoryOverride = storage
            KeychainHelper.serviceOverride = acceptance?.defaultsSuiteName
                ?? "com.usefoil.test-startup.\(ProcessInfo.processInfo.processIdentifier)"
            KeychainHelper.accountOverride = acceptance == nil ? "test-startup" : "managed-local-acceptance"
        }
        #endif
        let localCorrectionStore = (acceptance?.localCorrectionsFile ?? testing?.localCorrectionsFile)
            .map { LocalCorrectionStore(fileURL: $0) }
        self.appState = AppState(
            managedModelRoot: acceptance?.modelRoot ?? testing?.modelRoot,
            localCorrectionStore: localCorrectionStore
        )
        if let acceptance {
            try? FileManager.default.createDirectory(at: acceptance.historyRoot, withIntermediateDirectories: true)
            self.history = TranscriptionHistory(storageDirectory: acceptance.historyRoot)
            self.usageEventStore = UsageEventStore(
                storageDirectory: acceptance.root.appendingPathComponent("Usage", isDirectory: true),
                isEnabled: self.appState.usageMetricsEnabled
            )
        } else if let testing {
            try? FileManager.default.createDirectory(at: testing.historyRoot, withIntermediateDirectories: true)
            self.history = TranscriptionHistory(storageDirectory: testing.historyRoot)
            self.usageEventStore = UsageEventStore(
                storageDirectory: testing.root.appendingPathComponent("Usage", isDirectory: true),
                isEnabled: self.appState.usageMetricsEnabled
            )
        } else {
            self.history = TranscriptionHistory()
            self.usageEventStore = UsageEventStore(isEnabled: self.appState.usageMetricsEnabled)
        }
        super.init()
        self.localWhisperServerController.onTermination = { [weak self] in
            guard let self else { return }
            self.appState.activeLocalWhisperModelID = nil
            if case .running = self.appState.localWhisperServerState {
                self.appState.localWhisperServerState = .failed("whisper-server exited.")
            }
        }
    }
    // MARK: - Menu bar label

    @ViewBuilder
    var menuBarLabel: some View {
        switch appState.status {
        case .startingRecording:
            Image(systemName: appState.menuBarIcon)
                .foregroundStyle(.blue)
                .accessibilityLabel(appState.statusText)
        case .recording:
            HStack(spacing: 4) {
                LiveAudioLevelBars(
                    levels: appState.audioLevelHistory,
                    phase: .recording,
                    barCount: 5,
                    height: 16,
                    tint: .red
                )
                Text(appState.formattedRecordingDuration)
                    .monospacedDigit()
            }
        case .transcribing:
            HStack(spacing: 4) {
                Image(systemName: appState.menuBarIcon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.blue)
                Text("Sending")
            }
        case .error:
            Image(systemName: appState.menuBarIcon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.orange)
        case .idle:
            switch appState.transientResult {
            case .pasted:
                Image(systemName: appState.menuBarIcon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.green)
            case .clipboardFallback:
                Image(systemName: appState.menuBarIcon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.orange)
            case nil:
                if appState.needsSetupAttention {
                    Image(systemName: appState.menuBarIcon)
                        .accessibilityLabel(appState.statusText)
                }
            }
        }
    }

    // MARK: - App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
#if DEBUG
        if let snapshotRequest = AudioUXSnapshotRenderer.launchRequest() {
            do {
                _ = try AudioUXSnapshotRenderer(outputDirectory: snapshotRequest.outputDirectory).renderAll()
                NSApp.terminate(nil)
            } catch {
                let message = "Audio UX snapshot rendering failed: \(error.localizedDescription)\n"
                FileHandle.standardError.write(Data(message.utf8))
                exit(1)
            }
            return
        }

        if let snapshotRequest = MarketingSnapshotRenderer.launchRequest() {
            do {
                _ = try MarketingSnapshotRenderer(outputDirectory: snapshotRequest.outputDirectory).renderAll()
                NSApp.terminate(nil)
            } catch {
                let message = "Marketing snapshot rendering failed: \(error.localizedDescription)\n"
                FileHandle.standardError.write(Data(message.utf8))
                exit(1)
            }
            return
        }
#endif

        // Prevent multiple instances: if another copy is already running, activate it and quit.
        // Skip during UI testing (app is launched by the test harness) and during
        // unit/integration tests (the test runner hosts the app process, so the
        // real app may also be running alongside).
        let isTesting = Self.isTestingProcess()
        let isE2ESmoke = Self.isE2ETranscriptionSmokeProcess()
        let isAutomationSmoke = Self.isAutomationSmokeProcess()
#if DEBUG
        let developmentAppExists = Self.developmentAppExistsForDebugRedirect(
            isTesting: isTesting,
            isAutomationSmoke: isAutomationSmoke,
            isE2ESmoke: isE2ESmoke
        ) {
            FileManager.default.fileExists(atPath: "/Applications/Foil Dev.app")
        }
        if Self.shouldRedirectMislaunchedDebugBuild(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            bundlePath: Bundle.main.bundleURL.resolvingSymlinksInPath().path,
            isTesting: isTesting,
            isAutomationSmoke: isAutomationSmoke,
            isE2ESmoke: isE2ESmoke,
            developmentAppExists: developmentAppExists
        ), redirectMislaunchedDebugBuildToFoilDev() {
            return
        }
#endif
        if Self.shouldRunSingleInstanceGuard(), singleInstanceGuard.activateExistingInstanceIfRunning() {
            // terminate is deferred to the next run loop tick because calling it
            // during applicationDidFinishLaunching can cause AppKit issues.
            // Safe here: no applicationShouldTerminate override can cancel it.
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return
        }

        DiagnosticLog.write("applicationDidFinishLaunching")
        configureAgentAccessAfterSingleInstanceGate()
        if isTesting || isE2ESmoke {
            NSApp.setActivationPolicy(.regular)
        }
        _ = SparkleUpdater.shared
        DiagnosticLog.write("applicationDidFinishLaunching: updater ready")
        recordingController = RecordingController(
            audioRecorder: audioRecorder,
            appState: appState
        )
        recordingController.delegate = self
        transcriptionController = TranscriptionController(
            transcriptionService: transcriptionService,
            appState: appState,
            usageEventStore: usageEventStore
        )
        transcriptionController.delegate = self
        pasteController = PasteController(textInserter: textInserter, appState: appState)
        pasteController.delegate = self
        DiagnosticLog.write("applicationDidFinishLaunching: controllers ready")
        let uiTestingCtrl = UITestingController(
            appState: appState,
            queuedPasteQueue: queuedPasteQueue,
            history: history,
            usageEventStore: usageEventStore,
            pasteController: pasteController,
            transcriptionController: transcriptionController,
            startTranscribingAnimation: { [weak self] in self?.startTranscribingAnimation() },
            stopTranscribingAnimation: { [weak self] in self?.stopTranscribingAnimation() },
            onRetry: { [weak self] in self?.retryLast() },
            onPasteLast: { [weak self] in self?.pasteLastSuccess() },
            onStartRecording: { [weak self] in self?.startRecordingFromControl() },
            onStopRecording: { [weak self] in self?.stopRecordingFromControl() },
            onCancelRecording: { [weak self] in self?.cancelRecordingFromControl() },
            onCancelTranscription: { [weak self] in self?.cancelTranscriptionFromControl() },
            onHotkeyChanged: { [weak self] in self?.applyHotkeyConfigAndStartIfPossible() },
            onOpenAccessibility: { [weak self] in self?.openAccessibilitySettings() },
            onOpenMicrophone: { [weak self] in self?.openMicrophoneSettings() },
            onRunSetupCheck: { [weak self] in self?.runSetupCheck() },
            onRetryRecordingInput: { [weak self] in self?.retryRecordingInput() },
            onRetryRecord: { [weak self] record in self?.retryRecord(record) },
            onPasteText: { [weak self] text in self?.paste(text: text) },
            onReplaceRecordingController: { [weak self] controller in
                self?.replaceRecordingController(with: controller)
            },
            onSimulateSelectedHotkeyCycle: { [weak self] in
                #if DEBUG
                self?.simulateSelectedHotkeyCycleForUITesting()
                #else
                DiagnosticLog.write("UITesting: selected hotkey cycle skipped outside DEBUG")
                #endif
            },
            onSeedAgentVocabularyProposal: { [weak self] in
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--seed-agent-vocabulary-batch") {
                    self?.agentAccessController?.seedVocabularyBatchForUITesting()
                }
                if ProcessInfo.processInfo.arguments.contains("--seed-agent-action") {
                    self?.agentAccessController?.seedAgentActionForUITesting()
                }
                if ProcessInfo.processInfo.arguments.contains("--seed-agent-vocabulary-proposal") {
                    self?.agentAccessController?.seedVocabularyProposalForUITesting()
                }
                #endif
            }
        )
        uiTestingController = uiTestingCtrl
        uiTestingCtrl.configureUITestingIfNeeded()
        uiTestingCtrl.configureAutomationSmokeIfNeeded()
        uiTestingCtrl.configureE2ETranscribeIfNeeded()
        DiagnosticLog.write("applicationDidFinishLaunching: ui testing configured")
        NotificationCenter.default.addObserver(self, selector: #selector(resumeSetup), name: AppState.resumeSetupNotification, object: nil)
        wireHotkeyMonitor()
        applyHotkeyConfig()
        DiagnosticLog.write("applicationDidFinishLaunching: hotkey configured")
        startFloatingStatusSync()
        let shouldDisplayOnboarding = shouldShowOnboarding(isTesting: isTesting)
        if isTesting || isE2ESmoke || shouldDisplayOnboarding {
            DiagnosticLog.write("applicationDidFinishLaunching: setup-first mode, skipping initial hotkey monitor")
            let arguments = ProcessInfo.processInfo.arguments
            if !arguments.contains("--seed-transcribing"), !arguments.contains("--seed-recording"),
               appState.recordingInputFailure == nil {
                appState.setStatus(.idle)
            }
        } else {
            DiagnosticLog.write("applicationDidFinishLaunching: starting hotkey monitor")
            startHotkeyMonitorWithRetry()
        }
        refreshSetupHealth()
        DiagnosticLog.write("applicationDidFinishLaunching: setup health refreshed")
        if Self.shouldStartLegacyLocalWhisperServer(
            isTesting: isTesting,
            isE2ESmoke: isE2ESmoke,
            effectiveMode: appState.effectiveTranscriptionMode,
            autoStart: appState.autoStartLocalWhisperServer
        ) {
            startLocalWhisperServer(modelID: appState.localWhisperSetupModelID)
        }
        if !isTesting, !isE2ESmoke, appState.managedLocalEnabled {
            managedLocalStartupTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do { try await self.appState.restoreManagedLocalModel() }
                catch { self.appState.managedLocalRestoreError = error.localizedDescription }
            }
        }
        if !isTesting, !isE2ESmoke {
            if appState.effectiveTranscriptionMode == .managedLocal || appState.effectiveTranscriptionMode == .externalLocal {
                appState.wifiDictation.restoreIfEnabled { [weak state = appState] in state?.wifiModel }
            }
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(recheckPhoneSharing), name: NSWorkspace.didWakeNotification, object: nil
            )
        }
        if shouldDisplayOnboarding {
            showOnboarding()
        }
        if UserDefaults.standard.bool(forKey: "notificationsEnabled") {
            Task { await NotificationManager.shared.requestAuthorization() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    static func shouldStartLegacyLocalWhisperServer(
        isTesting: Bool,
        isE2ESmoke: Bool,
        effectiveMode: AppState.EffectiveTranscriptionMode,
        autoStart: Bool
    ) -> Bool {
        !isTesting && !isE2ESmoke && effectiveMode == .externalLocal && autoStart
    }

    @MainActor
    func exportDiagnostics() {
        DiagnosticLog.write("diagnosticsExport: save panel opened")
        let panel = NSSavePanel()
        panel.title = "Export Diagnostics"
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(AppBrand.name)-Diagnostics-\(Self.diagnosticsFilenameTimestamp()).txt"

        guard panel.runModal() == .OK, let url = panel.url else {
            DiagnosticLog.write("diagnosticsExport: cancelled")
            return
        }

        let text = DiagnosticLog.exportText(appState: appState)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            DiagnosticLog.write("diagnosticsExport: wrote file=\(url.lastPathComponent) bytes=\(text.utf8.count)")
        } catch {
            DiagnosticLog.write("diagnosticsExport: failed error=\(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = "Diagnostics export failed"
            alert.informativeText = "\(AppBrand.name) could not write the diagnostics file. Choose another location and try again."
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    func copySetupReportToClipboard() {
        let text = DiagnosticLog.setupReportText(appState: appState)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appState.feedbackMessage = "Setup report copied"
        DiagnosticLog.write("setupReport: copiedToClipboard bytes=\(text.utf8.count)")
    }

    func startLocalWhisperServer(modelID: LocalWhisperSetupModelID) {
        guard appState.selectedTranscriptionProviderPresetID == .localWhisperCPP else {
            appState.localWhisperServerState = .failed("Select Local whisper.cpp before starting the local server.")
            return
        }

        let model = LocalWhisperSetupModel.option(id: modelID)
        let commands = LocalWhisperSetupCommands(model: model)
        localWhisperStartupTask?.cancel()
        let startupID = UUID()
        localWhisperStartupID = startupID
        appState.localWhisperServerState = .starting(model.displayName)

        localWhisperStartupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.localWhisperStartupID == startupID {
                    self.localWhisperStartupTask = nil
                    self.localWhisperStartupID = nil
                }
            }

            let result = await self.localWhisperServerController.start(commands: commands)
            guard self.localWhisperStartupID == startupID else { return }
            guard !Task.isCancelled else {
                self.localWhisperServerController.terminate()
                return
            }
            switch result {
            case .cancelled:
                return
            case .alreadyRunning(let baseURL):
                if self.localWhisperServerController.isProcessRunning,
                   self.appState.activeLocalWhisperModelID != nil {
                    self.appState.localWhisperServerState = .running(baseURL)
                    self.appState.providerConnectionTestState = .succeeded(
                        "Server reachable. Foil is using \(model.displayName) (\(model.ggmlFilename))."
                    )
                } else {
                    self.appState.activeLocalWhisperModelID = nil
                    self.appState.localWhisperServerState = .alreadyRunning(baseURL)
                    self.appState.providerConnectionTestState = .warning(
                        "Server reachable. Selected: \(model.displayName). Foil cannot verify the model used by an externally started server."
                    )
                }
            case .started:
                let readiness = await self.localWhisperServerController.waitForReadiness(commands: commands)
                guard self.localWhisperStartupID == startupID else { return }
                guard !Task.isCancelled else {
                    self.localWhisperServerController.terminate()
                    return
                }
                switch readiness {
                case .reachable:
                    self.appState.activeLocalWhisperModelID = modelID
                    self.appState.localWhisperServerState = .running(commands.localBaseURL)
                    self.appState.providerConnectionTestState = .succeeded(
                        "Server reachable. Foil is using \(model.displayName) (\(model.ggmlFilename))."
                    )
                case .processExited(let detail):
                    self.appState.activeLocalWhisperModelID = nil
                    var message = "whisper-server exited before \(commands.localBaseURL) became reachable."
                    if let detail, !detail.isEmpty {
                        message += " \(detail)"
                        DiagnosticLog.write("localWhisperServer: startup detail=\(detail)")
                    }
                    self.appState.localWhisperServerState = .failed(message)
                    self.appState.providerConnectionTestState = .failed(message)
                case .timedOut:
                    self.localWhisperServerController.terminate()
                    self.appState.activeLocalWhisperModelID = nil
                    let message = "whisper-server was still starting after 30 seconds and was stopped. Try again or choose a smaller local model."
                    self.appState.localWhisperServerState = .failed(message)
                    self.appState.providerConnectionTestState = .failed(message)
                    DiagnosticLog.write("localWhisperServer: startup timed out after 30 seconds and process was stopped")
                case .cancelled:
                    self.localWhisperServerController.terminate()
                }
            case .missingBinary(let path):
                self.appState.activeLocalWhisperModelID = nil
                self.appState.localWhisperServerState = .missingBinary(path)
                self.appState.providerConnectionTestState = .failed("Missing whisper-server. Build whisper.cpp first.")
            case .missingModel(let path):
                self.appState.activeLocalWhisperModelID = nil
                self.appState.localWhisperServerState = .missingModel(path)
                self.appState.providerConnectionTestState = .failed("Missing local model. Download \(model.displayName) first.")
            case .failed(let message):
                self.appState.activeLocalWhisperModelID = nil
                self.appState.localWhisperServerState = .failed(message)
                self.appState.providerConnectionTestState = .failed(message)
            }
        }
    }

    /// Installer/settings integration entry point. Commit preference changes only after readiness.
    func startManagedLocalModel(_ model: ManagedLocalModel) async throws {
        try await appState.installAndSelectManagedLocalModel(model.id)
    }

    func installManagedLocalModel(_ id: String) async throws {
        try await appState.installAndSelectManagedLocalModel(id)
    }

    func cancelManagedLocalModelOperation() {
        appState.cancelManagedLocalModelOperation()
    }

    func stopManagedLocalModel() {
        managedLocalStartupTask?.cancel(); managedLocalStartupTask = nil
        appState.deactivateManagedLocalModel()
    }

    func stopLocalWhisperServer() {
        guard localWhisperServerController.isProcessRunning || localWhisperStartupTask != nil else {
            appState.localWhisperServerState = .failed("Foil can only stop a local server that it started.")
            return
        }
        localWhisperStartupTask?.cancel()
        localWhisperStartupTask = nil
        localWhisperStartupID = nil
        localWhisperServerController.terminate()
        appState.activeLocalWhisperModelID = nil
        appState.localWhisperServerState = .idle
        appState.providerConnectionTestState = .idle
        DiagnosticLog.write("localWhisperServer: stopped by user")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !Self.isTestingProcess(), !Self.isAutomationSmokeProcess() else { return }
        refreshSetupHealth()
        if accessibilityTrusted() {
            retryHotkeyMonitorAfterPermissionChange()
        }
    }

    static func isTestingProcess(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        arguments.contains("--ui-testing")
            || environment["XCTestConfigurationFilePath"] != nil
            || arguments.contains { $0.localizedCaseInsensitiveContains(".xctest") }
    }

    static func isAutomationSmokeProcess(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        arguments.contains("--automation-smoke")
    }

    static func shouldRedirectMislaunchedDebugBuild(
        bundleIdentifier: String?,
        bundlePath: String,
        isTesting: Bool,
        isAutomationSmoke: Bool,
        isE2ESmoke: Bool,
        developmentAppExists: Bool
    ) -> Bool {
        guard !isTesting, !isAutomationSmoke, !isE2ESmoke, developmentAppExists else {
            return false
        }
        guard bundleIdentifier == AppBrand.productionBundleIdentifier else {
            return false
        }
        return URL(fileURLWithPath: bundlePath).standardizedFileURL.path != "/Applications/Foil.app"
    }

    static func developmentAppExistsForDebugRedirect(
        isTesting: Bool,
        isAutomationSmoke: Bool,
        isE2ESmoke: Bool,
        fileExists: () -> Bool
    ) -> Bool {
        guard !isTesting, !isAutomationSmoke, !isE2ESmoke else { return false }
        return fileExists()
    }

    private func redirectMislaunchedDebugBuildToFoilDev() -> Bool {
        let developmentAppURL = URL(fileURLWithPath: "/Applications/Foil Dev.app", isDirectory: true)
        guard NSWorkspace.shared.open(developmentAppURL) else {
            DiagnosticLog.write("DebugIdentityRedirect: failed to open /Applications/Foil Dev.app")
            return false
        }
        DiagnosticLog.write(
            "DebugIdentityRedirect: source=\(Bundle.main.bundleURL.path) destination=/Applications/Foil Dev.app"
        )
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return true
    }

    static func isE2ETranscriptionSmokeProcess(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        guard arguments.contains("--e2e-transcribe") else { return false }
        #if DEBUG
        return true
        #else
        return environment["E2E_ALLOW_RELEASE_APP_SMOKE"] == "1"
        #endif
    }

    static func shouldRunSingleInstanceGuard(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        !isTestingProcess(arguments: arguments, environment: environment)
            && !isAutomationSmokeProcess(arguments: arguments)
            && !isE2ETranscriptionSmokeProcess(arguments: arguments, environment: environment)
    }

    private static func diagnosticsFilenameTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func shouldShowOnboarding(isTesting: Bool) -> Bool {
        if isTesting {
            return ProcessInfo.processInfo.arguments.contains("--show-onboarding")
        }
        if Self.isAutomationSmokeProcess() {
            return false
        }
        if Self.isE2ETranscriptionSmokeProcess() {
            return false
        }
        return !hasCompletedOnboarding
    }

    @objc private func resumeSetup() {
        if let onboardingWindow, onboardingWindow.isVisible {
            onboardingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            showOnboarding()
        }
    }

    private func showOnboarding() {
        if !Self.isTestingProcess() { appState.recommendLocalForFirstRun() }
        let onboardingView = OnboardingView(
            appState: appState,
            onOpenAccessibility: { [weak self] in self?.openAccessibilitySettings() },
            onOpenMicrophone: { [weak self] in self?.openMicrophoneSettings() },
            onCheckMicrophone: { [weak self] in self?.checkMicrophonePermission() },
            onRefreshSetupHealth: { [weak self] in self?.refreshSetupHealth() },
            onOpenSettings: { [weak self] in self?.showAppShellWindow(initialSelection: .transcription) },
            onComplete: { [weak self] in
                guard let self, self.appState.hasPracticeTranscript, self.appState.isSetupReady else { return }
                self.closeOnboarding(completed: true)
            },
            initialStep: appState.onboardingStep,
            onDefer: { [weak self] in self?.closeOnboarding(completed: false) },
            onStartLocalServer: { [weak self] model in self?.startLocalWhisperServer(modelID: model) },
            onStartPractice: { [weak self] in
                guard let self else { return }
                self.appState.onboardingPracticeActive = true
                self.captureTargetThenStartRecording()
            },
            onStopPractice: { [weak self] in self?.stopRecordingFromControl() },
            onEndPractice: { [weak self] in self?.endOnboardingPractice() },
            onPracticeStepChanged: { [weak self] active in
                guard let self else { return }
                self.appState.onboardingPracticeActive = active
                if active, self.appState.areSystemPermissionsReady, !Self.isTestingProcess(), !self.hotkeyMonitor.isRunning {
                    self.startHotkeyMonitorWithRetry()
                }
            },
            onHotkeyChanged: { [weak self] in self?.applyHotkeyConfig() }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to \(AppBrand.name)"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: onboardingView.foilAppearance(appState.theme))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow = window
    }

    private func endOnboardingPractice() {
        appState.onboardingPracticeActive = false
        guard recordingIsOnboardingPractice else { return }
        if appState.status == .transcribing {
            cancelTranscriptionFromControl()
        } else {
            recordingController?.cancelRecording()
        }
        recordingIsOnboardingPractice = false
    }

    private func closeOnboarding(completed: Bool) {
        endOnboardingPractice()
        if completed {
            hasCompletedOnboarding = true
            appState.onboardingStep = 0
            if !Self.isTestingProcess(), !hotkeyMonitor.isRunning {
                startHotkeyMonitorWithRetry()
            }
        }
        let window = onboardingWindow
        onboardingWindow = nil
        appState.onboardingTranscript = nil
        DispatchQueue.main.async { [weak self] in
            window?.orderOut(nil)
            window?.close()
            self?.showAppShellWindow()
        }
    }

    func showAppShellWindow(initialSelection: FoilAppSection = .home) {
        FoilAppSection.request(initialSelection)
        if let appShellWindow {
            appShellWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let appShellView = FoilAppShellView(
            appState: appState,
            queuedPasteQueue: queuedPasteQueue,
            history: history,
            usageEventStore: usageEventStore,
            initialSelection: initialSelection,
            onRetryRecord: { [weak self] record in self?.retryRecord(record) },
            onPasteText: { [weak self] text in self?.paste(text: text) },
            onSaveAndRecleanVocabularyCorrection: { [weak self] writtenAs, correctVersion, note, sourceRecordID, sourceAppName in
                guard let self else { return .cleanupUnavailable }
                return await self.saveVocabularyCorrectionAndRecleanHistoryRecord(
                    writtenAs: writtenAs,
                    correctVersion: correctVersion,
                    note: note,
                    sourceRecordID: sourceRecordID,
                    sourceAppName: sourceAppName
                )
            },
            onTransformTranscript: { [weak self] transformKind, sourceRecordID, text, sourceAppName in
                guard let self else { return .cleanupUnavailable }
                return await self.transformHistoryRecord(
                    transformKind: transformKind,
                    sourceRecordID: sourceRecordID,
                    text: text,
                    sourceAppName: sourceAppName
                )
            },
            onHotkeyChanged: { [weak self] in self?.applyHotkeyConfig() },
            onCopySetupReport: { [weak self] in self?.copySetupReportToClipboard() },
            onExportDiagnostics: { [weak self] in self?.exportDiagnostics() },
            onStartLocalWhisperServer: { [weak self] modelID in
                self?.startLocalWhisperServer(modelID: modelID)
            },
            onStopLocalWhisperServer: { [weak self] in
                self?.stopLocalWhisperServer()
            },
            onStartRecording: { [weak self] in self?.startRecordingFromControl() },
            onStopRecording: { [weak self] in self?.stopRecordingFromControl() },
            onCancelRecording: { [weak self] in self?.cancelRecordingFromControl() },
            onCancelTranscription: { [weak self] in self?.cancelTranscriptionFromControl() },
            onPasteLast: { [weak self] in self?.pasteLastSuccess() }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 940, height: 640),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppBrand.name
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: appShellView.foilAppearance(appState.theme))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        appShellWindow = window
    }

    // MARK: - Floating status

    private final class FloatingStatusPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private final class LiveAudioSignifierPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private func syncLiveAudioSignifier() {
        guard appState.shouldShowLiveAudioSignifier else {
            liveAudioSignifierPanel?.orderOut(nil)
            return
        }

        let panel = liveAudioSignifierPanel ?? makeLiveAudioSignifierPanel()
        if liveAudioSignifierPanel == nil {
            liveAudioSignifierPanel = panel
        }
        positionLiveAudioSignifierPanel(panel)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func makeLiveAudioSignifierPanel() -> NSPanel {
        let size = NSSize(width: 160, height: 48)
        let panel = LiveAudioSignifierPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "\(AppBrand.name) Audio Signifier"
        panel.setAccessibilityIdentifier("liveAudioSignifier.window")
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(
            rootView: LiveAudioSignifierView(appState: appState).foilAppearance(appState.theme)
        )
        return panel
    }

    private func positionLiveAudioSignifierPanel(_ panel: NSPanel) {
        guard let visibleFrame = NSScreen.main?.visibleFrame else { return }
        let margin: CGFloat = 18
        let size = panel.frame.size
        let origin = NSPoint(
            x: visibleFrame.midX - (size.width / 2),
            y: visibleFrame.minY + margin
        )
        panel.setFrameOrigin(origin)
    }

    private func startFloatingStatusSync() {
        floatingStatusSyncTimer?.invalidate()
        floatingStatusSyncTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.syncFloatingStatusPanels()
            }
        }
        syncFloatingStatusPanels()
    }

    private func syncFloatingStatusPanels() {
        syncLiveAudioSignifier()
        syncFloatingStatus()
    }

    private func syncFloatingStatus() {
        guard appState.shouldShowFloatingStatus else {
            floatingStatusPanel?.orderOut(nil)
            return
        }

        let panel = floatingStatusPanel ?? makeFloatingStatusPanel()
        if floatingStatusPanel == nil {
            floatingStatusPanel = panel
        }
        positionFloatingStatusPanel(panel)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func makeFloatingStatusPanel() -> NSPanel {
        let size = NSSize(width: 340, height: 96)
        let panel = FloatingStatusPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "\(AppBrand.name) Floating Status"
        panel.setAccessibilityIdentifier("floatingStatus.window")
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(
            rootView: FloatingStatusView(
                appState: appState,
                onDismiss: { [weak self] in
                    self?.appState.hideFloatingStatus()
                    self?.syncFloatingStatusPanels()
                }
            )
            .foilAppearance(appState.theme)
        )
        return panel
    }

    private func positionFloatingStatusPanel(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { screen in
            screen.frame.contains(NSEvent.mouseLocation)
        } ?? NSScreen.main

        guard let visibleFrame = screen?.visibleFrame else { return }
        let margin: CGFloat = 18
        let size = panel.frame.size
        let origin = NSPoint(
            x: visibleFrame.maxX - size.width - margin,
            y: visibleFrame.maxY - size.height - margin
        )
        panel.setFrameOrigin(origin)
    }

    private func recordPaste(_ delivery: PasteDelivery) {
        appState.recordPaste(delivery)
        if delivery != .clipboardFallback {
            scheduleTransientSuccessAutoHide()
        }
    }

    private func scheduleTransientSuccessAutoHide() {
        transientSuccessAutoHideTimer?.invalidate()
        transientSuccessAutoHideTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.appState.expireTransientSuccess()
                self?.syncFloatingStatusPanels()
            }
        }
    }

    @objc private func recheckPhoneSharing(_ notification: Notification) {
        appState.wifiDictation.reconcile(afterWake: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        agentAccessController?.stop()
        agentAccessController = nil
        managedLocalStartupTask?.cancel()
        appState.cancelManagedLocalModelOperation()
        appState.wifiDictation.stop()
        appState.managedLocalRuntime.stop()
        NotificationCenter.default.removeObserver(self)
        floatingStatusSyncTimer?.invalidate()
        transientSuccessAutoHideTimer?.invalidate()
        recordingController?.invalidateTimers()
        localWhisperStartupTask?.cancel()
        localWhisperStartupTask = nil
        localWhisperStartupID = nil
        localWhisperServerController.terminate()
    }

    private func configureAgentAccessAfterSingleInstanceGate() {
        let paths: AgentAccessPaths
        if let acceptance = Self.managedLocalAcceptanceConfiguration() {
            paths = AgentAccessPaths(applicationSupportRoot: acceptance.root, directoryName: "AgentAccess")
        } else if let testing = Self.testingStorageConfiguration() {
            paths = AgentAccessPaths(
                applicationSupportRoot: testing.agentAccessRoot,
                directoryName: testing.agentAccessDirectoryName
            )
        } else {
            paths = .current()
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
           ProcessInfo.processInfo.arguments.contains("--seed-agent-access-unsafe-socket") {
            do {
                try FileManager.default.createDirectory(
                    at: paths.supportDirectory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try Data("sentinel".utf8).write(to: paths.socketURL)
            } catch {
                DiagnosticLog.write("AgentAccess.uiTestSeed: failed")
            }
        }
        do {
            if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
               ProcessInfo.processInfo.arguments.contains("--seed-agent-access-configuration-error") {
                throw AgentAccessControllerError.contractMissing
            }
            let startupDelay: UInt64 = ProcessInfo.processInfo.arguments.contains("--agent-access-startup-delay")
                && ProcessInfo.processInfo.arguments.contains("--ui-testing")
                ? 3_000_000_000
                : 0
            let controller = try AgentAccessController(
                appState: appState,
                paths: paths,
                startupDelayNanoseconds: startupDelay
            )
            agentAccessController = controller
            controller.startIfEnabled()
        } catch {
            appState.setAgentAccessEnabled(false, notifyController: false)
            appState.agentAccessPresentationState = .error
            appState.agentAccessErrorMessage = error.localizedDescription
            DiagnosticLog.write("AgentAccess.lifecycle: configuration_failed")
        }
    }

    // MARK: - Hotkey configuration

    func applyHotkeyConfig() {
        let deliveryShortcutEnabled = appState.queuedPasteEnabled
            && !appState.queuedPasteDeliveryShortcutConflictsWithRecordingHotkey
        hotkeyMonitor.configureQueuedPasteDeliveryShortcut(
            AppState.queuedPasteDeliveryShortcut,
            enabled: deliveryShortcutEnabled
        )
        if appState.queuedPasteDeliveryShortcutConflictsWithRecordingHotkey {
            DiagnosticLog.write("QueuedPaste.hotkey: disabled conflict shortcut=\(appState.queuedPasteDeliveryShortcutLabel)")
        }
        hotkeyMonitor.configure(
            hotkeyChoice: appState.hotkeyChoice,
            recordingMode: appState.recordingMode
        )
        if appState.hotkeyChoice == .custom {
            hotkeyMonitor.configureCustomKey(
                keyCode: appState.customHotkeyKeyCode,
                modifiers: appState.customHotkeyModifiers
            )
        }
    }

    private func applyHotkeyConfigAndStartIfPossible() {
        applyHotkeyConfig()
        retryHotkeyMonitorAfterPermissionChange()
    }

    // MARK: - Transcribing animation

    private func startTranscribingAnimation() {
        appState.transcribingIconFrame = 0
        transcribingTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.appState.transcribingIconFrame = (self.appState.transcribingIconFrame + 1) % 2
            }
        }
    }

    private func stopTranscribingAnimation() {
        transcribingTimer?.invalidate()
        transcribingTimer = nil
        appState.transcribingIconFrame = 0
    }

    // MARK: - Retry

    func retryLast() {
        guard let record = history.retryableRecord else { return }
        retryRecord(record)
    }

    func pasteLastSuccess() {
        guard let text = history.lastRecoverableText else { return }
        paste(text: text)
    }

    func pasteLastFromStudio() {
        guard let text = history.lastRecoverableText else { return }
        let handoff = StudioPasteHandoff(window: studioAnchor.window, dismissMenu: StudioWindowAnchor.dismissMenu)
        Task { @MainActor in
            await pasteController.pasteDirectly(text: text, handoff: handoff)
        }
    }

    func paste(text: String) {
        Task {
            await pasteController.pasteDirectly(text: text)
        }
    }

    func startRecordingFromControl() {
        captureTargetThenStartRecording()
    }

    func stopRecordingFromControl() {
        recordingController.stopRecording()
    }

    func cancelRecordingFromControl() {
        recordingController.cancelRecording()
    }

    func cancelTranscriptionFromControl() {
        guard appState.status == .transcribing else { return }
        transcriptionTask?.cancel()
        transcriptionTask = nil
        retryingRecordID = nil
        stopTranscribingAnimation()
        pasteController.clearPendingTarget()
        appState.setStatus(.idle)
        appState.feedbackMessage = "Transcription cancelled"
        appState.floatingStatusTransientVisible = true
        DiagnosticLog.write("transcription: cancelled by user")
    }

    func replaceRecordingController(with newController: RecordingController) {
        recordingController.invalidateTimers()
        recordingController = newController
        recordingController.delegate = self
    }

    #if DEBUG
    func simulateSelectedHotkeyCycleForUITesting() {
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return }
        applyHotkeyConfig()

        switch appState.hotkeyChoice {
        case .rightCommand:
            _ = hotkeyMonitor.handleCGEventForTesting(type: .flagsChanged, keyCode: 0, flags: CGEventFlags(rawValue: 0x10))
            releaseSelectedHotkeyForUITesting()
        case .rightOption:
            _ = hotkeyMonitor.handleCGEventForTesting(type: .flagsChanged, keyCode: 0, flags: CGEventFlags(rawValue: 0x40))
            releaseSelectedHotkeyForUITesting()
        case .globeFn:
            _ = hotkeyMonitor.handleCGEventForTesting(type: .flagsChanged, keyCode: 0, flags: [.maskSecondaryFn])
            releaseSelectedHotkeyForUITesting()
        case .custom:
            _ = hotkeyMonitor.handleCGEventForTesting(
                type: .keyDown,
                keyCode: appState.customHotkeyKeyCode,
                flags: CGEventFlags(rawValue: appState.customHotkeyModifiers)
            )
            releaseSelectedHotkeyForUITesting()
        }
    }

    private func releaseSelectedHotkeyForUITesting() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            switch appState.hotkeyChoice {
            case .rightCommand, .rightOption, .globeFn:
                _ = hotkeyMonitor.handleCGEventForTesting(type: .flagsChanged, keyCode: 0, flags: [])
            case .custom:
                _ = hotkeyMonitor.handleCGEventForTesting(
                    type: .keyUp,
                    keyCode: appState.customHotkeyKeyCode,
                    flags: CGEventFlags(rawValue: appState.customHotkeyModifiers)
                )
            }
        }
    }
    #endif

    // MARK: - Wiring

    private func wireHotkeyMonitor() {
        hotkeyMonitor.canStartRecording = { [weak self] in
            self?.appState.isSetupCheckRunning == false
        }
        hotkeyMonitor.onRecordingStarted = { [weak self] in
            self?.captureTargetThenStartRecording()
        }
        hotkeyMonitor.onRecordingStopped = { [weak self] in
            self?.recordingController.stopRecording()
        }
        hotkeyMonitor.onRecordingCancelled = { [weak self] in
            self?.recordingController.cancelRecording()
        }
        hotkeyMonitor.onQueuedPasteDeliveryRequested = { [weak self] in
            self?.deliverQueuedPasteFromHotkey()
        }
    }

    func deliverQueuedPasteFromHotkey() {
        Task { @MainActor in
            let controller = QueuedPasteDeliveryController(
                appState: appState,
                queue: queuedPasteQueue,
                shortcut: AppState.queuedPasteDeliveryShortcut
            )
            await controller.deliverFromHotkey()
        }
    }

    private func captureTargetThenStartRecording() {
        guard !appState.canCancelRecordingControl, !appState.canCancelTranscriptionControl,
              !appState.isSetupCheckRunning else { return }
        recordingIsOnboardingPractice = appState.onboardingPracticeActive
        if recordingIsOnboardingPractice {
            appState.onboardingTranscript = nil
            pasteController.clearPendingTarget()
            recordingCleanupAppContext = nil
            recordingProcessingSnapshot = nil
            appState.clearError()
            recordingController.startRecording()
            return
        }
        pasteController.captureTarget()
        let capturedTarget = pasteController.pendingTarget ?? PasteTarget.captureCurrentTarget()
        recordingCleanupAppContext = capturedTarget?.cleanupAppContext
        recordingProcessingSnapshot = transcriptionController.captureProcessingSnapshot(
            appContext: recordingCleanupAppContext
        )
        DiagnosticLog.write("captureTargetThenStartRecording: asyncEnabled=\(appState.asyncPasteEnabled) capturedTarget=\(String(describing: capturedTarget))")
        appState.recordTargetCapture(capturedTarget)
        appState.clearError()
        recordingController.startRecording()
    }

    // MARK: - Transcription flow (now delegated to TranscriptionController)

    private func startHotkeyMonitorWithRetry() {
        let initialAccessibilityTrusted = accessibilityTrusted()
        DiagnosticLog.write("AccessibilityTrust: launch initial=\(initialAccessibilityTrusted)")
        appState.updateAccessibilityState(isTrusted: initialAccessibilityTrusted)
        if hotkeyMonitor.start() {
            DiagnosticLog.write("HotkeyMonitor: start succeeded")
            guard initialAccessibilityTrusted else {
                DiagnosticLog.write("HotkeyMonitor: start succeeded without Accessibility trust; prompting for Accessibility")
                requestAccessibilityPermissionAndPoll()
                return
            }
            appState.updateAccessibilityState(isTrusted: true)
            appState.setStatus(.idle)
            return
        }

        let postFailureAccessibilityTrusted = accessibilityTrusted()
        DiagnosticLog.write("AccessibilityTrust: after event tap failure=\(postFailureAccessibilityTrusted)")
        guard !postFailureAccessibilityTrusted else {
            DiagnosticLog.write("HotkeyMonitor: start failed despite Accessibility trust; retrying")
            appState.updateAccessibilityState(isTrusted: true)
            Task { @MainActor in
                for attempt in 1...5 {
                    do {
                        try await Task.sleep(for: .milliseconds(400))
                    } catch {
                        return
                    }
                    if hotkeyMonitor.start() {
                        DiagnosticLog.write("HotkeyMonitor: trusted retry succeeded attempt=\(attempt)")
                        appState.updateAccessibilityState(isTrusted: true)
                        appState.setStatus(.idle)
                        return
                    }
                }
                DiagnosticLog.write("HotkeyMonitor: trusted retry exhausted")
                appState.updateAccessibilityState(isTrusted: true)
                appState.showError("Failed to start hotkey monitor -- restart \(AppBrand.name)")
            }
            return
        }

        requestAccessibilityPermissionAndPoll()
    }

    private func requestAccessibilityPermissionAndPoll() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        let promptedAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
        DiagnosticLog.write("AccessibilityTrust: prompt requested result=\(promptedAccessibilityTrusted)")
        appState.updateAccessibilityState(isTrusted: promptedAccessibilityTrusted)
        if !promptedAccessibilityTrusted {
            appState.setStatus(.error("Enable Accessibility in Settings"))
        }

        Task {
            while !accessibilityTrusted() {
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return
                }
            }
            DiagnosticLog.write("AccessibilityTrust: polling observed trusted=true")
            if hotkeyMonitor.start() {
                appState.updateAccessibilityState(isTrusted: true)
                appState.setStatus(.idle)
            } else {
                appState.updateAccessibilityState(isTrusted: false, message: "Restart \(AppBrand.name)")
                appState.showError("Failed to start -- try restarting \(AppBrand.name)")
            }
        }
    }

    func refreshSetupHealth() {
        let isUITesting = ProcessInfo.processInfo.arguments.contains("--ui-testing")
        let isAutomationSmoke = Self.isAutomationSmokeProcess()
        defer {
            if isUITesting {
                uiTestingController?.writeStateSnapshot()
            }
        }
        if isUITesting {
            if ProcessInfo.processInfo.arguments.contains("--seed-setup-unknown") {
                appState.accessibilityState = .unknown
                appState.microphoneState = .unknown
                appState.apiKeyState = .unknown
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--seed-setup-failures") {
                appState.updateAccessibilityState(isTrusted: false)
                appState.updateMicrophoneState(isReady: false)
                appState.apiKeyState = .needsAction("Add Groq API key")
                appState.failSetupCheck("Enable Accessibility")
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--seed-microphone-unknown") {
                appState.updateAccessibilityState(isTrusted: true)
                appState.microphoneState = .unknown
                appState.apiKeyState = .ready
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--seed-microphone-denied") {
                appState.updateAccessibilityState(isTrusted: true)
                appState.updateMicrophoneState(isReady: false, message: "Allow microphone access")
                appState.apiKeyState = .ready
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--seed-microphone-timeout") {
                appState.updateAccessibilityState(isTrusted: true)
                appState.updateMicrophoneState(
                    isReady: false,
                    message: AppState.microphonePromptTimedOutMessage
                )
                appState.apiKeyState = .ready
                return
            }
            if ProcessInfo.processInfo.arguments.contains("--seed-permissions-ready-api-missing") {
                appState.updateAccessibilityState(isTrusted: true)
                appState.updateMicrophoneState(isReady: true)
                appState.apiKeyState = .needsAction("Add Groq API key")
                return
            }
            appState.updateAccessibilityState(isTrusted: true)
            appState.updateMicrophoneState(isReady: true)
            appState.apiKeyState = .ready
            return
        }
        let trusted = accessibilityTrusted()
        DiagnosticLog.write("SetupHealth: accessibilityTrusted=\(trusted)")
        let microphoneStatus = setupPermissionProvider.microphoneAuthorizationStatus
        appState.applySetupHealth(accessibilityTrusted: trusted, microphoneAuthorizationStatus: microphoneStatus)
        switch microphoneStatus {
        case .authorized:
            DiagnosticLog.write("SetupHealth: microphone=authorized")
            let inputDevices = AudioRecorder.availableInputDevices()
            appState.applyInputDeviceHealth(
                availableInputDevices: inputDevices,
                selectedInputDeviceUID: appState.selectedInputDeviceUID
            )
            DiagnosticLog.write(
                "SetupHealth: inputDevices count=\(inputDevices.count) selectedInput=\(appState.recordingInputPreferenceDescription) microphoneState=\(diagnosticMicrophoneState)"
            )
        case .denied, .restricted:
            DiagnosticLog.write("SetupHealth: microphone=denied")
        case .notDetermined:
            DiagnosticLog.write("SetupHealth: microphone=notDetermined")
        @unknown default:
            DiagnosticLog.write("SetupHealth: microphone=unknown")
        }
        DiagnosticLog.write("SetupHealth: refreshing API key state")
        if isAutomationSmoke {
            appState.apiKeyState = .ready
            DiagnosticLog.write("SetupHealth: automation smoke skipping API key keychain refresh")
            DiagnosticLog.write("SetupHealth: API key state refreshed")
            return
        }
        appState.refreshApiKeyState()
        DiagnosticLog.write("SetupHealth: API key state refreshed")
    }

    func refreshSetupHealthForVisibleMenu() {
        DiagnosticLog.write("SetupHealth: visible menu refresh")
        refreshSetupHealth()
        if accessibilityTrusted() {
            retryHotkeyMonitorAfterPermissionChange()
        }
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
        startSetupRefreshPolling()
    }

    func openMicrophoneSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }
        NSWorkspace.shared.open(url)
        startSetupRefreshPolling()
    }

    private func startSetupRefreshPolling() {
        guard !Self.isTestingProcess() else { return }
        setupRefreshTask?.cancel()
        setupRefreshTask = Task { @MainActor in
            for _ in 0..<60 {
                if Task.isCancelled { return }
                refreshSetupHealth()
                if accessibilityTrusted() {
                    retryHotkeyMonitorAfterPermissionChange()
                }
                if appState.areSystemPermissionsReady {
                    return
                }
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
            }
        }
    }

    private func retryHotkeyMonitorAfterPermissionChange() {
        guard !hotkeyMonitor.isRunning else { return }
        guard appState.status == .idle || appState.isError else { return }
        if hotkeyMonitor.start() {
            DiagnosticLog.write("HotkeyMonitor: permission refresh start succeeded")
            appState.updateAccessibilityState(isTrusted: true)
            appState.clearError()
        }
    }

    func checkMicrophonePermission() {
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            appState.updateMicrophoneState(isReady: true)
            DiagnosticLog.write("MicrophonePermission: ui-testing ready=true")
            return
        }

        Task { @MainActor in
            let result = await requestMicrophoneAccessIfNeeded()
            refreshSetupHealth()
            appState.updateMicrophoneState(
                isReady: result.isReady,
                message: microphoneRecoveryMessage(for: result)
            )
            DiagnosticLog.write("MicrophonePermission: checked ready=\(result.isReady)")
        }
    }

    private func beginSetupCheck() -> Bool {
        guard !appState.isSetupCheckRunning else { return false }
        guard appState.status == .idle || appState.isError,
              recordingController.canCheckInput else {
            appState.failSetupCheck("Wait until recording finishes")
            return false
        }

        appState.startSetupCheck()
        appState.clearRecordingInputFailure()
        return true
    }

    func runSetupCheck() {
        guard beginSetupCheck() else { return }

        Task { @MainActor in
            refreshSetupHealth()

            if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
                appState.completeSetupCheck()
                return
            }

            appState.refreshApiKeyState()
            if appState.selectedTranscriptionProvider.requiresAPIKey && !appState.hasApiKey {
                appState.refreshApiKeyState()
                appState.failSetupCheck("Add \(appState.selectedTranscriptionProvider.displayName) API key")
                return
            }
            let apiKey = appState.selectedProviderApiKey
            var setupSuccessDetail = "Ready to record"

            do {
                if !appState.selectedTranscriptionProvider.isManagedLocal,
                   appState.selectedTranscriptionProviderPresetID == .customOpenAICompatible,
                   appState.customTranscriptionBaseURLValue == nil {
                    appState.failSetupCheck("Invalid OpenAI-compatible base URL")
                    return
                }
                let requiredModels = requiredModelsForSetupCheck()
                let validation = try await transcriptionService.withProvider(appState.selectedTranscriptionProvider).validateProviderConfiguration(
                    apiKey: apiKey,
                    requiredModels: requiredModels
                )
                if validation == .reachableWithoutModelValidation {
                    DiagnosticLog.write("setupCheck: provider reachable but model validation skipped")
                    setupSuccessDetail = "Server reachable; model availability was not checked"
                }
                appState.apiKeyState = .ready
            } catch TranscriptionService.TranscriptionError.invalidApiKey {
                appState.apiKeyState = .needsAction("Invalid \(appState.selectedTranscriptionProvider.displayName) API key")
                appState.failSetupCheck("Invalid \(appState.selectedTranscriptionProvider.displayName) API key")
                return
            } catch TranscriptionService.TranscriptionError.invalidProviderURL {
                appState.failSetupCheck("Invalid OpenAI-compatible base URL")
                return
            } catch {
                let message = setupCheckErrorMessage(from: error)
                appState.failSetupCheck(message)
                return
            }

            guard accessibilityTrusted() else {
                appState.updateAccessibilityState(isTrusted: false)
                appState.failSetupCheck("Enable Accessibility")
                return
            }
            appState.updateAccessibilityState(isTrusted: true)

            if let message = await checkRecordingInput() {
                appState.failSetupCheck(message)
            } else {
                appState.completeSetupCheck(detail: setupSuccessDetail)
            }
        }
    }

    func retryRecordingInput() {
        guard appState.recordingInputFailure != nil, beginSetupCheck() else { return }

        Task { @MainActor in
            if let message = await checkRecordingInput() {
                appState.failSetupCheck(message)
            } else {
                appState.setupCheckState = .idle
                appState.feedbackMessage = "Microphone ready"
            }
        }
    }

    private func checkRecordingInput() async -> String? {
        let noAudioMessage = "No audio captured. Check the selected input and try again."
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing"), arguments.contains("--seed-recording-input-failure") {
            return noAudioMessage
        }
        #endif

        let microphoneResult = await requestMicrophoneAccessIfNeeded()
        guard microphoneResult.isReady else {
            let recoveryMessage = microphoneRecoveryMessage(for: microphoneResult)
            appState.updateMicrophoneState(isReady: false, message: recoveryMessage)
            return recoveryMessage
        }
        appState.updateMicrophoneState(isReady: true)
        appState.applyInputDeviceHealth(
            availableInputDevices: AudioRecorder.availableInputDevices(),
            selectedInputDeviceUID: appState.selectedInputDeviceUID
        )
        guard appState.microphoneState == .ready else {
            return AppState.noMicrophoneDetectedMessage
        }

        do {
            return try await recordingController.checkInput() ? nil : noAudioMessage
        } catch is CancellationError {
            return "Input check cancelled"
        } catch let failure as RecordingController.InputFailure {
            DiagnosticLog.write("setupCheck: microphone engine failed error=\(failure.underlyingError)")
            return recordInputStartFailure(failure)
        } catch {
            DiagnosticLog.write("setupCheck: recording failed error=\(error)")
            return "Couldn’t save the test recording."
        }
    }

    func validateSelectedProviderApiKey(_ key: String) async throws {
        _ = try await transcriptionService
            .withProvider(appState.selectedTranscriptionProvider)
            .validateProviderConfiguration(
                apiKey: key,
                requiredModels: requiredModelsForSetupCheck()
            )
    }

    private func requiredModelsForSetupCheck() -> [String] {
        var models = [appState.selectedTranscriptionModel]
        if appState.effectiveTranscriptProcessingMode != .raw {
            models.append(appState.transcriptCleanupModel)
        }
        return Array(Set(models))
    }

    private func setupCheckErrorMessage(from error: Error) -> String {
        if appState.selectedTranscriptionProvider.id == .openAICompatible {
            if error is URLError {
                return "Could not reach OpenAI-compatible transcription server"
            }
            if let transcriptionError = error as? TranscriptionService.TranscriptionError,
               transcriptionError == .invalidResponse {
                return "OpenAI-compatible transcription server returned an invalid response"
            }
        }
        return transcriptionController.errorMessage(from: error)
    }

    private func accessibilityTrusted() -> Bool {
        setupPermissionProvider.accessibilityTrusted
    }

    private func requestMicrophoneAccessIfNeeded() async -> MicrophoneAccessRequestResult {
        let status = setupPermissionProvider.microphoneAuthorizationStatus
        DiagnosticLog.write("MicrophonePermission: authorizationStatus=\(status.rawValue)")
        switch status {
        case .authorized:
            return .granted
        case .denied, .restricted:
            return .denied
        case .notDetermined:
            let result = await setupPermissionProvider.requestMicrophoneAccess()
            switch result {
            case .granted:
                DiagnosticLog.write("MicrophonePermission: requestAccess granted=true")
            case .denied:
                DiagnosticLog.write("MicrophonePermission: requestAccess granted=false")
            case .timedOut:
                DiagnosticLog.write("MicrophonePermission: requestAccess timedOut=true")
                startSetupRefreshPolling()
            }
            return result
        @unknown default:
            return .denied
        }
    }

    private func microphoneRecoveryMessage(for result: MicrophoneAccessRequestResult) -> String {
        switch result {
        case .granted:
            return "Microphone access granted"
        case .denied:
            return "Allow microphone access"
        case .timedOut:
            return AppState.microphonePromptTimedOutMessage
        }
    }

    func retryRecord(_ record: TranscriptionRecord) {
        guard appState.status == .idle || appState.isError else { return }
        guard let audioURL = record.audioFileURL else {
            appState.showError("Recording no longer available for retry")
            return
        }
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            appState.showError("Recording file was deleted -- cannot retry")
            return
        }

        appState.clearError()
        appState.transcriptionStage = .transcribingAudio
        appState.setStatus(.transcribing)
        appState.feedbackMessage = "Retrying transcription..."
        startTranscribingAnimation()

        // Tag the record ID so TranscriptionControllerDelegate callbacks know this is a retry
        retryingRecordID = record.id
        transcriptionTask = Task { @MainActor in
            await transcriptionController.retryTranscription(record: record)
        }
    }

    func saveVocabularyCorrectionAndRecleanHistoryRecord(
        writtenAs: String,
        correctVersion: String,
        note: String?,
        sourceRecordID: UUID,
        sourceAppName: String?
    ) async -> HistoryVocabularyRecleanResult {
        guard appState.canRecleanHistoryTranscripts else {
            return .cleanupUnavailable
        }
        guard appState.addVocabularyCorrection(
            writtenAs: writtenAs,
            correctVersion: correctVersion,
            note: note,
            sourceRecordID: sourceRecordID,
            sourceAppName: sourceAppName
        ) != nil else {
            return .saveRejected
        }
        guard let record = history.records.first(where: { $0.id == sourceRecordID }),
              let rawText = record.text else {
            return .cleanupFailed
        }

        let processed = await transcriptionController.recleanTranscript(
            rawText: rawText,
            context: "historyReclean"
        )
        guard !processed.cleanupFailed else {
            return .cleanupFailed
        }

        history.updateSuccess(id: sourceRecordID, text: processed.text)
        return .updated
    }

    func transformHistoryRecord(
        transformKind: HistoryTransformKind,
        sourceRecordID: UUID,
        text: String,
        sourceAppName: String?
    ) async -> HistoryTransformResult {
        guard appState.canTransformHistoryTranscripts else {
            return .cleanupUnavailable
        }
        guard history.records.contains(where: { $0.id == sourceRecordID && !$0.isFailure }) else {
            return .transformFailed
        }

        let processed = await transcriptionController.transformTranscript(
            rawText: text,
            transformKind: transformKind,
            context: "historyTransform"
        )
        guard !processed.transformFailed else {
            return .transformFailed
        }

        history.addTransformResult(
            text: processed.text,
            sourceRecordID: sourceRecordID,
            transformKind: transformKind,
            sourceAppName: sourceAppName
        )
        return .added
    }
}

// MARK: - TranscriptionControllerDelegate

extension AppDelegate: TranscriptionControllerDelegate {
    func transcriptionController(
        _ controller: TranscriptionController,
        didStartTranscribing audioURL: URL
    ) {
        DiagnosticLog.write("AppDelegate: transcriptionController didStartTranscribing=\(audioURL.lastPathComponent)")
        // Only set transcribing state if we're not already in it (retry path sets it earlier)
        if appState.status != .transcribing {
            soundPlayer.playStopSound()
            appState.transcriptionStage = .transcribingAudio
            appState.setStatus(.transcribing)
            startTranscribingAnimation()
        }

        if UserDefaults.standard.bool(forKey: "notificationsEnabled") {
            NotificationManager.shared.postTranscriptionStarted()
        }

        #if DEBUG
        if appState.mockTranscriptionEnabled {
            appState.feedbackMessage = "Mock transcription..."
        }
        #endif
    }

    func transcriptionController(
        _ controller: TranscriptionController,
        didTranscribe text: String,
        originalText: String,
        audioURL: URL,
        cleanupFailed: Bool,
        localCorrectionFallbackReason: LocalCorrectionFallbackReason?
    ) {
        DiagnosticLog.write("AppDelegate: transcriptionController didTranscribe textLength=\(text.count) cleanupFailed=\(cleanupFailed)")
        transcriptionTask = nil
        if Self.isE2ETranscriptionSmokeProcess() {
            let resultPath = ProcessInfo.processInfo.environment["E2E_RESULT_PATH"] ?? "/tmp/foil-e2e-result.txt"
            try? text.write(toFile: resultPath, atomically: true, encoding: .utf8)
        }
        stopTranscribingAnimation()
        appState.feedbackMessage = "Transcription ready"

        if recordingIsOnboardingPractice {
            recordingIsOnboardingPractice = false
            appState.onboardingTranscript = text
            appState.setStatus(.idle)
            pasteController.clearPendingTarget()
            try? FileManager.default.removeItem(at: audioURL)
            return
        }

        if let retryID = retryingRecordID {
            // Retry path: resolve the existing history record
            history.resolveRetry(
                id: retryID,
                text: text,
                originalText: originalText,
                sourceAppName: appState.capturedTargetName
            )
            retryingRecordID = nil
            appState.transcriptionStage = .pasting
            Task {
                await pasteController.pasteDirectly(text: text)
                if cleanupFailed {
                    appState.feedbackMessage = "Cleanup failed; pasted the fallback transcript."
                } else if localCorrectionFallbackReason == .inputTooLarge {
                    appState.feedbackMessage = "Local corrections skipped because the transcript exceeded 64 KiB."
                }
                if UserDefaults.standard.bool(forKey: "notificationsEnabled") {
                    NotificationManager.shared.postTranscriptionComplete(preview: text)
                }
                appState.setStatus(.idle)
            }
        } else {
            // Normal flow: add new success record, handle paste routing
            history.addSuccess(
                text: text,
                originalText: originalText,
                sourceAppName: appState.capturedTargetName
            )

            DiagnosticLog.write("paste decision: delegating to pasteController asyncOn=\(appState.asyncPasteEnabled) queuedOn=\(appState.queuedPasteEnabled) pendingTarget=\(String(describing: pasteController.pendingTarget))")
            appState.transcriptionStage = .pasting

            Task {
                if appState.queuedPasteEnabled {
                    let context = pasteController.consumePendingContext()
                    queuedPasteQueue.enqueue(
                        text: text,
                        target: context.target,
                        recordingStartTime: context.recordingStartTime ?? Date()
                    )
                    appState.feedbackMessage = "Transcript queued"
                    appState.floatingStatusTransientVisible = true
                } else {
                    let delivery = await pasteController.paste(text: text) {
                        guard let window = studioAnchor.window, window.isVisible else { return nil }
                        return StudioPasteHandoff(window: window, dismissMenu: StudioWindowAnchor.dismissMenu)
                    }
                    guard delivery != nil else {
                        try? FileManager.default.removeItem(at: audioURL)
                        return
                    }
                }
                if cleanupFailed {
                    appState.feedbackMessage = "Cleanup failed; pasted the fallback transcript."
                } else if localCorrectionFallbackReason == .inputTooLarge {
                    appState.feedbackMessage = "Local corrections skipped because the transcript exceeded 64 KiB."
                }
                if UserDefaults.standard.bool(forKey: "notificationsEnabled") {
                    NotificationManager.shared.postTranscriptionComplete(preview: text)
                }
                appState.setStatus(.idle)
                try? FileManager.default.removeItem(at: audioURL)
            }
        }
    }

    func transcriptionController(
        _ controller: TranscriptionController,
        didFail error: Error,
        errorMessage: String,
        audioURL: URL,
        format: AudioFormat,
        appContext: CleanupAppContext?
    ) {
        DiagnosticLog.write("AppDelegate: transcriptionController didFail errorMessage=\(errorMessage)")
        transcriptionTask = nil
        stopTranscribingAnimation()

        if recordingIsOnboardingPractice {
            recordingIsOnboardingPractice = false
            pasteController.clearPendingTarget()
            try? FileManager.default.removeItem(at: audioURL)
            appState.showError(errorMessage)
            return
        }

        if let retryID = retryingRecordID {
            // Retry path: update the existing history record
            history.resolveRetryFailure(id: retryID, error: errorMessage)
            retryingRecordID = nil
        } else if error is NoApiKeyError {
            // No API key: clear pending state, don't preserve audio
            pasteController.clearPendingTarget()
            appState.refreshApiKeyState()
            try? FileManager.default.removeItem(at: audioURL)
            history.addFailure(
                error: "No API key",
                audioFileURL: nil,
                sourceAppName: appContext?.displayName,
                sourceAppBundleIdentifier: appContext?.bundleIdentifier,
                sourceAppPath: appContext?.appPath
            )
        } else {
            // Normal failure: preserve audio for retry
            pasteController.clearPendingTarget()
            history.addFailure(
                error: errorMessage,
                audioFileURL: audioURL,
                sourceAppName: appContext?.displayName,
                sourceAppBundleIdentifier: appContext?.bundleIdentifier,
                sourceAppPath: appContext?.appPath
            )
            // Do NOT delete audio file -- preserved for retry
        }

        appState.showError(errorMessage)
        if UserDefaults.standard.bool(forKey: "notificationsEnabled") {
            NotificationManager.shared.postTranscriptionFailed(errorMessage: errorMessage)
        }
    }

    func transcriptionController(
        _ controller: TranscriptionController,
        didDetectNoRecognizableAudio audioURL: URL,
        format: AudioFormat
    ) {
        DiagnosticLog.write("AppDelegate: transcriptionController didDetectNoRecognizableAudio")
        transcriptionTask = nil
        stopTranscribingAnimation()
        pasteController.clearPendingTarget()

        if let retryID = retryingRecordID {
            history.resolveRetryFailure(id: retryID, error: "No recognizable audio")
            retryingRecordID = nil
        } else {
            try? FileManager.default.removeItem(at: audioURL)
        }

        appState.recordNoAudioCaptured()
    }
}

// MARK: - RecordingControllerDelegate

extension AppDelegate: RecordingControllerDelegate {
    func recordingControllerDidBeginStartup(_ controller: RecordingController) {
        syncFloatingStatusPanels()
    }

    func recordingControllerDidStart(_ controller: RecordingController) {
        DiagnosticLog.write("AppDelegate: recordingControllerDidStart")
        syncFloatingStatusPanels()
        appState.clearRecordingInputFailure()
        appState.updateMicrophoneState(isReady: true)
        postBuiltInMicBluetoothGuidanceIfNeeded()
        if let browserMediaSessionID = browserMediaController.recordingDidStart() {
            Task {
                await browserMediaController.pausePlayingMedia(for: browserMediaSessionID)
            }
        }
    }

    func recordingController(
        _ controller: RecordingController,
        didStopWithURL audioURL: URL,
        format: AudioFormat
    ) {
        DiagnosticLog.write("AppDelegate: recordingController didStopWithURL=\(audioURL.lastPathComponent)")
        browserMediaController.recordingDidEnd(reason: .stopped)
        let appContext = recordingCleanupAppContext
        let processingSnapshot = recordingProcessingSnapshot
        recordingCleanupAppContext = nil
        recordingProcessingSnapshot = nil
        transcriptionTask = Task { @MainActor in
            await transcriptionController.transcribe(
                audioURL: audioURL,
                format: format,
                appContext: appContext,
                processingSnapshot: processingSnapshot
            )
        }
    }

    func recordingControllerDidStopWithNoAudio(_ controller: RecordingController) {
        DiagnosticLog.write("AppDelegate: recordingControllerDidStopWithNoAudio")
        browserMediaController.recordingDidEnd(reason: .noAudio)
        recordingCleanupAppContext = nil
        recordingProcessingSnapshot = nil
        stopTranscribingAnimation()
    }

    func recordingControllerDidCancel(_ controller: RecordingController) {
        DiagnosticLog.write("AppDelegate: recordingControllerDidCancel")
        browserMediaController.recordingDidEnd(reason: .cancelled)
        recordingCleanupAppContext = nil
        recordingProcessingSnapshot = nil
        appState.setStatus(.idle)
        appState.feedbackMessage = "Recording cancelled"
        pasteController.clearPendingTarget()
        syncFloatingStatusPanels()
    }

    func recordingController(_ controller: RecordingController, didFailWithError error: Error) {
        DiagnosticLog.write("AppDelegate: recordingController didFailWithError=\(error)")
        browserMediaController.recordingDidEnd(reason: .failed)
        recordingCleanupAppContext = nil
        recordingProcessingSnapshot = nil
        pasteController.clearPendingTarget()
        if let failure = error as? RecordingController.InputFailure {
            appState.showError(recordInputStartFailure(failure))
        } else {
            appState.showError("Couldn’t save the recording.")
        }
        syncFloatingStatusPanels()
    }

    private func recordInputStartFailure(_ failure: RecordingController.InputFailure) -> String {
        appState.recordInputStartFailure(
            device: failure.device,
            authorizationStatus: setupPermissionProvider.microphoneAuthorizationStatus,
            availableInputs: AudioRecorder.availableInputDevices()
        )
    }

    private var diagnosticMicrophoneState: String {
        switch appState.microphoneState {
        case .unknown:
            return "unknown"
        case .ready:
            return "ready"
        case .needsAction(let message):
            return "needsAction(\(message))"
        }
    }

    private func postBuiltInMicBluetoothGuidanceIfNeeded() {
        guard UserDefaults.standard.bool(forKey: "notificationsEnabled"),
              AudioRecorder.defaultOutputDevice()?.transport.isBluetooth == true else {
            return
        }
        let availableInputDevices = AudioRecorder.availableInputDevices()
        let selectedInputDevice = AudioRecorder.inputPreparationDecision(
            selectedUID: appState.selectedInputDeviceUID,
            devices: availableInputDevices,
            defaultInputDeviceID: AudioRecorder.defaultInputDeviceID()
        ).effectiveDevice
        let hasShownNotice = UserDefaults.standard.bool(forKey: BluetoothMicGuidance.shownDefaultsKey)
        guard BluetoothMicGuidance.shouldShowNotice(
            selectedInputDevice: selectedInputDevice,
            availableInputDevices: availableInputDevices,
            hasShownNotice: hasShownNotice
        ) else {
            return
        }

        UserDefaults.standard.set(true, forKey: BluetoothMicGuidance.shownDefaultsKey)
        DiagnosticLog.write("BluetoothMicGuidance: posting built-in mic Bluetooth guidance")
        NotificationManager.shared.postBuiltInMicBluetoothGuidance()
    }
}

// MARK: - PasteControllerDelegate

extension AppDelegate: PasteControllerDelegate {
    func pasteController(_ controller: PasteController, didPaste text: String, delivery: PasteDelivery) {
        recordPaste(delivery)
    }
}
