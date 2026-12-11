import AVFoundation
import CryptoKit
import XCTest
import CoreGraphics
@testable import Foil

private final class AppStateTestSingleInstanceGuard: SingleInstanceGuarding {
    func activateExistingInstanceIfRunning() -> Bool { false }
}

@MainActor
final class AppStateTests: XCTestCase {
    private var testDirectory: URL!

    private final class StubTransport: TranscriptionTransport {
        var requests: [URLRequest] = []
        let handler: (URLRequest) async throws -> (Data, URLResponse)

        init(handler: @escaping (URLRequest) async throws -> (Data, URLResponse)) {
            self.handler = handler
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            requests.append(request)
            return try await handler(request)
        }
    }

    private final class SpyBridgeTransport: LocalBridgeTransporting {
        private(set) var isAdvertising = false
        private(set) var isListening = false
        private(set) var lastAdvertisement: LocalBridgeAdvertisement?
        private(set) var startCalls = 0

        func start(advertisement: LocalBridgeAdvertisement) throws {
            startCalls += 1
            lastAdvertisement = advertisement
            isAdvertising = true
            isListening = true
        }

        func stop() {
            lastAdvertisement = nil
            isAdvertising = false
            isListening = false
        }
    }

    override func setUpWithError() throws {
        clearPersistedAppStateDefaults()
        testDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoilAppStateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: true)
        KeychainHelper.storageDirectoryOverride = testDirectory
        KeychainHelper.serviceOverride = "com.neonwatty.Foil.app-state-tests.\(UUID().uuidString)"
        KeychainHelper.accountOverride = "groq-api-key-app-state-tests"
    }

    override func tearDown() {
        KeychainHelper.delete()
        KeychainHelper.delete(for: .openAI)
        KeychainHelper.delete(for: .openAICompatible)
        KeychainHelper.deleteCleanupApiKey(for: .customOpenAICompatibleChat)
        KeychainHelper.storageDirectoryOverride = nil
        KeychainHelper.serviceOverride = nil
        KeychainHelper.accountOverride = nil
        try? FileManager.default.removeItem(at: testDirectory)
        testDirectory = nil

        clearPersistedAppStateDefaults()
    }

    private func clearPersistedAppStateDefaults() {
        UserDefaults.standard.removeObject(forKey: "audioFormat")
        UserDefaults.standard.removeObject(forKey: "keepOnClipboard")
        UserDefaults.standard.removeObject(forKey: "recordingMode")
        UserDefaults.standard.removeObject(forKey: "hotkeyChoice")
        UserDefaults.standard.removeObject(forKey: "customHotkeyKeyCode")
        UserDefaults.standard.removeObject(forKey: "customHotkeyModifiers")
        UserDefaults.standard.removeObject(forKey: "customHotkeyLabel")
        UserDefaults.standard.removeObject(forKey: "language")
        UserDefaults.standard.removeObject(forKey: "asyncPasteEnabled")
        UserDefaults.standard.removeObject(forKey: "queuedPasteEnabled")
        UserDefaults.standard.removeObject(forKey: "queuedPasteMode")
        UserDefaults.standard.removeObject(forKey: "experimentalSkyLightPasteEnabled")
        UserDefaults.standard.removeObject(forKey: "pauseBrowserMediaWhileRecording")
        UserDefaults.standard.removeObject(forKey: "localBridgeEnabled")
        UserDefaults.standard.removeObject(forKey: "showLiveFeedbackHUD")
        UserDefaults.standard.removeObject(forKey: "showFloatingStatus")
        UserDefaults.standard.removeObject(forKey: "showIdleIndicator")
        UserDefaults.standard.removeObject(forKey: "onboardingStep")
        UserDefaults.standard.removeObject(forKey: "mockTranscriptionEnabled")
        UserDefaults.standard.removeObject(forKey: "transcriptProcessingMode")
        UserDefaults.standard.removeObject(forKey: "transcriptCleanupModel")
        UserDefaults.standard.removeObject(forKey: "openAITranscriptCleanupModel")
        UserDefaults.standard.removeObject(forKey: "transcriptCleanupProvider")
        UserDefaults.standard.removeObject(forKey: "customTranscriptCleanupBaseURL")
        UserDefaults.standard.removeObject(forKey: "customTranscriptCleanupModel")
        UserDefaults.standard.removeObject(forKey: "customCleanupPrompt.cleanUp")
        UserDefaults.standard.removeObject(forKey: "customCleanupPrompt.rewriteClearly")
        UserDefaults.standard.removeObject(forKey: "customCleanupPrompt.bulletize")
        UserDefaults.standard.removeObject(forKey: "customCleanupPrompt.numbered")
        UserDefaults.standard.removeObject(forKey: "customCleanupPrompt.summarize")
        UserDefaults.standard.removeObject(forKey: "transcriptCleanupPreferredTerms")
        UserDefaults.standard.removeObject(forKey: "transcriptCleanupVocabularyCorrections")
        UserDefaults.standard.removeObject(forKey: "deletedVocabularyCorrectionUndo")
        UserDefaults.standard.removeObject(forKey: "transcriptCleanupVocabularyTerms")
        UserDefaults.standard.removeObject(forKey: "cleanupGroups")
        UserDefaults.standard.removeObject(forKey: "usageMetricsEnabled")
        UserDefaults.standard.removeObject(forKey: "agentAccessEnabled")
        UserDefaults.standard.removeObject(forKey: "selectedInputDeviceUID")
        UserDefaults.standard.removeObject(forKey: "transcriptionProvider")
        UserDefaults.standard.removeObject(forKey: "transcriptionProviderPreset")
        UserDefaults.standard.removeObject(forKey: "managedLocalEnabled")
        UserDefaults.standard.removeObject(forKey: "managedLocalRequested")
        UserDefaults.standard.removeObject(forKey: "managedDictationLanguage")
        UserDefaults.standard.removeObject(forKey: "customTranscriptionBaseURL")
        UserDefaults.standard.removeObject(forKey: "customTranscriptionModel")
    }

    private static func httpResponse(statusCode: Int, url: URL = URL(string: "http://127.0.0.1:8080/v1/models")!) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
    }

    private func markSetupReady(_ state: AppState) {
        state.updateAccessibilityState(isTrusted: true)
        state.updateMicrophoneState(isReady: true)
        state.apiKeyState = .ready
    }

    func testTestProcessKeepsManagedModelsOutOfProductionApplicationSupport() throws {
        let delegate = AppDelegate(singleInstanceGuard: AppStateTestSingleInstanceGuard())
        let modelRoot = try XCTUnwrap(delegate.appState.managedLocalModels?.store.root)
        let testing = try XCTUnwrap(AppDelegate.testingStorageConfiguration())

        XCTAssertTrue(
            modelRoot.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path),
            "Test model storage must stay under the temporary directory, got \(modelRoot.path)"
        )
        XCTAssertEqual(
            delegate.appState.localCorrectionStorageFile.standardizedFileURL,
            testing.localCorrectionsFile.standardizedFileURL,
            "Test correction storage must use the same per-session root as the remaining test state"
        )
    }

    func testUITestingStorageRootIsStableAcrossRelaunchAndCannotFollowInjectedIdentifier() throws {
        let environment = [
            "FOIL_UITEST_SESSION_ID":
                "/Users/example/Library/Application Support/Foil/foil-ui-tests-state-42"
        ]
        let first = try XCTUnwrap(AppDelegate.testingStorageConfiguration(
            arguments: ["Foil", "--ui-testing"],
            environment: environment,
            processIdentifier: 101
        ))
        let relaunched = try XCTUnwrap(AppDelegate.testingStorageConfiguration(
            arguments: ["Foil", "--ui-testing"],
            environment: environment,
            processIdentifier: 202
        ))
        let sanitizedIdentifier = environment["FOIL_UITEST_SESSION_ID"]!.unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) ? Character(String($0)) : "_"
        }
        let expectedRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoilTests", isDirectory: true)
            .appendingPathComponent(String(sanitizedIdentifier), isDirectory: true)

        XCTAssertEqual(first.root.standardizedFileURL, expectedRoot.standardizedFileURL)
        XCTAssertEqual(relaunched.root.standardizedFileURL, expectedRoot.standardizedFileURL)
        let agentAccessDigest = SHA256.hash(data: Data(String(sanitizedIdentifier).utf8))
            .prefix(4)
            .map { String(format: "%02x", $0) }
            .joined()
        XCTAssertEqual(first.agentAccessRoot, FileManager.default.temporaryDirectory)
        XCTAssertEqual(relaunched.agentAccessRoot, FileManager.default.temporaryDirectory)
        XCTAssertEqual(first.agentAccessDirectoryName, agentAccessDigest)
        XCTAssertEqual(relaunched.agentAccessDirectoryName, agentAccessDigest)
        XCTAssertNoThrow(try AgentAccessPaths(
            applicationSupportRoot: first.agentAccessRoot,
            directoryName: first.agentAccessDirectoryName
        ).validateSocketPath())
        let hostedRunnerTemporaryDirectory = URL(
            fileURLWithPath: "/Users/runner/Library/Containers/com.neonwatty.FoilUITests.xctrunner/Data/tmp",
            isDirectory: true
        )
        XCTAssertNoThrow(try AgentAccessPaths(
            applicationSupportRoot: hostedRunnerTemporaryDirectory,
            directoryName: first.agentAccessDirectoryName
        ).validateSocketPath())
        XCTAssertEqual(first.modelRoot.deletingLastPathComponent(), first.root)
        XCTAssertEqual(
            first.localCorrectionsFile,
            first.root.appendingPathComponent("LocalCorrections", isDirectory: true)
                .appendingPathComponent(LocalCorrectionStore.fileName)
        )
        XCTAssertTrue(first.defaultsSuiteName.hasPrefix("com.neonwatty.Foil.UITests."))
    }

    func testDedicatedUITestIdentityUsesItsOwnDefaultsDomain() {
        XCTAssertEqual(
            AppState.uiTestingDefaultsDomainName(bundleIdentifier: "com.neonwatty.Foil.UITesting"),
            "com.neonwatty.Foil.UITesting"
        )
        XCTAssertEqual(
            AppState.uiTestingDefaultsDomainName(bundleIdentifier: AppBrand.productionBundleIdentifier),
            "com.neonwatty.Foil.UITests"
        )
    }

    func testUITestLaunchDoesNotProbeInstalledDevelopmentApp() {
        var probed = false
        let exists = AppDelegate.developmentAppExistsForDebugRedirect(
            isTesting: true,
            isAutomationSmoke: false,
            isE2ESmoke: false
        ) {
            probed = true
            return true
        }

        XCTAssertFalse(exists)
        XCTAssertFalse(probed)
    }

    func testInitialStatusIsIdle() {
        let state = AppState()
        XCTAssertEqual(state.status, .idle)
    }

    func testFirstRunRecommendsLocalWithoutOverwritingExistingProvider() {
        let state = AppState()
        state.recommendLocalForFirstRun()
        XCTAssertEqual(state.effectiveTranscriptionMode, .managedLocal)
        XCTAssertEqual(state.selectedTranscriptionProviderPresetID, .groq)
        XCTAssertFalse(state.selectedTranscriptionProvider.requiresAPIKey)
        state.selectedTranscriptionProviderPresetID = .openAIWhisper
        let reloaded = AppState()
        reloaded.recommendLocalForFirstRun()
        XCTAssertEqual(reloaded.effectiveTranscriptionMode, .openAI)
        XCTAssertEqual(reloaded.selectedTranscriptionProviderPresetID, .openAIWhisper)
    }

    func testOnboardingProgressResumesBeforeUnsavedPracticeTranscript() {
        let state = AppState()
        state.onboardingStep = 5
        state.onboardingTranscript = "private practice"
        let reloaded = AppState()
        XCTAssertEqual(reloaded.onboardingStep, 4)
        XCTAssertFalse(reloaded.hasPracticeTranscript)
        state.onboardingTranscript = "  \n "
        XCTAssertFalse(state.hasPracticeTranscript)
    }

    func testIdleIndicatorIsOptInAndDetailedIndicatorDoesNotDuplicateCompact() {
        let state = AppState()
        XCTAssertFalse(state.shouldShowLiveAudioSignifier)
        state.showIdleIndicator = true
        XCTAssertTrue(state.shouldShowLiveAudioSignifier)
        state.showFloatingStatus = true
        state.setStatus(.recording)
        XCTAssertTrue(state.shouldShowFloatingStatus)
        XCTAssertFalse(state.shouldShowLiveAudioSignifier)
    }

    func testUnverifiedPasteOffersCopyWithoutClaimingDelivery() {
        let state = AppState()
        markSetupReady(state)
        for delivery in [PasteDelivery.currentAppCommandPosted, .asyncCommandPosted, .asyncChoreography] {
            state.recordPaste(delivery)
            let presentation = state.sessionPresentation(hotkeyLabel: "Fn", hasRetryableFailure: false, hasLastSuccess: true)
            XCTAssertFalse(presentation.detail.contains("Delivered"))
            XCTAssertEqual(presentation.tone, .neutral)
            XCTAssertEqual(presentation.primaryAction, .copy)
            XCTAssertEqual(state.recordingResultLabel, delivery.userMessage)
        }
    }

    func testClipboardRecoveryStaysVisibleWhenDetailedFeedbackIsOff() {
        let state = AppState()
        state.showFloatingStatus = false
        state.recordPaste(.clipboardFallback)
        XCTAssertTrue(state.shouldShowFloatingStatus)
        XCTAssertFalse(state.recordingResultLabel.contains("delivered"))
        state.hideFloatingStatus()
        XCTAssertFalse(state.shouldShowFloatingStatus)
        XCTAssertFalse(state.shouldShowLiveAudioSignifier)
    }

    func testDictationInstructionsFollowShortcutAndMode() {
        let state = AppState()
        state.hotkeyChoice = .globeFn
        XCTAssertEqual(state.dictationInstruction, "Hold Globe/Fn, speak, then release.")
        state.recordingMode = .toggle
        XCTAssertEqual(state.dictationInstruction, "Press Globe/Fn to start and again to stop.")
        state.hotkeyChoice = .custom
        state.customHotkeyLabel = "Control-D"
        XCTAssertTrue(state.dictationInstruction.contains("Control-D"))
    }

    func testOtherAudioPolicyDefaultsToUnaffected() {
        let state = AppState()

        XCTAssertFalse(state.pauseBrowserMediaWhileRecording)
        XCTAssertEqual(state.otherAudioPolicyDiagnosticDescription, "unaffected")
    }

    func testUsageMetricsEnabledDefaultsToTrue() {
        let state = AppState()

        XCTAssertTrue(state.usageMetricsEnabled)
    }

    func testUsageMetricsEnabledPersists() {
        let state = AppState()
        state.usageMetricsEnabled = false

        let reloaded = AppState()

        XCTAssertFalse(reloaded.usageMetricsEnabled)
    }

    func testOtherAudioPolicyPreservesPersistedBrowserMediaOptIn() {
        UserDefaults.standard.set(true, forKey: "pauseBrowserMediaWhileRecording")

        let state = AppState()

        XCTAssertTrue(state.pauseBrowserMediaWhileRecording)
        XCTAssertEqual(state.otherAudioPolicyDiagnosticDescription, "pause supported browser media")
    }

    func testTransitionToRecording() {
        let state = AppState()
        state.setStatus(.recording)
        XCTAssertEqual(state.status, .recording)
    }

    func testAudioLevelUpdatesOnlyWhileRecordingAndRemainBounded() {
        let state = AppState()

        state.recordAudioLevel(0.8)
        XCTAssertEqual(state.audioLevelHistory.last, 0)

        state.setStatus(.recording)
        state.recordAudioLevel(1.4)
        state.recordAudioLevel(-0.5)

        XCTAssertEqual(state.audioLevelHistory.count, 18)
        XCTAssertEqual(state.audioLevelHistory[state.audioLevelHistory.count - 2], 1, accuracy: 0.001)
        XCTAssertEqual(state.audioLevelHistory.last ?? -1, 0.45, accuracy: 0.001)
    }

    func testAudioLevelsResetWhenRecordingEnds() {
        let state = AppState()
        state.setStatus(.recording)
        state.recordAudioLevel(0.9)

        state.setStatus(.idle)

        XCTAssertEqual(state.audioLevelHistory, Array(repeating: 0, count: 18))
    }

    func testRecordingControlsRequireReadyIdleState() {
        let state = AppState()

        XCTAssertFalse(state.canStartRecordingControl)
        XCTAssertFalse(state.canStopRecordingControl)
        XCTAssertFalse(state.canCancelRecordingControl)

        markSetupReady(state)

        XCTAssertTrue(state.canStartRecordingControl)
        XCTAssertFalse(state.canStopRecordingControl)
        XCTAssertFalse(state.canCancelRecordingControl)
    }

    func testRecordingControlsSwitchWhileRecording() {
        let state = AppState()
        markSetupReady(state)

        state.setStatus(.recording)

        XCTAssertFalse(state.canStartRecordingControl)
        XCTAssertTrue(state.canStopRecordingControl)
        XCTAssertTrue(state.canCancelRecordingControl)
    }

    func testRecordingControlsDisabledWhileTranscribing() {
        let state = AppState()
        markSetupReady(state)

        state.setStatus(.transcribing)

        XCTAssertFalse(state.canStartRecordingControl)
        XCTAssertFalse(state.canStopRecordingControl)
        XCTAssertFalse(state.canCancelRecordingControl)
    }

    func testTransitionToTranscribing() {
        let state = AppState()
        state.setStatus(.transcribing)
        XCTAssertEqual(state.status, .transcribing)
        XCTAssertEqual(state.transcriptionStage, .transcribingAudio)
    }

    func testShowErrorSetsErrorStatus() {
        let state = AppState()
        state.showError("something broke")
        XCTAssertEqual(state.status, .error("something broke"))
    }

    func testErrorPersistsUntilCleared() {
        let state = AppState()
        state.showError("persistent error")
        XCTAssertEqual(state.status, .error("persistent error"))
    }

    func testClearErrorResetsToIdle() {
        let state = AppState()
        state.showError("will be cleared")
        state.clearError()
        XCTAssertEqual(state.status, .idle)
        XCTAssertNil(state.transcriptionStage)
    }

    func testClearErrorNoOpWhenNotError() {
        let state = AppState()
        state.setStatus(.recording)
        state.clearError()
        XCTAssertEqual(state.status, .recording)
    }

    // MARK: - Setup health

    func testSetupHealthDefaultsUnknownAndRequiresAttention() {
        let state = AppState()

        XCTAssertEqual(state.accessibilityState, .unknown)
        XCTAssertEqual(state.microphoneState, .unknown)
        XCTAssertEqual(state.apiKeyState, .unknown)
        XCTAssertFalse(state.isSetupReady)
        XCTAssertTrue(state.needsSetupAttention)
    }

    func testSetupHealthNeedsAttentionWhenPermissionNeedsAction() {
        let state = AppState()

        state.updateAccessibilityState(isTrusted: false)

        XCTAssertEqual(state.accessibilityState, .needsAction("Enable Accessibility"))
        XCTAssertTrue(state.needsSetupAttention)
        XCTAssertEqual(state.menuBarIcon, "exclamationmark.triangle.fill")
    }

    func testAccessibilityRecoveryDetailExplainsStaleIdentityRepairPath() {
        let detail = AppState.accessibilityRecoveryDetail(isDebugBuild: false)

        XCTAssertTrue(detail.contains("Return to Foil"))
        XCTAssertTrue(detail.contains("remove the old Foil entry"))
        XCTAssertTrue(detail.contains("quit"))
        XCTAssertTrue(detail.contains("reopen"))
        XCTAssertFalse(detail.contains("make prepare-local-permissions-qa"))
    }

    func testDebugAccessibilityRecoveryDetailDoesNotExposeDeveloperCommand() {
        let detail = AppState.accessibilityRecoveryDetail(isDebugBuild: true)

        XCTAssertTrue(detail.contains("Xcode builds"))
        XCTAssertTrue(detail.contains("Foil Dev"))
        XCTAssertTrue(detail.contains("already enabled"))
        XCTAssertTrue(detail.contains("remove its old entry"))
        XCTAssertFalse(detail.contains("make prepare-local-permissions-qa"))
    }

    func testSetupHealthReadyClearsAttention() {
        let state = AppState()

        state.updateAccessibilityState(isTrusted: false)
        state.updateAccessibilityState(isTrusted: true)
        state.updateMicrophoneState(isReady: true)
        state.apiKeyState = .ready

        XCTAssertTrue(state.isSetupReady)
        XCTAssertEqual(state.accessibilityState, .ready)
        XCTAssertFalse(state.needsSetupAttention)
        XCTAssertEqual(state.menuBarIcon, "waveform")
    }

    func testApplyingSetupHealthRefreshClearsStalePermissionWarnings() {
        let state = AppState()

        state.updateAccessibilityState(isTrusted: false)
        state.updateMicrophoneState(isReady: false)
        state.apiKeyState = .ready

        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)

        XCTAssertEqual(state.accessibilityState, .ready)
        XCTAssertEqual(state.microphoneState, .ready)
        XCTAssertTrue(state.isSetupReady)
    }

    func testApplyingSetupHealthDoesNotClearUnrelatedFailures() {
        let state = AppState()
        state.setStatus(.error("Cannot reach local whisper.cpp"))
        state.failSetupCheck("Add Groq API key")

        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)

        XCTAssertEqual(state.status, .error("Cannot reach local whisper.cpp"))
        XCTAssertEqual(state.setupCheckState, .failed("Add Groq API key"))
    }

    func testInputDeviceHealthReportsNoMicrophoneDistinctFromPermissionDenied() {
        let state = AppState()

        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)
        state.apiKeyState = .ready
        state.applyInputDeviceHealth(availableInputDevices: [])

        XCTAssertEqual(state.microphoneState, .needsAction(AppState.noMicrophoneDetectedMessage))
        XCTAssertFalse(state.isSetupReady)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )
        XCTAssertEqual(presentation.detail, "Connect or select a working microphone before recording")
        XCTAssertEqual(presentation.primaryAction, .openRecordingSettings)
    }

    func testAuthorizedAirPodsFailureOffersBuiltInInputAndSurvivesPermissionRefresh() {
        let state = AppState()
        let airPods = AudioRecorder.AudioDevice(
            id: 10, uid: "airpods", name: "AirPods", isInput: true, transport: .bluetooth
        )
        let builtIn = AudioRecorder.AudioDevice(
            id: 20, uid: "built-in", name: "MacBook Microphone", isInput: true, transport: .builtIn
        )
        state.selectedInputDeviceUID = airPods.uid
        defer { state.selectedInputDeviceUID = nil }
        let message = state.recordInputStartFailure(
            device: airPods, authorizationStatus: .authorized, availableInputs: [airPods, builtIn]
        )
        state.showError(message)
        state.failSetupCheck(message)
        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)

        XCTAssertEqual(state.microphoneState, .ready)
        XCTAssertEqual(message, "Couldn’t start the microphone on AirPods.")
        XCTAssertEqual(state.recordingInputFailure?.builtInMicrophone, builtIn)
        XCTAssertNil(state.sessionPresentation(
            hotkeyLabel: "Right Command", hasRetryableFailure: false, hasLastSuccess: false
        ).primaryAction)

        state.useBuiltInMicrophoneAfterFailure()

        XCTAssertEqual(state.selectedInputDeviceUID, builtIn.uid)
        XCTAssertEqual(AppState().selectedInputDeviceUID, builtIn.uid)
        XCTAssertNil(state.recordingInputFailure)
        XCTAssertEqual(state.status, .idle)
        XCTAssertEqual(state.setupCheckState, .idle)
    }

    func testSavedSystemDefaultPreferenceUsesAutomatic() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "selectedInputDeviceUID")
        defaults.set(true, forKey: "followsSystemInputDevice")
        defer { defaults.removeObject(forKey: "followsSystemInputDevice") }

        let state = AppState()

        XCTAssertNil(state.selectedInputDeviceUID)
        XCTAssertEqual(state.recordingInputPreferenceDescription, "Automatic")
    }

    func testDeniedMicrophoneStillOffersPrivacySettings() {
        let state = AppState()
        let airPods = AudioRecorder.AudioDevice(
            id: 10, uid: "airpods", name: "AirPods", isInput: true, transport: .bluetooth
        )
        state.showError(state.recordInputStartFailure(
            device: airPods, authorizationStatus: .denied, availableInputs: [airPods]
        ))

        XCTAssertEqual(state.microphoneState, .needsAction("Allow microphone access"))
        XCTAssertNil(state.recordingInputFailure)
        XCTAssertEqual(state.sessionPresentation(
            hotkeyLabel: "Right Command", hasRetryableFailure: false, hasLastSuccess: false
        ).primaryAction, .openMicrophone)
    }

    func testMicrophonePromptTimeoutShowsManualPrivacyRecovery() {
        let state = AppState()

        state.updateAccessibilityState(isTrusted: true)
        state.updateMicrophoneState(isReady: false, message: AppState.microphonePromptTimedOutMessage)
        state.apiKeyState = .ready

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Setup needed")
        XCTAssertEqual(presentation.detail, AppState.microphonePromptTimedOutMessage)
        XCTAssertEqual(presentation.primaryAction, .openMicrophone)
    }

    func testInputDeviceHealthKeepsSetupReadyWhenSavedDeviceIsMissingButFallbackExists() {
        let state = AppState()
        let builtIn = AudioRecorder.AudioDevice(
            id: 20,
            uid: "built-in",
            name: "MacBook Microphone",
            isInput: true,
            transport: .builtIn
        )

        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)
        state.apiKeyState = .ready
        state.applyInputDeviceHealth(
            availableInputDevices: [builtIn],
            selectedInputDeviceUID: "missing"
        )

        XCTAssertEqual(state.microphoneState, .ready)
        XCTAssertTrue(state.isSetupReady)
    }

    func testSystemPermissionsReadyDoesNotRequireApiKey() {
        let state = AppState()

        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)
        state.apiKeyState = .needsAction("Add Groq API key")

        XCTAssertTrue(state.areSystemPermissionsReady)
        XCTAssertFalse(state.isSetupReady)
        XCTAssertFalse(state.canStartRecordingControl)
    }

    func testApplyingSetupHealthMapsMicrophoneAuthorizationStatuses() {
        let cases: [(AVAuthorizationStatus, AppState.PermissionState, Bool)] = [
            (.authorized, .ready, true),
            (.denied, .needsAction("Allow microphone access"), false),
            (.restricted, .needsAction("Allow microphone access"), false),
            (.notDetermined, .unknown, false)
        ]

        for (status, expectedMicrophoneState, expectedSetupReady) in cases {
            let state = AppState()
            state.updateAccessibilityState(isTrusted: false)
            state.updateMicrophoneState(isReady: true)
            state.apiKeyState = .ready

            state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: status)

            XCTAssertEqual(state.accessibilityState, .ready, "accessibility should refresh for \(status)")
            XCTAssertEqual(state.microphoneState, expectedMicrophoneState, "microphone should map \(status)")
            XCTAssertEqual(state.isSetupReady, expectedSetupReady, "setup readiness should map \(status)")
        }
    }

    func testLocalProviderApiReadinessDoesNotMaskMissingMicrophonePermission() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP

        state.refreshApiKeyState()
        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .denied)

        XCTAssertEqual(state.apiKeyState, .ready)
        XCTAssertEqual(state.accessibilityState, .ready)
        XCTAssertEqual(state.microphoneState, .needsAction("Allow microphone access"))
        XCTAssertFalse(state.isSetupReady)

        state.applySetupHealth(accessibilityTrusted: true, microphoneAuthorizationStatus: .authorized)

        XCTAssertTrue(state.isSetupReady)
    }

    func testUnknownSetupSessionPresentationDoesNotReportReady() {
        let state = AppState()

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Setup needed")
        XCTAssertEqual(presentation.detail, "Check Accessibility before recording")
        XCTAssertEqual(presentation.primaryAction, .openAccessibility)
        XCTAssertEqual(presentation.tone, .warning)
        XCTAssertEqual(state.statusText, "Setup needed")
        XCTAssertEqual(state.menuBarIcon, "exclamationmark.triangle.fill")
    }

    func testRefreshApiKeyStateReflectsSavedKey() throws {
        let state = AppState()

        state.refreshApiKeyState()
        XCTAssertEqual(state.apiKeyState, .needsAction("Add Groq API key"))

        try KeychainHelper.save(apiKey: "test-key")
        state.refreshApiKeyState()

        XCTAssertEqual(state.apiKeyState, .ready)
    }

    func testRefreshApiKeyStateAllowsCustomProviderWithoutKey() {
        let state = AppState()
        state.selectedTranscriptionProviderID = .openAICompatible

        state.refreshApiKeyState()

        XCTAssertEqual(state.apiKeyState, .ready)
    }

    func testLocalWhisperDoesNotReadSharedOpenAICompatibleApiKey() throws {
        try KeychainHelper.save(apiKey: "custom-compatible-key", for: .openAICompatible)
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP

        XCTAssertFalse(state.selectedProviderUsesSharedApiKey)
        XCTAssertNil(state.selectedProviderApiKey)
        XCTAssertFalse(state.hasApiKey)

        state.refreshApiKeyState()

        XCTAssertEqual(state.apiKeyState, .ready)
        XCTAssertEqual(KeychainHelper.readApiKey(for: .openAICompatible), "custom-compatible-key")
    }

    func testLocalWhisperSetupPresentationUsesServerLanguageWhenApiStateIsUnknown() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.updateAccessibilityState(isTrusted: true)
        state.updateMicrophoneState(isReady: true)
        state.apiKeyState = .unknown

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.detail, "Check Local whisper.cpp server before recording")
        XCTAssertEqual(presentation.primaryAction, .retry)
        XCTAssertFalse(presentation.detail.localizedCaseInsensitiveContains("api key"))
    }

    func testCustomOpenAICompatibleStillReadsSharedOptionalApiKey() throws {
        try KeychainHelper.save(apiKey: "custom-compatible-key", for: .openAICompatible)
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .customOpenAICompatible

        XCTAssertTrue(state.selectedProviderUsesSharedApiKey)
        XCTAssertEqual(state.selectedProviderApiKey, "custom-compatible-key")
        XCTAssertTrue(state.hasApiKey)
    }

    func testSetupCheckStateTransitions() {
        let state = AppState()

        XCTAssertEqual(state.setupCheckState, .idle)
        XCTAssertFalse(state.isSetupCheckRunning)

        state.startSetupCheck()
        XCTAssertEqual(state.setupCheckState, .running)
        XCTAssertTrue(state.isSetupCheckRunning)

        state.failSetupCheck("Allow microphone access")
        XCTAssertEqual(state.setupCheckState, .failed("Allow microphone access"))
        XCTAssertFalse(state.isSetupCheckRunning)

        state.startSetupCheck()
        state.completeSetupCheck()
        if case .passed = state.setupCheckState {
            XCTAssertFalse(state.isSetupCheckRunning)
        } else {
            XCTFail("Expected setup check to pass")
        }
    }

    func testTranscribingStateCanCancelTranscriptionControl() {
        let state = AppState()

        XCTAssertFalse(state.canCancelTranscriptionControl)
        state.setStatus(.transcribing)

        XCTAssertTrue(state.canCancelTranscriptionControl)
        XCTAssertFalse(state.canCancelRecordingControl)
    }

    func testReadySessionPresentationUsesHotkeyAndPasteMode() {
        let state = AppState()
        state.updateAccessibilityState(isTrusted: true)
        state.updateMicrophoneState(isReady: true)
        state.apiKeyState = .ready

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Ready")
        XCTAssertEqual(presentation.detail, "Right Command · Paste target is the current app")
        XCTAssertEqual(presentation.systemImage, "waveform")
        XCTAssertEqual(presentation.tone, .neutral)
        XCTAssertNil(presentation.primaryAction)
    }

    func testSetupSessionPresentationRoutesToFirstMissingItem() {
        let state = AppState()
        state.updateAccessibilityState(isTrusted: false)
        state.updateMicrophoneState(isReady: false)
        state.apiKeyState = .needsAction("Add Groq API key")

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Setup needed")
        XCTAssertEqual(presentation.detail, "Enable Accessibility before recording")
        XCTAssertEqual(presentation.primaryAction, .openAccessibility)
        XCTAssertEqual(presentation.tone, .warning)
    }

    func testSetupSessionPresentationShowsInvalidApiKeyAfterPermissionsReady() {
        let state = AppState()
        state.updateAccessibilityState(isTrusted: true)
        state.updateMicrophoneState(isReady: true)
        state.apiKeyState = .needsAction("Invalid Groq API key")

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Setup needed")
        XCTAssertEqual(presentation.detail, "Invalid Groq API key")
        XCTAssertEqual(presentation.primaryAction, .addKey)
        XCTAssertFalse(state.isSetupReady)
    }

    func testRecordingSessionPresentationShowsTimerAndTarget() {
        let state = AppState()
        state.asyncPasteEnabled = true
        state.capturedTargetName = "Notes"
        state.recordingDuration = 7
        state.setStatus(.recording)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Recording")
        XCTAssertEqual(presentation.timerText, "0:07")
        XCTAssertEqual(presentation.detail, "Target: Notes · Raw transcript · Release Right Command to send")
        XCTAssertEqual(presentation.tone, .active)
    }

    func testTranscribingSessionPresentationShowsModel() {
        let state = AppState()
        state.selectedModel = "whisper-large-v3-turbo"
        state.transcriptionStage = .transcribingAudio
        state.setStatus(.transcribing)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Transcribing")
        XCTAssertEqual(presentation.detail, "Groq · whisper-large-v3-turbo · Target: current app")
        XCTAssertEqual(presentation.tone, .progress)
    }

    func testTranscribingSessionPresentationUsesSelectedProviderNameAndModel() {
        let state = AppState()
        state.selectedTranscriptionProviderID = .openAICompatible
        state.customTranscriptionBaseURL = "http://127.0.0.1:8080/v1"
        state.customTranscriptionModel = "whisper-1"
        state.transcriptionStage = .transcribingAudio
        state.setStatus(.transcribing)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.detail, "Custom OpenAI-compatible · whisper-1 · Target: current app")
    }

    func testCustomProviderCanUseIndependentCleanupProcessingForPresentation() {
        let state = AppState()
        state.selectedTranscriptionProviderID = .openAICompatible
        state.customTranscriptionBaseURL = "http://127.0.0.1:8080/v1"
        state.customTranscriptionModel = "whisper-1"
        state.transcriptProcessingMode = .cleanUp
        state.transcriptionStage = .transcribingAudio
        state.setStatus(.transcribing)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .cleanUp)
        XCTAssertEqual(presentation.detail, "Custom OpenAI-compatible · Cleanup profile next · Target: current app")
    }

    func testCleaningSessionPresentationShowsCleanupModel() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.transcriptCleanupModel = "llama-3.3-70b-versatile"
        state.transcriptionStage = .cleaningTranscript
        state.setStatus(.transcribing)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Cleaning up")
        XCTAssertEqual(presentation.detail, "llama-3.3-70b-versatile · Cleanup profile · Target: current app")
        XCTAssertEqual(presentation.systemImage, "sparkles")
        XCTAssertEqual(presentation.tone, .progress)
    }

    func testPastingSessionPresentationShowsTarget() {
        let state = AppState()
        state.capturedTargetName = "Notes"
        state.transcriptionStage = .pasting
        state.setStatus(.transcribing)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Pasting")
        XCTAssertEqual(presentation.detail, "Target: Notes")
        XCTAssertEqual(presentation.systemImage, "arrow.down.doc")
    }

    func testIdleClearsTranscriptionStage() {
        let state = AppState()
        state.setStatus(.transcribing)
        XCTAssertEqual(state.transcriptionStage, .transcribingAudio)

        state.setStatus(.idle)

        XCTAssertNil(state.transcriptionStage)
    }

    func testSuccessSessionPresentationOffersPasteAgain() {
        let state = AppState()
        markSetupReady(state)
        state.recordPaste(.currentApp)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: true
        )

        XCTAssertEqual(presentation.title, "Pasted into the current app")
        XCTAssertEqual(presentation.detail, "Delivered · Target: current app · Clipboard restored")
        XCTAssertEqual(presentation.primaryAction, .pasteAgain)
        XCTAssertEqual(presentation.tone, .success)
    }

    func testClipboardFallbackSessionPresentationUsesRecoveryCopy() {
        let state = AppState()
        markSetupReady(state)
        state.recordPaste(.clipboardFallback)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: true
        )

        XCTAssertEqual(presentation.title, "Fallback: copied to clipboard")
        XCTAssertEqual(presentation.detail, "Target unavailable; paste manually when ready")
        XCTAssertEqual(presentation.primaryAction, .copy)
        XCTAssertEqual(presentation.tone, .warning)
    }

    func testNoAudioSessionPresentationSurvivesIdleReset() {
        let state = AppState()
        markSetupReady(state)

        state.recordNoAudioCaptured()
        state.setStatus(.idle)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(state.status, .idle)
        XCTAssertEqual(presentation.title, "No audio captured")
        XCTAssertEqual(presentation.detail, "Try a longer recording or check your microphone input")
        XCTAssertEqual(presentation.systemImage, "waveform.slash")
        XCTAssertEqual(presentation.primaryAction, .openMicrophone)
        XCTAssertEqual(presentation.tone, .warning)
    }

    func testSetupFailureSessionPresentationOverridesReadyState() {
        let state = AppState()
        markSetupReady(state)

        state.failSetupCheck("Could not reach Local whisper.cpp. Start whisper-server on 127.0.0.1:8080 and try again.")

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Setup check failed")
        XCTAssertEqual(presentation.detail, "Start whisper-server on 127.0.0.1:8080, then run setup check again")
        XCTAssertNil(presentation.primaryAction)
        XCTAssertEqual(presentation.tone, .warning)
    }

    func testErrorSessionPresentationRoutesRetryableFailure() {
        let state = AppState()
        state.showError("Request timed out")

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: true,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Request timed out")
        XCTAssertEqual(presentation.detail, "Audio saved · Retry transcription")
        XCTAssertEqual(presentation.primaryAction, .retry)
        XCTAssertEqual(presentation.tone, .warning)
    }

    func testLocalServerErrorSessionPresentationUsesRecoveryCopy() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.showError("Cannot reach Local whisper.cpp")

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: true,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Cannot reach Local whisper.cpp")
        XCTAssertEqual(presentation.detail, "Start whisper-server on 127.0.0.1:8080, then try again")
        XCTAssertEqual(presentation.primaryAction, .retry)
        XCTAssertEqual(presentation.tone, .warning)
    }

    // MARK: - Audio format

    func testDefaultAudioFormat() {
        let state = AppState()
        XCTAssertEqual(state.selectedAudioFormat, .m4a)
    }

    func testSetAudioFormat() {
        let state = AppState()
        state.selectedAudioFormat = .wav
        XCTAssertEqual(state.selectedAudioFormat, .wav)
    }

    func testInvalidAudioFormatStringDefaultsToM4A() {
        UserDefaults.standard.set("ogg", forKey: "audioFormat")
        let state = AppState()
        XCTAssertEqual(state.selectedAudioFormat, .m4a)
    }

    // MARK: - Keep on clipboard

    func testDefaultKeepOnClipboard() {
        let state = AppState()
        XCTAssertFalse(state.keepOnClipboard)
    }

    func testSetKeepOnClipboard() {
        let state = AppState()
        state.keepOnClipboard = true
        XCTAssertTrue(state.keepOnClipboard)
    }

    // MARK: - Floating status

    func testDefaultFloatingStatusDisabled() {
        let state = AppState()
        XCTAssertFalse(state.showFloatingStatus)
    }

    func testSetFloatingStatus() {
        let state = AppState()
        state.showFloatingStatus = true
        XCTAssertTrue(state.showFloatingStatus)
    }

    func testFloatingStatusHiddenWhenIdleWithoutTransientFeedback() {
        let state = AppState()
        state.showFloatingStatus = true
        XCTAssertFalse(state.shouldShowFloatingStatus)
    }

    func testFloatingStatusVisibleWhileRecordingWhenEnabled() {
        let state = AppState()
        state.showFloatingStatus = true
        state.setStatus(.recording)
        XCTAssertTrue(state.shouldShowFloatingStatus)
    }

    func testCompactIndicatorVisibleWhileRecordingByDefault() {
        let state = AppState()
        state.setStatus(.recording)
        XCTAssertFalse(state.shouldShowFloatingStatus)
        XCTAssertTrue(state.shouldShowLiveAudioSignifier)
    }

    func testRecordingSessionPresentationIncludesActiveCleanupMode() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.setStatus(.recording)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Recording")
        XCTAssertTrue(presentation.detail.contains("Cleanup profile"))
        XCTAssertTrue(presentation.detail.contains("Release Right Command to send"))
    }

    func testRecordingSessionPresentationUsesEffectiveCleanupModeWhenCleanupUnavailable() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.transcriptCleanupProviderID = .none
        state.setStatus(.recording)

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: false,
            hasLastSuccess: false
        )

        XCTAssertEqual(presentation.title, "Recording")
        XCTAssertTrue(presentation.detail.contains("Raw transcript"))
        XCTAssertFalse(presentation.detail.contains("Cleanup profile"))
    }

    func testFloatingStatusVisibleWhileTranscribingWhenEnabled() {
        let state = AppState()
        state.showFloatingStatus = true
        state.setStatus(.transcribing)
        XCTAssertTrue(state.shouldShowFloatingStatus)
    }

    func testFloatingStatusVisibleForErrorWhenEnabled() {
        let state = AppState()
        state.showFloatingStatus = true
        state.showError("fail")
        XCTAssertTrue(state.shouldShowFloatingStatus)
    }

    func testFloatingStatusVisibleAfterPasteSuccessUntilExpired() {
        let state = AppState()
        state.showFloatingStatus = true
        state.recordPaste(.currentApp)

        XCTAssertEqual(state.transientResult, .pasted(.currentApp))
        XCTAssertTrue(state.shouldShowFloatingStatus)

        state.expireTransientSuccess()
        XCTAssertNil(state.transientResult)
        XCTAssertFalse(state.shouldShowFloatingStatus)
    }

    func testClipboardFallbackTransientPersistsAfterSuccessExpiry() {
        let state = AppState()
        state.showFloatingStatus = true
        state.recordPaste(.clipboardFallback)

        XCTAssertEqual(state.transientResult, .clipboardFallback)
        XCTAssertTrue(state.shouldShowFloatingStatus)

        state.expireTransientSuccess()
        XCTAssertEqual(state.transientResult, .clipboardFallback)
        XCTAssertTrue(state.shouldShowFloatingStatus)
    }

    func testDetailedStatusPreferenceDoesNotHideCompactRecordingIndicator() {
        let state = AppState()
        state.showFloatingStatus = false
        state.setStatus(.recording)

        XCTAssertFalse(state.shouldShowFloatingStatus)
        XCTAssertTrue(state.shouldShowLiveAudioSignifier)
    }

    func testFloatingStatusDisabledByPreferenceForIdleTransientFeedback() {
        let state = AppState()
        state.showFloatingStatus = false
        state.recordPaste(.currentApp)

        XCTAssertFalse(state.shouldShowFloatingStatus)
    }

    func testLiveAudioSignifierHiddenForIdleWhenFloatingStatusDisabled() {
        let state = AppState()
        state.showFloatingStatus = false

        XCTAssertFalse(state.shouldShowLiveAudioSignifier)
    }

    func testLiveAudioSignifierVisibleForIdleWhenIdleIndicatorEnabled() {
        let state = AppState()
        state.showIdleIndicator = true

        XCTAssertTrue(state.shouldShowLiveAudioSignifier)
    }

    func testLiveAudioSignifierVisibleForRecordingAndTranscribingWhenDetailedStatusDisabled() {
        let state = AppState()
        state.showFloatingStatus = false

        state.setStatus(.recording)
        XCTAssertTrue(state.shouldShowLiveAudioSignifier)

        state.setStatus(.transcribing)
        XCTAssertTrue(state.shouldShowLiveAudioSignifier)
    }

    func testLiveAudioSignifierVisibleAfterPasteSuccessWhenFloatingStatusDisabled() {
        let state = AppState()
        state.showFloatingStatus = false

        state.recordPaste(.currentApp)
        XCTAssertTrue(state.shouldShowLiveAudioSignifier)

        state.expireTransientSuccess()
        XCTAssertFalse(state.shouldShowLiveAudioSignifier)
    }

    func testLiveAudioSignifierDismissalDoesNotHideActiveRecording() {
        let state = AppState()
        state.showFloatingStatus = false
        state.setStatus(.recording)

        state.hideFloatingStatus()

        XCTAssertTrue(state.shouldShowLiveAudioSignifier)
    }

    func testFloatingStatusDismissHidesError() {
        let state = AppState()
        state.showFloatingStatus = true
        state.showError("fail")

        state.hideFloatingStatus()

        XCTAssertFalse(state.shouldShowFloatingStatus)
    }

    func testFloatingStatusDismissDoesNotDisablePreference() {
        let state = AppState()
        state.showFloatingStatus = true
        state.showError("fail")

        state.hideFloatingStatus()

        XCTAssertTrue(state.showFloatingStatus)
        XCTAssertTrue(state.floatingStatusDismissed)
        XCTAssertFalse(state.shouldShowFloatingStatus)
    }

    func testFloatingStatusDismissalClearsForNewRecordingSession() {
        let state = AppState()
        state.showFloatingStatus = true
        state.showError("fail")
        state.hideFloatingStatus()

        state.setStatus(.recording)

        XCTAssertFalse(state.floatingStatusDismissed)
        XCTAssertTrue(state.shouldShowFloatingStatus)
    }

    func testEnablingFloatingStatusClearsDismissal() {
        let state = AppState()
        state.showFloatingStatus = true
        state.showError("fail")
        state.hideFloatingStatus()
        XCTAssertFalse(state.shouldShowFloatingStatus)

        state.showFloatingStatus = true
        XCTAssertTrue(state.shouldShowFloatingStatus)
    }

    // MARK: - Recording mode

    func testDefaultRecordingMode() {
        let state = AppState()
        XCTAssertEqual(state.recordingMode, .hold)
    }

    func testSetRecordingMode() {
        let state = AppState()
        state.recordingMode = .toggle
        XCTAssertEqual(state.recordingMode, .toggle)
    }

    func testInvalidRecordingModeStringDefaultsToHold() {
        UserDefaults.standard.set("invalid", forKey: "recordingMode")
        let state = AppState()
        XCTAssertEqual(state.recordingMode, .hold)
    }

    // MARK: - Hotkey choice

    func testDefaultHotkeyChoice() {
        let state = AppState()
        XCTAssertEqual(state.hotkeyChoice, .rightCommand)
    }

    func testSetHotkeyChoice() {
        let state = AppState()
        state.hotkeyChoice = .rightOption
        XCTAssertEqual(state.hotkeyChoice, .rightOption)
    }

    func testInvalidHotkeyChoiceStringDefaultsToRightCommand() {
        UserDefaults.standard.set("leftShift", forKey: "hotkeyChoice")
        let state = AppState()
        XCTAssertEqual(state.hotkeyChoice, .rightCommand)
    }

    // MARK: - Recording timer

    func testRecordingDurationStartsAtZero() {
        let state = AppState()
        XCTAssertEqual(state.recordingDuration, 0)
    }

    func testRecordingStartTimeNilWhenIdle() {
        let state = AppState()
        XCTAssertNil(state.recordingStartTime)
    }

    // MARK: - Formatted recording duration

    func testFormattedDurationZero() {
        let state = AppState()
        state.recordingDuration = 0
        XCTAssertEqual(state.formattedRecordingDuration, "0:00")
    }

    func testFormattedDurationSeconds() {
        let state = AppState()
        state.recordingDuration = 5
        XCTAssertEqual(state.formattedRecordingDuration, "0:05")
    }

    func testFormattedDurationMinutesAndSeconds() {
        let state = AppState()
        state.recordingDuration = 125
        XCTAssertEqual(state.formattedRecordingDuration, "2:05")
    }

    func testFormattedDurationFractionalTruncates() {
        let state = AppState()
        state.recordingDuration = 3.7
        XCTAssertEqual(state.formattedRecordingDuration, "0:03")
    }

    // MARK: - Status text

    func testStatusTextIdle() {
        let state = AppState()
        XCTAssertEqual(state.statusText, "Setup needed")
    }

    func testStatusTextReadyWhenSetupReady() {
        let state = AppState()
        markSetupReady(state)
        XCTAssertEqual(state.statusText, "Ready")
    }

    func testStatusTextRecording() {
        let state = AppState()
        state.setStatus(.recording)
        XCTAssertEqual(state.statusText, "Recording...")
    }

    func testStatusTextTranscribing() {
        let state = AppState()
        state.setStatus(.transcribing)
        XCTAssertEqual(state.statusText, "Transcribing...")
    }

    func testStatusTextError() {
        let state = AppState()
        state.showError("Network timeout")
        XCTAssertEqual(state.statusText, "Network timeout")
    }

    // MARK: - Menu bar icon

    func testMenuBarIconIdle() {
        let state = AppState()
        XCTAssertEqual(state.menuBarIcon, "exclamationmark.triangle.fill")
    }

    func testMenuBarIconReadyWhenSetupReady() {
        let state = AppState()
        markSetupReady(state)
        XCTAssertEqual(state.menuBarIcon, "waveform")
    }

    func testMenuBarIconPasteSuccess() {
        let state = AppState()
        markSetupReady(state)
        state.recordPaste(.currentApp)
        XCTAssertEqual(state.menuBarIcon, "checkmark.circle.fill")
    }

    func testMenuBarIconClipboardFallback() {
        let state = AppState()
        markSetupReady(state)
        state.recordPaste(.clipboardFallback)
        XCTAssertEqual(state.menuBarIcon, "clipboard")
    }

    func testMenuBarIconRecording() {
        let state = AppState()
        state.setStatus(.recording)
        XCTAssertEqual(state.menuBarIcon, "waveform.circle.fill")
    }

    func testMenuBarIconTranscribingCycles() {
        let state = AppState()
        state.setStatus(.transcribing)
        state.transcribingIconFrame = 0
        XCTAssertEqual(state.menuBarIcon, "ellipsis.circle")
        state.transcribingIconFrame = 1
        XCTAssertEqual(state.menuBarIcon, "ellipsis.circle.fill")
    }

    func testMenuBarIconError() {
        let state = AppState()
        state.showError("fail")
        XCTAssertEqual(state.menuBarIcon, "exclamationmark.triangle.fill")
    }

    // MARK: - Async paste

    func testDefaultAsyncPasteDisabled() {
        let state = AppState()
        XCTAssertFalse(state.asyncPasteEnabled)
    }

    func testSetAsyncPaste() {
        let state = AppState()
        state.asyncPasteEnabled = true
        XCTAssertTrue(state.asyncPasteEnabled)
    }

    func testQueuedPasteSettingsPersist() {
        let state = AppState()
        XCTAssertFalse(state.queuedPasteEnabled)
        XCTAssertEqual(state.queuedPasteMode, .stepThrough)

        state.queuedPasteEnabled = true
        state.queuedPasteMode = .drain

        let reloaded = AppState()
        XCTAssertTrue(reloaded.queuedPasteEnabled)
        XCTAssertEqual(reloaded.queuedPasteMode, .drain)
    }

    func testQueuedPasteDeliveryShortcutLabel() {
        let state = AppState()

        XCTAssertEqual(state.queuedPasteDeliveryShortcutLabel, "Control-Shift-V")
    }

    func testQueuedPasteDeliveryShortcutDoesNotConflictWithDefaultRecordingHotkey() {
        let state = AppState()
        state.hotkeyChoice = .rightCommand

        XCTAssertFalse(state.queuedPasteDeliveryShortcutConflictsWithRecordingHotkey)
    }

    func testQueuedPasteDeliveryShortcutConflictsWithMatchingCustomRecordingHotkey() {
        let state = AppState()
        state.hotkeyChoice = .custom
        state.customHotkeyKeyCode = QueuedPasteDeliveryShortcut.default.keyCode
        state.customHotkeyModifiers = QueuedPasteDeliveryShortcut.default.modifiers.rawValue

        XCTAssertTrue(state.queuedPasteDeliveryShortcutConflictsWithRecordingHotkey)
    }

    func testQueuedPasteDeliveryShortcutDoesNotConflictWithDifferentCustomRecordingHotkey() {
        let state = AppState()
        state.hotkeyChoice = .custom
        state.customHotkeyKeyCode = QueuedPasteDeliveryShortcut.default.keyCode
        state.customHotkeyModifiers = CGEventFlags.maskControl.rawValue

        XCTAssertFalse(state.queuedPasteDeliveryShortcutConflictsWithRecordingHotkey)
    }

    func testExperimentalSkyLightPasteDefaultsOff() {
        let state = AppState()
        XCTAssertFalse(state.experimentalSkyLightPasteEnabled)
    }

    func testSetExperimentalSkyLightPaste() {
        let state = AppState()
        state.experimentalSkyLightPasteEnabled = true
        XCTAssertTrue(state.experimentalSkyLightPasteEnabled)
    }

    func testLocalBridgeDefaultsOffAndOnlyAdvertisesWhenEnabled() {
        let transport = SpyBridgeTransport()
        let state = AppState(localPairingBridgeService: LocalPairingBridgeService(transport: transport))

        XCTAssertFalse(state.localBridgeEnabled)
        XCTAssertFalse(state.localPairingBridgeService.isEnabled)
        XCTAssertFalse(state.localPairingBridgeService.isAdvertising)
        XCTAssertFalse(state.localPairingBridgeService.isListening)
        XCTAssertEqual(transport.startCalls, 0)

        state.localBridgeEnabled = true

        XCTAssertTrue(state.localBridgeEnabled)
        XCTAssertTrue(state.localPairingBridgeService.isEnabled)
        XCTAssertTrue(state.localPairingBridgeService.isAdvertising)
        XCTAssertTrue(state.localPairingBridgeService.isListening)
        XCTAssertEqual(transport.startCalls, 1)
        XCTAssertEqual(transport.lastAdvertisement?.bonjourType, "_foil-bridge._tcp.local")
    }

    func testRecordPasteUpdatesUserFeedback() {
        let state = AppState()

        state.recordPaste(.asyncBackground)

        XCTAssertEqual(state.lastPasteSummary, "Pasted into the original app")
        XCTAssertEqual(state.feedbackMessage, "Pasted into the original app")
        XCTAssertEqual(state.clipboardFeedback, "Clipboard restored")
        XCTAssertEqual(state.transientResult, .pasted(.asyncBackground))
    }

    func testRecordPasteClipboardFallbackFeedback() {
        let state = AppState()

        state.recordPaste(.clipboardFallback)

        XCTAssertEqual(state.lastPasteSummary, "Target unavailable; text copied to clipboard")
        XCTAssertEqual(state.clipboardFeedback, "Text is on the clipboard")
        XCTAssertEqual(state.transientResult, .clipboardFallback)
    }

    func testRecordTargetCaptureUpdatesFeedback() {
        let state = AppState()
        let target = PasteTarget(windowElement: nil, windowID: nil, pid: 42, appName: "TextEdit")

        state.recordTargetCapture(target)

        XCTAssertEqual(state.capturedTargetName, "TextEdit")
        XCTAssertEqual(state.feedbackMessage, "Target: TextEdit")
    }

    func testRecordMissingTargetWhenAsyncEnabled() {
        let state = AppState()
        state.asyncPasteEnabled = true

        state.recordTargetCapture(nil)

        XCTAssertNil(state.capturedTargetName)
        XCTAssertEqual(state.feedbackMessage, "Target unavailable")
    }

    #if DEBUG
    // MARK: - Mock transcription

    func testDefaultMockTranscriptionDisabled() {
        let state = AppState()
        XCTAssertFalse(state.mockTranscriptionEnabled)
    }

    func testSetMockTranscription() {
        let state = AppState()
        state.mockTranscriptionEnabled = true
        XCTAssertTrue(state.mockTranscriptionEnabled)
    }
    #endif

    // MARK: - Recording time warning

    @MainActor
    func testIsApproachingTimeLimitFalseWhenNotRecording() {
        let state = AppState()
        state.recordingDuration = 550
        XCTAssertFalse(state.isApproachingTimeLimit)
    }

    @MainActor
    func testIsApproachingTimeLimitTrueWhenRecordingPastThreshold() {
        let state = AppState()
        state.setStatus(.recording)
        state.recordingDuration = 541
        XCTAssertTrue(state.isApproachingTimeLimit)
    }

    @MainActor
    func testRemainingRecordingTimeCalculation() {
        let state = AppState()
        state.recordingDuration = 500
        XCTAssertEqual(state.remainingRecordingTime, 100, accuracy: 0.01)
    }

    @MainActor
    func testRemainingTimeNeverNegative() {
        let state = AppState()
        state.recordingDuration = 700
        XCTAssertEqual(state.remainingRecordingTime, 0)
    }

    @MainActor
    func testFormattedRemainingTime() {
        let state = AppState()
        state.recordingDuration = 540
        XCTAssertEqual(state.formattedRemainingTime, "1:00")
    }

    @MainActor
    func testSelectedInputDeviceUIDPersists() {
        let state = AppState()
        state.selectedInputDeviceUID = "BuiltInMicrophoneDevice"
        XCTAssertEqual(state.selectedInputDeviceUID, "BuiltInMicrophoneDevice")
        state.selectedInputDeviceUID = nil
        XCTAssertNil(state.selectedInputDeviceUID)
    }

    // MARK: - Transcript processing

    func testDefaultTranscriptProcessingModeIsRaw() {
        let state = AppState()
        XCTAssertEqual(state.transcriptProcessingMode, .raw)
        XCTAssertEqual(state.transcriptCleanupModel, "llama-3.1-8b-instant")
    }

    func testActiveCleanupModeChoicesOnlyExposeRawAndCleanupProfile() {
        XCTAssertEqual(TranscriptProcessingMode.allCases, [.raw, .cleanUp])
    }

    func testCleanupPromptDefaultsAndReset() {
        let state = AppState()

        XCTAssertNil(state.customPrompt(for: .cleanUp))
        XCTAssertEqual(state.resolvedPrompt(for: .cleanUp), TranscriptProcessingMode.cleanUp.defaultPrompt)

        state.setCustomPrompt("Custom cleanup instructions", for: .cleanUp)
        XCTAssertEqual(state.customPrompt(for: .cleanUp), "Custom cleanup instructions")
        XCTAssertEqual(state.resolvedPrompt(for: .cleanUp), "Custom cleanup instructions")

        state.resetCustomPrompt(for: .cleanUp)
        XCTAssertNil(state.customPrompt(for: .cleanUp))
        XCTAssertEqual(state.resolvedPrompt(for: .cleanUp), TranscriptProcessingMode.cleanUp.defaultPrompt)
    }

    func testActiveCleanupProfilePersistsAndResolvesPrompt() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.setCustomPrompt("Correct rambling, preserve tasks, and format obvious lists.", for: .cleanUp)

        let reloaded = AppState()

        XCTAssertEqual(reloaded.transcriptProcessingMode, .cleanUp)
        XCTAssertEqual(reloaded.customPrompt(for: .cleanUp), "Correct rambling, preserve tasks, and format obvious lists.")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "transcriptProcessingMode"), "cleanUp")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "customCleanupPrompt.cleanUp"), "Correct rambling, preserve tasks, and format obvious lists.")
    }

    func testLegacyActiveCleanupModeMigratesToCleanupProfile() {
        UserDefaults.standard.set("numbered", forKey: "transcriptProcessingMode")

        let reloaded = AppState()

        XCTAssertEqual(reloaded.transcriptProcessingMode, .cleanUp)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "transcriptProcessingMode"), "cleanUp")
    }

    func testLegacyRawSettingsMigrateToRawDefaultCleanupGroup() {
        UserDefaults.standard.set("raw", forKey: "transcriptProcessingMode")
        UserDefaults.standard.set("groq", forKey: "transcriptCleanupProvider")
        UserDefaults.standard.set("legacy-groq-model", forKey: "transcriptCleanupModel")

        let state = AppState()
        let defaultGroup = state.defaultCleanupGroup

        XCTAssertEqual(state.cleanupGroups.count, 1)
        XCTAssertEqual(defaultGroup.id, CleanupGroup.defaultGroupID)
        XCTAssertTrue(defaultGroup.isDefault)
        XCTAssertTrue(defaultGroup.isEnabled)
        XCTAssertEqual(defaultGroup.processingMode, .raw)
        XCTAssertEqual(defaultGroup.cleanupProviderID, .groq)
        XCTAssertEqual(defaultGroup.cleanupModel, "legacy-groq-model")
        XCTAssertEqual(state.resolveCleanupGroup(for: nil).group.id, CleanupGroup.defaultGroupID)
        XCTAssertEqual(state.resolveCleanupGroup(for: nil).provider.id, .none)
        XCTAssertNotNil(UserDefaults.standard.data(forKey: "cleanupGroups"))
    }

    func testLegacyCleanupSettingsMigrateToCleanupDefaultGroup() {
        UserDefaults.standard.set("cleanUp", forKey: "transcriptProcessingMode")
        UserDefaults.standard.set("custom-openai-compatible-chat", forKey: "transcriptCleanupProvider")
        UserDefaults.standard.set("http://localhost:11434/v1", forKey: "customTranscriptCleanupBaseURL")
        UserDefaults.standard.set("mistral-small", forKey: "customTranscriptCleanupModel")
        UserDefaults.standard.set("Keep legal citations exact.", forKey: "customCleanupPrompt.cleanUp")

        let state = AppState()
        let defaultGroup = state.defaultCleanupGroup
        let resolution = state.resolveCleanupGroup(for: nil)

        XCTAssertEqual(defaultGroup.id, CleanupGroup.defaultGroupID)
        XCTAssertTrue(defaultGroup.isDefault)
        XCTAssertTrue(defaultGroup.isEnabled)
        XCTAssertEqual(defaultGroup.processingMode, .cleanUp)
        XCTAssertEqual(defaultGroup.cleanupProviderID, .customOpenAICompatibleChat)
        XCTAssertEqual(defaultGroup.cleanupModel, "mistral-small")
        XCTAssertEqual(defaultGroup.customCleanupBaseURL, "http://localhost:11434/v1")
        XCTAssertEqual(defaultGroup.customPrompt, "Keep legal citations exact.")
        XCTAssertEqual(resolution.provider.id, .customOpenAICompatibleChat)
        XCTAssertEqual(resolution.provider.model, "mistral-small")
        XCTAssertEqual(resolution.provider.chatCompletionsEndpoint?.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertEqual(resolution.customPrompt, "Keep legal citations exact.")
    }

    func testAddAppMatcherMovesMatcherToTargetGroupIndependentOfGroupOrder() {
        let state = AppState()
        let terminalMatcher = CleanupAppMatcher(
            displayName: "Terminal",
            bundleIdentifier: "com.apple.Terminal"
        )
        let targetGroup = CleanupGroup(
            id: "agentic-ides",
            name: "Agentic IDEs",
            sortOrder: 1,
            processingMode: .raw
        )
        let previousGroup = CleanupGroup(
            id: "messaging",
            name: "Messaging",
            sortOrder: 2,
            appMatchers: [terminalMatcher],
            processingMode: .cleanUp
        )
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            targetGroup,
            previousGroup
        ])

        state.addAppMatcher(terminalMatcher, toCleanupGroupID: targetGroup.id)

        let updatedTargetGroup = state.cleanupGroups.first { $0.id == targetGroup.id }
        let updatedPreviousGroup = state.cleanupGroups.first { $0.id == previousGroup.id }
        let resolution = state.resolveCleanupGroup(
            for: CleanupAppContext(displayName: "Terminal", bundleIdentifier: "com.apple.Terminal")
        )
        XCTAssertEqual(updatedTargetGroup?.appMatchers.map(\.membershipKey), [terminalMatcher.membershipKey])
        XCTAssertEqual(updatedPreviousGroup?.appMatchers, [])
        XCTAssertEqual(resolution.group.id, targetGroup.id)
    }

    func testCleanupGroupCRUDPreservesDefaultAndPersistsCanonicalGroups() {
        let state = AppState()

        let created = state.createCleanupGroup(named: "Agentic IDEs")
        state.updateCleanupGroup(id: created.id) { group in
            group.processingMode = .cleanUp
            group.cleanupProviderID = .customOpenAICompatibleChat
            group.cleanupModel = "qwen2.5-coder"
            group.customCleanupBaseURL = " http://127.0.0.1:11434/v1 "
            group.customPrompt = " Keep commands literal. "
        }

        let updated = state.cleanupGroups.first { $0.id == created.id }
        XCTAssertEqual(updated?.name, "Agentic IDEs")
        XCTAssertEqual(updated?.processingMode, .cleanUp)
        XCTAssertEqual(updated?.cleanupProviderID, .customOpenAICompatibleChat)
        XCTAssertEqual(updated?.cleanupModel, "qwen2.5-coder")
        XCTAssertEqual(updated?.customCleanupBaseURL, "http://127.0.0.1:11434/v1")
        XCTAssertEqual(updated?.customPrompt, "Keep commands literal.")

        let reloaded = AppState()
        XCTAssertNotNil(reloaded.cleanupGroups.first { $0.id == created.id })
        XCTAssertEqual(reloaded.cleanupGroups.first?.id, CleanupGroup.defaultGroupID)
        XCTAssertFalse(reloaded.deleteCleanupGroup(id: CleanupGroup.defaultGroupID))
        XCTAssertTrue(reloaded.deleteCleanupGroup(id: created.id))
        XCTAssertEqual(reloaded.cleanupGroups.map(\.id), [CleanupGroup.defaultGroupID])
    }

    func testDeletingCleanupGroupRemovesOwnedAppsAndFallsBackToDefault() {
        let state = AppState()
        let matcher = CleanupAppMatcher(displayName: "Terminal", bundleIdentifier: "com.apple.Terminal")
        let group = CleanupGroup(
            id: "terminal",
            name: "Terminal",
            sortOrder: 1,
            appMatchers: [matcher],
            processingMode: .cleanUp
        )
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(processingMode: .raw),
            group
        ])

        XCTAssertTrue(state.deleteCleanupGroup(id: group.id))

        XCTAssertNil(state.cleanupGroups.first { $0.id == group.id })
        let resolution = state.resolveCleanupGroup(
            for: CleanupAppContext(displayName: "Terminal", bundleIdentifier: "com.apple.Terminal")
        )
        XCTAssertEqual(resolution.group.id, CleanupGroup.defaultGroupID)
        XCTAssertEqual(resolution.processingMode, .raw)
    }

    func testDeletingCleanupGroupDisablesAndPersistsItsScopedRules() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-deleted-group.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let group = state.createCleanupGroup(named: "Agent editors")
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: group.id)
        _ = try state.setLocalCorrectionsEnabled(true)

        XCTAssertTrue(state.deleteCleanupGroup(id: group.id))

        let disabledRule = try XCTUnwrap(state.localCorrectionRule(forVocabularyCorrectionID: correction.id))
        XCTAssertFalse(disabledRule.enabled)
        XCTAssertEqual(disabledRule.group, group.id)
        XCTAssertEqual(state.previewLocalCorrections("cloud code", activeGroupID: group.id).text, "cloud code")
        let reloaded = AppState(localCorrectionStore: store)
        XCTAssertFalse(try XCTUnwrap(reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id)).enabled)
        XCTAssertNil(reloaded.cleanupGroups.first { $0.id == group.id })
    }

    func testDisablingCleanupGroupDisablesAndPersistsItsScopedRules() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-disabled-group.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let group = state.createCleanupGroup(named: "Agent editors")
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: group.id)
        _ = try state.setLocalCorrectionsEnabled(true)

        XCTAssertTrue(state.updateCleanupGroup(id: group.id) { $0.isEnabled = false })

        XCTAssertFalse(try XCTUnwrap(state.localCorrectionRule(forVocabularyCorrectionID: correction.id)).enabled)
        XCTAssertFalse(try XCTUnwrap(state.cleanupGroups.first { $0.id == group.id }).isEnabled)
        XCTAssertNil(try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: group.id))
        let reloaded = AppState(localCorrectionStore: store)
        XCTAssertFalse(try XCTUnwrap(reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id)).enabled)
        XCTAssertFalse(try XCTUnwrap(reloaded.cleanupGroups.first { $0.id == group.id }).isEnabled)
    }

    func testRemoveAppMatcherFromCleanupGroupLeavesOtherGroupsUntouched() {
        let state = AppState()
        let terminalMatcher = CleanupAppMatcher(displayName: "Terminal", bundleIdentifier: "com.apple.Terminal")
        let messagesMatcher = CleanupAppMatcher(displayName: "Messages", bundleIdentifier: "com.apple.MobileSMS")
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            CleanupGroup(
                id: "agentic-ides",
                name: "Agentic IDEs",
                sortOrder: 1,
                appMatchers: [terminalMatcher],
                processingMode: .raw
            ),
            CleanupGroup(
                id: "messaging",
                name: "Messaging",
                sortOrder: 2,
                appMatchers: [messagesMatcher],
                processingMode: .cleanUp
            )
        ])

        state.removeAppMatcher(membershipKey: terminalMatcher.membershipKey!, fromCleanupGroupID: "agentic-ides")

        XCTAssertEqual(state.cleanupGroups.first { $0.id == "agentic-ides" }?.appMatchers, [])
        XCTAssertEqual(
            state.cleanupGroups.first { $0.id == "messaging" }?.appMatchers.map(\.membershipKey),
            [messagesMatcher.membershipKey]
        )
    }

    func testPreferredTermsNormalizePersistAndReload() {
        let state = AppState()
        state.preferredTermsText = " Supabase \n\nVercel\nSupabase "

        XCTAssertEqual(state.preferredTerms, ["Supabase", "Vercel"])
        XCTAssertEqual(state.vocabularyTerms.map(\.term), ["Supabase", "Vercel"])

        let reloaded = AppState()
        XCTAssertEqual(reloaded.preferredTerms, ["Supabase", "Vercel"])
        XCTAssertEqual(reloaded.preferredTermsText, "Supabase\nVercel")
        XCTAssertEqual(reloaded.vocabularyTerms.map(\.term), ["Supabase", "Vercel"])
    }

    func testVocabularyTermsNormalizeDedupePersistAndReload() {
        let state = AppState()
        let term = state.addVocabularyTerm(" Supabase ", note: " product name ")

        XCTAssertEqual(term?.term, "Supabase")
        XCTAssertEqual(term?.note, "product name")
        XCTAssertEqual(state.preferredTermsText, "Supabase")
        XCTAssertEqual(state.preferredTerms, ["Supabase"])

        let duplicate = state.addVocabularyTerm("supabase", note: "duplicate")
        XCTAssertEqual(duplicate?.id, term?.id)
        XCTAssertEqual(state.vocabularyTerms.count, 1)

        let rejected = state.addVocabularyTerm("   ")
        XCTAssertNil(rejected)

        let reloaded = AppState()
        XCTAssertEqual(reloaded.preferredTermsText, "Supabase")
        XCTAssertEqual(reloaded.preferredTerms, ["Supabase"])
        XCTAssertEqual(reloaded.vocabularyTerms.first?.note, "product name")
    }

    func testLegacyPreferredTermsMigrateIntoVocabularyTermsOnReload() {
        UserDefaults.standard.set(" Supabase \n\nVercel\nSupabase ", forKey: "transcriptCleanupPreferredTerms")

        let reloaded = AppState()

        XCTAssertEqual(reloaded.preferredTermsText, "Supabase\nVercel")
        XCTAssertEqual(reloaded.preferredTerms, ["Supabase", "Vercel"])
        XCTAssertEqual(reloaded.vocabularyTerms.map(\.term), ["Supabase", "Vercel"])
    }

    func testVocabularyCorrectionsNormalizeDedupePersistAndReload() {
        let state = AppState()
        let correction = state.addVocabularyCorrection(
            writtenAs: " super base ",
            correctVersion: " Supabase ",
            note: " product name ",
            sourceAppName: " Messages "
        )

        XCTAssertEqual(correction?.writtenAs, "super base")
        XCTAssertEqual(correction?.correctVersion, "Supabase")
        XCTAssertEqual(correction?.note, "product name")
        XCTAssertEqual(correction?.sourceAppName, "Messages")
        XCTAssertEqual(state.vocabularyCorrections.count, 1)

        let duplicate = state.addVocabularyCorrection(writtenAs: "SUPER BASE", correctVersion: "supabase")
        XCTAssertEqual(duplicate?.id, correction?.id)
        XCTAssertEqual(state.vocabularyCorrections.count, 1)

        let rejected = state.addVocabularyCorrection(writtenAs: "Same", correctVersion: "Same")
        XCTAssertNil(rejected)

        let reloaded = AppState()
        XCTAssertEqual(reloaded.vocabularyCorrections.count, 1)
        XCTAssertEqual(reloaded.vocabularyCorrections.first?.writtenAs, "super base")
        XCTAssertEqual(reloaded.vocabularyCorrections.first?.correctVersion, "Supabase")
        XCTAssertEqual(reloaded.vocabularyCorrections.first?.note, "product name")
    }

    func testVocabularyLocalCorrectionScopePersistsUpdatesAndDeletesAtomically() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        state.transcriptProcessingMode = .raw
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            CleanupGroup(id: "agents", name: "Agents", sortOrder: 1)
        ])
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "super base", correctVersion: "Supabase")
        )

        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: "agents")
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: "agents")
        _ = try state.setLocalCorrectionsEnabled(true)
        XCTAssertEqual(state.localCorrectionSnapshot.rules.count, 1)

        let reloaded = AppState(localCorrectionStore: store)
        XCTAssertEqual(reloaded.transcriptProcessingMode, .raw)
        XCTAssertTrue(reloaded.localCorrectionSnapshot.isEnabled)
        XCTAssertEqual(reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.group, "agents")
        XCTAssertEqual(
            reloaded.previewLocalCorrections("use super base", activeGroupID: "agents").text,
            "use Supabase"
        )
        XCTAssertEqual(
            reloaded.previewLocalCorrections("use super base", activeGroupID: "human").text,
            "use super base"
        )

        XCTAssertNotNil(
            reloaded.updateVocabularyCorrection(
                id: correction.id,
                writtenAs: "cloud code",
                correctVersion: "Claude Code"
            )
        )
        XCTAssertEqual(
            reloaded.previewLocalCorrections("cloud code", activeGroupID: "agents").text,
            "Claude Code"
        )
        XCTAssertTrue(reloaded.deleteVocabularyCorrection(id: correction.id))
        XCTAssertTrue(reloaded.vocabularyCorrections.isEmpty)
        XCTAssertTrue(reloaded.localCorrectionSnapshot.rules.isEmpty)
        XCTAssertTrue(try store.load().rules.isEmpty)

        let deletedReload = AppState(localCorrectionStore: store)
        XCTAssertTrue(deletedReload.canUndoVocabularyCorrectionDeletion)
        XCTAssertTrue(deletedReload.vocabularyCorrections.isEmpty)
        XCTAssertTrue(deletedReload.localCorrectionSnapshot.rules.isEmpty)
        XCTAssertTrue(deletedReload.undoVocabularyCorrectionDeletion())
        XCTAssertEqual(deletedReload.vocabularyCorrections.count, 1)
        XCTAssertEqual(deletedReload.vocabularyCorrections.first?.id, correction.id)
        XCTAssertEqual(deletedReload.vocabularyCorrections.first?.writtenAs, "cloud code")
        XCTAssertEqual(deletedReload.vocabularyCorrections.first?.correctVersion, "Claude Code")
        XCTAssertEqual(
            deletedReload.previewLocalCorrections("use cloud code", activeGroupID: "agents").text,
            "use Claude Code"
        )

        let restoredReload = AppState(localCorrectionStore: store)
        XCTAssertFalse(restoredReload.canUndoVocabularyCorrectionDeletion)
        XCTAssertEqual(restoredReload.vocabularyCorrections.first?.id, correction.id)
        XCTAssertEqual(restoredReload.vocabularyCorrections.first?.writtenAs, "cloud code")
        XCTAssertEqual(restoredReload.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.group, "agents")
    }

    func testGlobalCorrectionCanBeSuppressedForOneGroupAndPersists() throws {
        let store = LocalCorrectionStore(fileURL: testDirectory.appendingPathComponent("suppressed-corrections.json"))
        let state = AppState(localCorrectionStore: store)
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            CleanupGroup(id: "agents", name: "Agents", sortOrder: 1)
        ])
        let correction = try XCTUnwrap(state.addVocabularyCorrection(
            writtenAs: "super base", correctVersion: "Supabase"
        ))
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        _ = try state.setLocalCorrectionsEnabled(true)
        _ = try state.setVocabularyCorrectionSuppressed(id: correction.id, in: "agents", suppressed: true)
        _ = try state.setVocabularyLocalCorrectionMatchPunctuationVariants(
            id: correction.id, matchPunctuationVariants: true
        )

        XCTAssertTrue(state.isVocabularyCorrectionSuppressed(id: correction.id, in: "agents"))
        XCTAssertEqual(state.previewLocalCorrections("super base", activeGroupID: "agents").text, "super base")
        XCTAssertEqual(state.previewLocalCorrections("super base", activeGroupID: "other").text, "Supabase")
        XCTAssertEqual(state.previewLocalCorrections("super-base", activeGroupID: "agents").text, "super-base")
        XCTAssertEqual(state.previewLocalCorrections("super-base", activeGroupID: "other").text, "Supabase")

        let reloaded = AppState(localCorrectionStore: store)
        XCTAssertTrue(reloaded.isVocabularyCorrectionSuppressed(id: correction.id, in: "agents"))
        XCTAssertEqual(reloaded.previewLocalCorrections("super base", activeGroupID: "agents").text, "super base")
        XCTAssertTrue(reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.matchPunctuationVariants == true)
        XCTAssertEqual(reloaded.previewLocalCorrections("super-base", activeGroupID: "agents").text, "super-base")
        XCTAssertNotNil(reloaded.updateVocabularyCorrection(
            id: correction.id, writtenAs: "supa base", correctVersion: "Supabase"
        ))
        XCTAssertEqual(reloaded.previewLocalCorrections("supa base", activeGroupID: "agents").text, "supa base")
        XCTAssertEqual(reloaded.previewLocalCorrections("supa base", activeGroupID: "other").text, "Supabase")
        XCTAssertEqual(reloaded.previewLocalCorrections("supa-base", activeGroupID: "agents").text, "supa-base")
        XCTAssertEqual(reloaded.previewLocalCorrections("supa-base", activeGroupID: "other").text, "Supabase")
        XCTAssertTrue(reloaded.deleteVocabularyCorrection(id: correction.id))
        XCTAssertFalse(reloaded.localCorrectionSnapshot.rules.contains { $0.suppressesGlobal })
        XCTAssertTrue(reloaded.undoVocabularyCorrectionDeletion())
        XCTAssertTrue(reloaded.isVocabularyCorrectionSuppressed(id: correction.id, in: "agents"))
        XCTAssertEqual(reloaded.previewLocalCorrections("supa base", activeGroupID: "agents").text, "supa base")
    }

    func testEditingPunctuationVariantCorrectionToSingleWordClearsTheOption() throws {
        let store = LocalCorrectionStore(fileURL: testDirectory.appendingPathComponent("single-word-correction.json"))
        let state = AppState(localCorrectionStore: store)
        let correction = try XCTUnwrap(state.addVocabularyCorrection(
            writtenAs: "super base", correctVersion: "Supabase"
        ))
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        _ = try state.setVocabularyLocalCorrectionMatchPunctuationVariants(
            id: correction.id, matchPunctuationVariants: true
        )
        XCTAssertNotNil(state.updateVocabularyCorrection(
            id: correction.id, writtenAs: "superbase", correctVersion: "Supabase"
        ))
        XCTAssertFalse(state.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.matchPunctuationVariants ?? true)
    }

    func testTurningGlobalCorrectionOffRemovesItsGroupExceptions() throws {
        let store = LocalCorrectionStore(fileURL: testDirectory.appendingPathComponent("disabled-exception.json"))
        let state = AppState(localCorrectionStore: store)
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            CleanupGroup(id: "agents", name: "Agents", sortOrder: 1)
        ])
        let original = try XCTUnwrap(state.addVocabularyCorrection(
            writtenAs: "super base", correctVersion: "Supabase"
        ))
        _ = try state.setVocabularyCorrectionLocalScope(id: original.id, groupID: nil)
        _ = try state.setVocabularyCorrectionSuppressed(id: original.id, in: "agents", suppressed: true)
        _ = try state.disableVocabularyLocalCorrection(id: original.id)

        XCTAssertFalse(state.isVocabularyCorrectionSuppressed(id: original.id, in: "agents"))
        XCTAssertFalse(state.localCorrectionSnapshot.rules.contains(where: \.suppressesGlobal))

        let replacement = try XCTUnwrap(state.addVocabularyCorrection(
            writtenAs: "super base", correctVersion: "Superbase"
        ))
        _ = try XCTUnwrap(state.setVocabularyCorrectionLocalScope(id: replacement.id, groupID: "agents"))
        _ = try state.setLocalCorrectionsEnabled(true)
        XCTAssertEqual(state.previewLocalCorrections("super base", activeGroupID: "agents").text, "Superbase")
        XCTAssertEqual(state.previewLocalCorrections("super base", activeGroupID: "other").text, "super base")
    }

    func testDisablingGroupClearsExceptionsBeforeItCanBeReenabled() throws {
        let store = LocalCorrectionStore(fileURL: testDirectory.appendingPathComponent("disabled-group-exception.json"))
        let state = AppState(localCorrectionStore: store)
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            CleanupGroup(id: "agents", name: "Agents", sortOrder: 1)
        ])
        let original = try XCTUnwrap(state.addVocabularyCorrection(
            writtenAs: "super base", correctVersion: "Supabase"
        ))
        _ = try state.setVocabularyCorrectionLocalScope(id: original.id, groupID: nil)
        _ = try state.setVocabularyCorrectionSuppressed(id: original.id, in: "agents", suppressed: true)

        XCTAssertTrue(state.updateCleanupGroup(id: "agents") { $0.isEnabled = false })
        XCTAssertFalse(state.localCorrectionSnapshot.rules.contains(where: \.suppressesGlobal))
        XCTAssertTrue(state.updateCleanupGroup(id: "agents") { $0.isEnabled = true })

        let replacement = try XCTUnwrap(state.addVocabularyCorrection(
            writtenAs: "super base", correctVersion: "Superbase"
        ))
        _ = try XCTUnwrap(state.setVocabularyCorrectionLocalScope(id: replacement.id, groupID: "agents"))
        _ = try state.setLocalCorrectionsEnabled(true)
        XCTAssertEqual(state.previewLocalCorrections("super base", activeGroupID: "agents").text, "Superbase")
        XCTAssertEqual(state.previewLocalCorrections("super base", activeGroupID: "other").text, "Supabase")
    }

    func testReloadReconcilesVocabularyRulesChangedByPreviousVersion() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-downgrade-reconcile.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let edited = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        let deleted = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "super base", correctVersion: "Supabase")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: edited.id, groupID: nil)
        _ = try state.setVocabularyCorrectionLocalScope(id: deleted.id, groupID: nil)
        _ = try state.setLocalCorrectionsEnabled(true)
        let revisionBeforeDowngrade = state.localCorrectionSnapshot.revision

        var previousVersionCorrections = state.vocabularyCorrections.filter { $0.id == edited.id }
        previousVersionCorrections[0].writtenAs = "code ex"
        previousVersionCorrections[0].correctVersion = "Codex"
        let data = try JSONEncoder().encode(previousVersionCorrections)
        UserDefaults.standard.set(data, forKey: "transcriptCleanupVocabularyCorrections")

        let reloaded = AppState(localCorrectionStore: store)

        XCTAssertEqual(reloaded.localCorrectionSnapshot.revision, revisionBeforeDowngrade + 1)
        XCTAssertEqual(reloaded.localCorrectionSnapshot.rules.count, 1)
        XCTAssertEqual(reloaded.localCorrectionRule(forVocabularyCorrectionID: edited.id)?.source, "code ex")
        XCTAssertEqual(reloaded.localCorrectionRule(forVocabularyCorrectionID: edited.id)?.replacement, "Codex")
        XCTAssertNil(reloaded.localCorrectionRule(forVocabularyCorrectionID: deleted.id))
        XCTAssertEqual(reloaded.previewLocalCorrections("use code ex", activeGroupID: nil).text, "use Codex")
        XCTAssertEqual(reloaded.previewLocalCorrections("use cloud code", activeGroupID: nil).text, "use cloud code")
        XCTAssertEqual(reloaded.previewLocalCorrections("use super base", activeGroupID: nil).text, "use super base")
        XCTAssertEqual(try store.load(), reloaded.localCorrectionSnapshot)
    }

    func testReloadReconcilesUnicodeNormalizationByteChangesFromPreviousVersion() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-unicode-reconcile.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cafe", correctVersion: "Caf\u{00E9}")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        _ = try state.setLocalCorrectionsEnabled(true)
        let revisionBeforeDowngrade = state.localCorrectionSnapshot.revision
        var previousVersionCorrection = correction
        previousVersionCorrection.correctVersion = "Cafe\u{0301}"
        UserDefaults.standard.set(
            try JSONEncoder().encode([previousVersionCorrection]),
            forKey: "transcriptCleanupVocabularyCorrections"
        )

        let reloaded = AppState(localCorrectionStore: store)
        let reconciledRule = try XCTUnwrap(
            reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id)
        )
        let result = reloaded.previewLocalCorrections("say cafe", activeGroupID: nil)

        XCTAssertEqual(reloaded.localCorrectionSnapshot.revision, revisionBeforeDowngrade + 1)
        XCTAssertEqual(Array(reconciledRule.replacement.utf8), Array("Cafe\u{0301}".utf8))
        XCTAssertEqual(Array(result.text.utf8), Array("say Cafe\u{0301}".utf8))
        XCTAssertEqual(
            Array(try XCTUnwrap(try store.load().rules.first).replacement.utf8),
            Array("Cafe\u{0301}".utf8)
        )
    }

    func testReloadDeduplicatesPersistedVocabularyIDsBeforeRuleReconciliation() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-duplicate-vocabulary-id.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        _ = try state.setLocalCorrectionsEnabled(true)
        var duplicate = correction
        duplicate.writtenAs = "code ex"
        duplicate.correctVersion = "Codex"
        UserDefaults.standard.set(
            try JSONEncoder().encode([correction, duplicate]),
            forKey: "transcriptCleanupVocabularyCorrections"
        )

        let reloaded = AppState(localCorrectionStore: store)

        XCTAssertEqual(reloaded.vocabularyCorrections.map(\.id), [correction.id])
        XCTAssertEqual(reloaded.localCorrectionSnapshot.rules.count, 1)
        XCTAssertEqual(reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id)?.source, "cloud code")
        XCTAssertEqual(
            reloaded.previewLocalCorrections("use cloud code", activeGroupID: nil).text,
            "use Claude Code"
        )
    }

    func testMalformedVocabularyDataCannotDeletePersistedLocalCorrections() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-malformed-vocabulary.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        _ = try state.setLocalCorrectionsEnabled(true)
        let storedSnapshot = try store.load()
        UserDefaults.standard.set(Data("not-json".utf8), forKey: "transcriptCleanupVocabularyCorrections")

        let reloaded = AppState(localCorrectionStore: store)

        XCTAssertEqual(reloaded.localCorrectionSnapshot, storedSnapshot)
        XCTAssertEqual(try store.load(), storedSnapshot)
        XCTAssertEqual(
            reloaded.previewLocalCorrections("use cloud code", activeGroupID: nil).text,
            "use Claude Code"
        )
    }

    func testUndoRepairsInterruptedDeletionWithVocabularyStillPresent() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-interrupted-delete.json")
        let store = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: store)
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "code ex", correctVersion: "Codex")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        _ = try state.setLocalCorrectionsEnabled(true)
        XCTAssertTrue(state.deleteVocabularyCorrection(id: correction.id))

        let previousVersionData = try JSONEncoder().encode([correction])
        UserDefaults.standard.set(previousVersionData, forKey: "transcriptCleanupVocabularyCorrections")
        let interruptedReload = AppState(localCorrectionStore: store)

        XCTAssertTrue(interruptedReload.canUndoVocabularyCorrectionDeletion)
        XCTAssertNotNil(interruptedReload.vocabularyCorrections.first { $0.id == correction.id })
        XCTAssertNil(interruptedReload.localCorrectionRule(forVocabularyCorrectionID: correction.id))
        XCTAssertTrue(interruptedReload.undoVocabularyCorrectionDeletion())
        XCTAssertEqual(
            interruptedReload.previewLocalCorrections("use code ex", activeGroupID: nil).text,
            "use Codex"
        )
        XCTAssertFalse(interruptedReload.canUndoVocabularyCorrectionDeletion)
    }

    func testUndoRestoresRuleDisabledWhenItsCleanupGroupWasDisabledAfterDeletion() throws {
        let store = LocalCorrectionStore(
            fileURL: testDirectory.appendingPathComponent("local-corrections-undo-disabled-group.json")
        )
        let state = AppState(localCorrectionStore: store)
        state.setCleanupGroups([
            CleanupGroup.defaultGroup(),
            CleanupGroup(id: "agents", name: "Agents", sortOrder: 1)
        ])
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "code ex", correctVersion: "Codex")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: "agents")
        _ = try state.setLocalCorrectionsEnabled(true)
        XCTAssertTrue(state.deleteVocabularyCorrection(id: correction.id))
        XCTAssertTrue(state.updateCleanupGroup(id: "agents") { $0.isEnabled = false })

        XCTAssertTrue(state.undoVocabularyCorrectionDeletion())

        let restoredRule = try XCTUnwrap(
            state.localCorrectionRule(forVocabularyCorrectionID: correction.id)
        )
        XCTAssertEqual(restoredRule.group, "agents")
        XCTAssertFalse(restoredRule.enabled)
        XCTAssertEqual(
            state.previewLocalCorrections("use code ex", activeGroupID: "agents").text,
            "use code ex"
        )
        XCTAssertFalse(try XCTUnwrap(try store.load().rules.first).enabled)
        XCTAssertTrue(state.updateCleanupGroup(id: "agents") { $0.isEnabled = true })
        XCTAssertEqual(
            state.previewLocalCorrections("use code ex", activeGroupID: "agents").text,
            "use code ex"
        )
    }

    func testUndoConflictConsumesPersistedUndoState() throws {
        let store = LocalCorrectionStore(
            fileURL: testDirectory.appendingPathComponent("local-corrections-undo-conflict.json")
        )
        let state = AppState(localCorrectionStore: store)
        let deleted = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        XCTAssertTrue(state.deleteVocabularyCorrection(id: deleted.id))
        let replacement = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "cloud code", correctVersion: "Claude Code")
        )
        XCTAssertNotEqual(replacement.id, deleted.id)

        XCTAssertFalse(state.undoVocabularyCorrectionDeletion())
        XCTAssertFalse(state.canUndoVocabularyCorrectionDeletion)
        XCTAssertFalse(AppState(localCorrectionStore: store).canUndoVocabularyCorrectionDeletion)
    }

    func testVocabularyDeleteFailurePreservesCorrectionAndStoredRule() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-delete-failure.json")
        let writableStore = LocalCorrectionStore(fileURL: fileURL)
        let state = AppState(localCorrectionStore: writableStore)
        let correction = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "super base", correctVersion: "Supabase")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: correction.id, groupID: nil)
        let before = try Data(contentsOf: fileURL)
        let failingStore = LocalCorrectionStore(
            fileURL: fileURL,
            atomicWriter: { _, _ in throw AppStateSimulatedWriteFailure() }
        )
        let reloaded = AppState(localCorrectionStore: failingStore)

        XCTAssertFalse(reloaded.deleteVocabularyCorrection(id: correction.id))
        XCTAssertNotNil(reloaded.vocabularyCorrections.first { $0.id == correction.id })
        XCTAssertNotNil(reloaded.localCorrectionRule(forVocabularyCorrectionID: correction.id))
        XCTAssertNotNil(reloaded.localCorrectionPersistenceError)
        XCTAssertFalse(reloaded.canUndoVocabularyCorrectionDeletion)
        XCTAssertEqual(try Data(contentsOf: fileURL), before)
    }

    func testVocabularyLocalCorrectionValidationErrorIsVisibleAndLeavesPriorRulesActive() throws {
        let store = LocalCorrectionStore(
            fileURL: testDirectory.appendingPathComponent("local-corrections-validation.json")
        )
        let state = AppState(localCorrectionStore: store)
        let first = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "super base", correctVersion: "Supabase")
        )
        let second = try XCTUnwrap(
            state.addVocabularyCorrection(writtenAs: "SUPER BASE", correctVersion: "Different")
        )
        _ = try state.setVocabularyCorrectionLocalScope(id: first.id, groupID: nil)

        XCTAssertThrowsError(
            try state.setVocabularyCorrectionLocalScope(id: second.id, groupID: nil)
        )
        XCTAssertTrue(
            state.localCorrectionPersistenceError?.contains("Ambiguous local correction aliases") == true
        )
        XCTAssertEqual(state.localCorrectionSnapshot.rules.count, 1)
        XCTAssertEqual(try store.load().rules.count, 1)
    }

    func testCorruptLocalCorrectionFileLoadsDisabledWithoutOverwritingSource() throws {
        let fileURL = testDirectory.appendingPathComponent("local-corrections-corrupt.json")
        let corrupt = Data("not-json".utf8)
        try corrupt.write(to: fileURL)

        let state = AppState(localCorrectionStore: LocalCorrectionStore(fileURL: fileURL))

        XCTAssertFalse(state.localCorrectionSnapshot.isEnabled)
        XCTAssertTrue(state.localCorrectionSnapshot.rules.isEmpty)
        XCTAssertNotNil(state.localCorrectionPersistenceError)
        XCTAssertEqual(try Data(contentsOf: fileURL), corrupt)
    }

    func testCanRecleanHistoryTranscriptsRequiresCleanupModeAndProvider() {
        let state = AppState()

        XCTAssertFalse(state.canRecleanHistoryTranscripts)

        state.transcriptProcessingMode = .cleanUp
        XCTAssertTrue(state.canRecleanHistoryTranscripts)

        state.transcriptCleanupProviderID = .none
        XCTAssertFalse(state.canRecleanHistoryTranscripts)

        state.transcriptCleanupProviderID = .customOpenAICompatibleChat
        state.customTranscriptCleanupBaseURL = "not a url"
        XCTAssertFalse(state.canRecleanHistoryTranscripts)
    }

    func testDefaultTranscriptionProviderIsGroq() {
        let state = AppState()
        let provider = state.selectedTranscriptionProvider

        XCTAssertEqual(state.selectedTranscriptionProviderPresetID, .groq)
        XCTAssertEqual(state.selectedTranscriptionProviderID, .groq)
        XCTAssertEqual(provider.id, .groq)
        XCTAssertEqual(provider.displayName, "Groq")
        XCTAssertEqual(provider.transcriptionModel, "whisper-large-v3-turbo")
        XCTAssertEqual(provider.audioTranscriptionsEndpoint.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
        XCTAssertEqual(provider.chatCompletionsEndpoint.absoluteString, "https://api.groq.com/openai/v1/chat/completions")
        XCTAssertEqual(provider.modelsEndpoint.absoluteString, "https://api.groq.com/openai/v1/models")
    }

    func testCustomOpenAICompatibleProviderPersists() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .customOpenAICompatible
        state.customTranscriptionBaseURL = "http://127.0.0.1:8080/v1"
        state.customTranscriptionModel = "whisper-1"

        let reloaded = AppState()
        let provider = reloaded.selectedTranscriptionProvider

        XCTAssertEqual(reloaded.selectedTranscriptionProviderPresetID, .customOpenAICompatible)
        XCTAssertEqual(reloaded.selectedTranscriptionProviderID, .openAICompatible)
        XCTAssertEqual(provider.id, .openAICompatible)
        XCTAssertEqual(provider.displayName, "Custom OpenAI-compatible")
        XCTAssertEqual(provider.transcriptionModel, "whisper-1")
        XCTAssertEqual(provider.audioTranscriptionsEndpoint.absoluteString, "http://127.0.0.1:8080/v1/audio/transcriptions")
    }

    func testOpenAIWhisperPresetBuildsExpectedCloudProviderAndPersists() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .openAIWhisper

        let reloaded = AppState()
        let provider = reloaded.selectedTranscriptionProvider

        XCTAssertEqual(reloaded.selectedTranscriptionProviderPresetID, .openAIWhisper)
        XCTAssertEqual(reloaded.selectedTranscriptionProviderID, .openAI)
        XCTAssertEqual(provider.id, .openAI)
        XCTAssertEqual(provider.displayName, "OpenAI Whisper")
        XCTAssertEqual(provider.transcriptionModel, "whisper-1")
        XCTAssertEqual(provider.audioTranscriptionsEndpoint.absoluteString, "https://api.openai.com/v1/audio/transcriptions")
        XCTAssertTrue(provider.requiresAPIKey)
        XCTAssertFalse(provider.supportsTranscriptProcessing)
        XCTAssertEqual(reloaded.effectiveTranscriptProcessingMode, .raw)
    }

    func testLocalWhisperPresetBuildsExpectedProvider() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP

        let provider = state.selectedTranscriptionProvider

        XCTAssertEqual(state.selectedTranscriptionProviderID, .openAICompatible)
        XCTAssertEqual(provider.displayName, "Local whisper.cpp")
        XCTAssertEqual(provider.transcriptionModel, "whisper-1")
        XCTAssertEqual(provider.audioTranscriptionsEndpoint.absoluteString, "http://127.0.0.1:8080/v1/audio/transcriptions")
        XCTAssertFalse(provider.requiresAPIKey)
        XCTAssertFalse(provider.supportsTranscriptProcessing)
        XCTAssertEqual(provider.lineBreakPolicy, .joinWhisperSegments)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .raw)
    }

    func testLocalWhisperPresetPersists() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP

        let reloaded = AppState()

        XCTAssertEqual(reloaded.selectedTranscriptionProviderPresetID, .localWhisperCPP)
        XCTAssertEqual(reloaded.selectedTranscriptionProviderID, .openAICompatible)
        XCTAssertEqual(reloaded.selectedTranscriptionProvider.displayName, "Local whisper.cpp")
        XCTAssertEqual(reloaded.selectedTranscriptionProvider.transcriptionModel, "whisper-1")
        XCTAssertEqual(reloaded.selectedTranscriptionProvider.lineBreakPolicy, .joinWhisperSegments)
    }

    func testGroqPresetPersistsAfterSwitchingAwayFromLocalWhisper() {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.selectedTranscriptionProviderPresetID = .groq

        let reloaded = AppState()

        XCTAssertEqual(reloaded.selectedTranscriptionProviderPresetID, .groq)
        XCTAssertEqual(reloaded.selectedTranscriptionProviderID, .groq)
        XCTAssertEqual(reloaded.selectedTranscriptionProvider.displayName, "Groq")
        XCTAssertEqual(reloaded.selectedTranscriptionProvider.lineBreakPolicy, .preserve)
    }

    func testLegacyOpenAICompatibleProviderMigratesToCustomPreset() {
        UserDefaults.standard.set(TranscriptionProviderID.openAICompatible.rawValue, forKey: "transcriptionProvider")
        UserDefaults.standard.removeObject(forKey: "transcriptionProviderPreset")
        UserDefaults.standard.set("http://localhost:9000/v1", forKey: "customTranscriptionBaseURL")
        UserDefaults.standard.set("tiny", forKey: "customTranscriptionModel")

        let state = AppState()

        XCTAssertEqual(state.selectedTranscriptionProviderPresetID, .customOpenAICompatible)
        XCTAssertEqual(state.selectedTranscriptionProviderID, .openAICompatible)
        XCTAssertEqual(state.selectedTranscriptionProvider.audioTranscriptionsEndpoint.absoluteString, "http://localhost:9000/v1/audio/transcriptions")
        XCTAssertEqual(state.selectedTranscriptionProvider.transcriptionModel, "tiny")
    }

    func testPresetSwitchingUpdatesProviderNameModelAndCleanupAvailability() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp

        XCTAssertEqual(state.selectedTranscriptionProvider.displayName, "Groq")
        XCTAssertTrue(state.supportsSelectedTranscriptProcessing)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .cleanUp)

        state.selectedTranscriptionProviderPresetID = .localWhisperCPP

        XCTAssertEqual(state.selectedTranscriptionProvider.displayName, "Local whisper.cpp")
        XCTAssertEqual(state.selectedTranscriptionModel, "whisper-1")
        XCTAssertTrue(state.supportsSelectedTranscriptProcessing)
        XCTAssertEqual(state.selectedTranscriptCleanupProvider.id, .groq)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .cleanUp)
    }

    func testPresetSwitchingClearsStaleProviderFailurePresentation() throws {
        let state = AppState()
        markSetupReady(state)
        try KeychainHelper.save(apiKey: "groq-key")
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.showError("Cannot reach Local whisper.cpp")

        state.selectedTranscriptionProviderPresetID = .groq

        let presentation = state.sessionPresentation(
            hotkeyLabel: "Right Command",
            hasRetryableFailure: true,
            hasLastSuccess: false
        )
        XCTAssertEqual(state.status, .idle)
        XCTAssertNil(state.feedbackMessage)
        XCTAssertEqual(presentation.title, "Ready")
        XCTAssertEqual(presentation.detail, "Right Command · Paste target is the current app")
    }

    func testPresetSwitchingPreservesCleanupProviderWhenProcessingEnabled() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP

        XCTAssertEqual(state.transcriptCleanupProviderID, .groq)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .cleanUp)

        state.selectedTranscriptionProviderPresetID = .openAIWhisper

        XCTAssertEqual(state.transcriptCleanupProviderID, .groq)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .cleanUp)
    }

    func testPresetSwitchingPreservesCleanupOffWhenProcessingEnabled() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.transcriptCleanupProviderID = .none

        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.selectedTranscriptionProviderPresetID = .groq

        XCTAssertEqual(state.transcriptCleanupProviderID, .none)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .raw)
    }

    func testInvalidCustomCleanupBaseURLDisablesCleanupRouting() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.transcriptCleanupProviderID = .customOpenAICompatibleChat
        state.customTranscriptCleanupBaseURL = "not a url"

        XCTAssertEqual(state.selectedTranscriptCleanupProvider.id, .none)
        XCTAssertFalse(state.supportsSelectedTranscriptProcessing)
        XCTAssertEqual(state.effectiveTranscriptProcessingMode, .raw)
    }

    func testOpenAICleanupProviderUsesCloudEndpointAndDefaultMiniModel() {
        let state = AppState()
        state.transcriptCleanupProviderID = .openAI

        let provider = state.selectedTranscriptCleanupProvider

        XCTAssertEqual(provider.id, .openAI)
        XCTAssertEqual(provider.model, "gpt-5.4-mini")
        XCTAssertEqual(provider.responsesEndpoint?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertTrue(provider.requiresAPIKey)
    }

    func testOpenAICleanupConnectionUsesOpenAIKeychainAccount() async throws {
        let state = AppState()
        state.transcriptCleanupProviderID = .openAI
        state.openAITranscriptCleanupModel = "gpt-5.4-mini"
        try KeychainHelper.save(apiKey: "groq-key", for: .groq)
        try KeychainHelper.save(apiKey: "openai-key", for: .openAI)

        let service = TranscriptionService(transport: StubTransport { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer openai-key")
            if request.url?.path.hasSuffix("/models") == true {
                XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/models")
                return (
                    Data(#"{"data":[{"id":"gpt-5.4-mini"}]}"#.utf8),
                    Self.httpResponse(statusCode: 200, url: request.url!)
                )
            }

            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            XCTAssertTrue(body.contains(#""model":"gpt-5.4-mini""#), body)
            XCTAssertTrue(body.contains(#""input":"Connection test.""#), body)
            XCTAssertFalse(body.contains(#""messages""#), body)
            return (
                Data(#"{"output_text":"ok"}"#.utf8),
                Self.httpResponse(statusCode: 200, url: request.url!)
            )
        })

        await state.testSelectedCleanupProviderConnection(service: service)

        XCTAssertEqual(
            state.cleanupConnectionTestState,
            .succeeded("Cleanup server reachable. Model gpt-5.4-mini is available.")
        )
    }

    func testCleanupConnectionMissingRequiredAPIKeyFailsBeforeNetwork() async {
        let state = AppState()
        state.transcriptCleanupProviderID = .groq
        let service = TranscriptionService(transport: StubTransport { request in
            XCTFail("Missing cleanup API key should not make a request: \(String(describing: request.url))")
            return (Data(), Self.httpResponse(statusCode: 500))
        })

        await state.testSelectedCleanupProviderConnection(service: service)

        XCTAssertEqual(
            state.cleanupConnectionTestState,
            .failed("Add a Groq API key before testing cleanup.")
        )
    }

    func testGroqAndOpenAICompatibleAPIKeysAreIndependent() throws {
        try KeychainHelper.save(apiKey: "groq-key", for: .groq)
        try KeychainHelper.save(apiKey: "openai-key", for: .openAI)
        try KeychainHelper.save(apiKey: "local-key", for: .openAICompatible)

        XCTAssertEqual(KeychainHelper.readApiKey(for: .groq), "groq-key")
        XCTAssertEqual(KeychainHelper.readApiKey(for: .openAI), "openai-key")
        XCTAssertEqual(KeychainHelper.readApiKey(for: .openAICompatible), "local-key")
    }

    func testProviderConnectionInvalidBaseURLFailsBeforeNetwork() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .customOpenAICompatible
        state.customTranscriptionBaseURL = "file:///tmp/whisper"
        let service = TranscriptionService(transport: StubTransport { request in
            XCTFail("Invalid URL should not make a request: \(String(describing: request.url))")
            return (Data(), Self.httpResponse(statusCode: 500))
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .failed("Invalid base URL. Use an http:// or https:// URL.")
        )
    }

    func testProviderConnectionReportsReachableModelAvailable() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        let service = TranscriptionService(transport: StubTransport { request in
            (
                Data(#"{"data":[{"id":"whisper-1"}]}"#.utf8),
                Self.httpResponse(statusCode: 200, url: request.url!)
            )
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .succeeded("Server reachable. Model whisper-1 is available.")
        )
    }

    func testProviderConnectionForLocalWhisperOmitsSharedOpenAICompatibleApiKey() async throws {
        try KeychainHelper.save(apiKey: "custom-compatible-key", for: .openAICompatible)
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        let transport = StubTransport { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (
                Data(#"{"data":[{"id":"whisper-1"}]}"#.utf8),
                Self.httpResponse(statusCode: 200, url: request.url!)
            )
        }
        let service = TranscriptionService(transport: transport)

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(
            state.providerConnectionTestState,
            .succeeded("Server reachable. Model whisper-1 is available.")
        )
    }

    func testProviderConnectionForCustomOpenAICompatibleUsesSharedOptionalApiKey() async throws {
        try KeychainHelper.save(apiKey: "custom-compatible-key", for: .openAICompatible)
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .customOpenAICompatible
        state.customTranscriptionBaseURL = "http://127.0.0.1:9090/v1"
        let transport = StubTransport { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer custom-compatible-key")
            return (
                Data(#"{"data":[{"id":"whisper-1"}]}"#.utf8),
                Self.httpResponse(statusCode: 200, url: request.url!)
            )
        }
        let service = TranscriptionService(transport: transport)

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(
            state.providerConnectionTestState,
            .succeeded("Server reachable. Model whisper-1 is available.")
        )
    }

    func testProviderConnectionReportsReachableWithoutModelValidation() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.localWhisperSetupModelID = .baseEN
        let service = TranscriptionService(transport: StubTransport { request in
            (
                Data("not found".utf8),
                Self.httpResponse(statusCode: 404, url: request.url!)
            )
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .warning(
                "Server reachable. Selected: Base English. whisper.cpp does not report its loaded model, so Foil cannot verify an externally started server."
            )
        )
    }

    func testProviderConnectionReportsFoilOwnedLocalModelWhenServerCannotListModels() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        state.activeLocalWhisperModelID = .baseEN
        state.localWhisperSetupModelID = .smallEN
        let service = TranscriptionService(transport: StubTransport { request in
            (
                Data("not found".utf8),
                Self.httpResponse(statusCode: 404, url: request.url!)
            )
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .succeeded("Server reachable. Foil is using Base English (ggml-base.en.bin).")
        )
    }

    func testProviderConnectionReportsMissingModel() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        let service = TranscriptionService(transport: StubTransport { request in
            (
                Data(#"{"data":[{"id":"other-model"}]}"#.utf8),
                Self.httpResponse(statusCode: 200, url: request.url!)
            )
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .failed("Server reachable, but model whisper-1 was not listed.")
        )
    }

    func testProviderConnectionReportsUnreachableServer() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .localWhisperCPP
        let service = TranscriptionService(transport: StubTransport { _ in
            throw URLError(.cannotConnectToHost)
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .failed("Could not reach Local whisper.cpp. Start whisper-server on 127.0.0.1:8080 and try again.")
        )
    }

    func testProviderConnectionReportsCustomServerUnreachableWithRecovery() async {
        let state = AppState()
        state.selectedTranscriptionProviderPresetID = .customOpenAICompatible
        state.customTranscriptionBaseURL = "http://127.0.0.1:9090/v1"
        let service = TranscriptionService(transport: StubTransport { _ in
            throw URLError(.cannotConnectToHost)
        })

        await state.testSelectedProviderConnection(service: service)

        XCTAssertEqual(
            state.providerConnectionTestState,
            .failed("Could not reach Custom OpenAI-compatible. Check the base URL, server status, and network access.")
        )
    }

    func testSetTranscriptProcessingMode() {
        let state = AppState()
        state.transcriptProcessingMode = .cleanUp
        state.transcriptCleanupModel = "llama-3.1-8b-instant"

        XCTAssertEqual(state.transcriptProcessingMode, .cleanUp)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "transcriptProcessingMode"), "cleanUp")
        XCTAssertEqual(state.transcriptCleanupModel, "llama-3.1-8b-instant")
    }

    // MARK: - isError

    func testIsErrorFalseWhenIdle() {
        let state = AppState()
        XCTAssertFalse(state.isError)
    }

    func testIsErrorTrueWhenError() {
        let state = AppState()
        state.showError("fail")
        XCTAssertTrue(state.isError)
    }

    func testIsErrorFalseAfterClear() {
        let state = AppState()
        state.showError("fail")
        state.clearError()
        XCTAssertFalse(state.isError)
    }
}

private struct AppStateSimulatedWriteFailure: Error {}
