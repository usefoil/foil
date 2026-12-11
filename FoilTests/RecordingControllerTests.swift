import CoreAudio
import XCTest
@testable import Foil

// MARK: - Delegate spy

@MainActor
final class RecordingControllerDelegateSpy: RecordingControllerDelegate {
    private(set) var didStartCount = 0
    private(set) var didStopCalls: [(url: URL, format: AudioFormat)] = []
    private(set) var didStopWithNoAudioCount = 0
    private(set) var didCancelCount = 0
    private(set) var didFailErrors: [Error] = []

    func recordingControllerDidStart(_ controller: RecordingController) {
        didStartCount += 1
    }

    func recordingController(
        _ controller: RecordingController,
        didStopWithURL audioURL: URL,
        format: AudioFormat
    ) {
        didStopCalls.append((url: audioURL, format: format))
    }

    func recordingControllerDidStopWithNoAudio(_ controller: RecordingController) {
        didStopWithNoAudioCount += 1
    }

    func recordingControllerDidCancel(_ controller: RecordingController) {
        didCancelCount += 1
    }

    func recordingController(_ controller: RecordingController, didFailWithError error: Error) {
        didFailErrors.append(error)
    }
}

// MARK: - Tests

@MainActor
final class RecordingControllerTests: XCTestCase {
    private var appState: AppState!
    private var audioRecorder: MockAudioRecorder!
    private var controller: RecordingController!
    private var spy: RecordingControllerDelegateSpy!

    override func setUpWithError() throws {
        appState = AppState()
        audioRecorder = MockAudioRecorder()
        controller = RecordingController(
            audioRecorder: audioRecorder,
            appState: appState,
            prepareInputDeviceForRecording: { _ in nil }
        )
        spy = RecordingControllerDelegateSpy()
        controller.delegate = spy
    }

    override func tearDown() {
        controller.invalidateTimers()
        controller = nil
        audioRecorder = nil
        appState = nil
        spy = nil
    }

    // MARK: - testStartRecordingRequiresSetupReady

    /// Verify that a recorder start failure leaves controller state coherent.
    func testStartRecordingRequiresSetupReady() throws {
        audioRecorder.startRecordingShouldThrow = AudioRecorder.RecordingError.audioFormatUnavailable
        XCTAssertFalse(appState.isSetupReady)
        XCTAssertFalse(controller.isRecording)

        controller.startRecording()

        XCTAssertEqual(audioRecorder.startRecordingCallCount, 1)
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didStartCount, 0)
        XCTAssertEqual(spy.didFailErrors.count, 1)
        XCTAssertFalse(appState.status == .recording)
    }

    // MARK: - testCancelRecordingResetsToIdle

    /// Verify that cancelRecording returns to idle state and fires the delegate cancel callback.
    func testCancelRecordingResetsToIdle() {
        // Drive appState to recording manually so we can call cancelRecording
        appState.setStatus(.recording)

        controller.cancelRecording()

        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didCancelCount, 1, "delegate didCancel must be called once")
        // Status is not changed by the controller itself on cancel —
        // that's the AppDelegate's responsibility via the delegate callback.
        // But isRecording must be false.
    }

    // MARK: - testIsRecordingReflectsState

    /// Verify isRecording computed property tracks recording state correctly.
    func testIsRecordingReflectsState() {
        XCTAssertFalse(controller.isRecording, "starts false")

        // Simulate what happens when recording starts successfully
        // by calling cancelRecording (which also sets isRecording = false, confirming it was false)
        controller.cancelRecording()
        XCTAssertFalse(controller.isRecording, "still false after cancel with no active recording")

        // Ensure calling cancel again is idempotent
        controller.cancelRecording()
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didCancelCount, 2)
    }

    // MARK: - testInvalidateTimersCleansUp

    /// Verify that invalidateTimers does not crash and can be called multiple times safely.
    func testInvalidateTimersCleansUp() {
        // Should not crash even without any timers running
        XCTAssertNoThrow(controller.invalidateTimers())
        XCTAssertNoThrow(controller.invalidateTimers())
    }

    // MARK: - testStopRecordingSkipsWhenNotRecording

    /// Verify that stopRecording does nothing (no delegate callbacks) when not in recording state.
    func testStopRecordingSkipsWhenNotRecording() {
        XCTAssertEqual(appState.status, .idle)

        controller.stopRecording()

        XCTAssertEqual(spy.didStopCalls.count, 0)
        XCTAssertEqual(spy.didStopWithNoAudioCount, 0)
        XCTAssertEqual(spy.didFailErrors.count, 0)
    }

    // MARK: - testCancelFiresDelegateOnce

    /// Verify the delegate cancel callback fires exactly once per cancel call.
    func testCancelFiresDelegateOnce() {
        controller.cancelRecording()
        XCTAssertEqual(spy.didCancelCount, 1)

        controller.cancelRecording()
        XCTAssertEqual(spy.didCancelCount, 2)
    }
}

// MARK: - Tests (MockAudioRecorder — deterministic, no hardware required)

@MainActor
final class RecordingControllerMockTests: XCTestCase {
    private var appState: AppState!
    private var mock: MockAudioRecorder!
    private var controller: RecordingController!
    private var spy: RecordingControllerDelegateSpy!

    override func setUpWithError() throws {
        UserDefaults.standard.removeObject(forKey: "selectedInputDeviceUID")
        appState = AppState()
        mock = MockAudioRecorder()
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputDeviceForRecording: { _ in nil }
        )
        spy = RecordingControllerDelegateSpy()
        controller.delegate = spy
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "selectedInputDeviceUID")
        controller.invalidateTimers()
        controller = nil
        mock = nil
        appState = nil
        spy = nil
    }

    // MARK: - testStartRecordingCallsAudioRecorder

    /// Happy path: startRecording reaches the mock, sets isRecording, and fires didStart.
    func testStartRecordingCallsAudioRecorder() {
        controller.startRecording()

        XCTAssertEqual(mock.startRecordingCallCount, 1, "mock startRecording must be called once")
        XCTAssertTrue(controller.isRecording)
        XCTAssertEqual(appState.status, .recording)
        XCTAssertEqual(spy.didStartCount, 1)
        XCTAssertTrue(spy.didFailErrors.isEmpty)
    }

    func testRecorderLevelCallbackPropagatesToAppStateOnlyWhileRecording() async throws {
        mock.levelUpdateHandler?(0.7)
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(appState.audioLevelHistory.last, 0)

        controller.startRecording()
        mock.levelUpdateHandler?(0.7)
        try await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertGreaterThan(appState.audioLevelHistory.last ?? 0, 0.69)

        appState.setStatus(.idle)
        mock.levelUpdateHandler?(0.9)
        try await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(appState.audioLevelHistory.last, 0)
    }

    func testStartRecordingPreparesSelectedInputDevice() {
        let selectedUID = "selected-input-\(UUID().uuidString)"
        let preparedDeviceID: AudioDeviceID = 123
        var preparedUIDs: [String?] = []
        appState.selectedInputDeviceUID = selectedUID
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputDeviceForRecording: { uid in
                preparedUIDs.append(uid)
                return preparedDeviceID
            }
        )
        controller.delegate = spy

        controller.startRecording()

        XCTAssertEqual(preparedUIDs, [selectedUID])
        XCTAssertEqual(mock.startRecordingDeviceID, preparedDeviceID)
        XCTAssertEqual(mock.startRecordingCallCount, 1)
        XCTAssertTrue(controller.isRecording)
    }

    func testSetupCheckTestsTheSelectedInputAndReportsItsStartupFailure() async throws {
        let airPods = AudioRecorder.AudioDevice(
            id: 42, uid: "airpods", name: "AirPods", isInput: true, transport: .bluetooth
        )
        appState.selectedInputDeviceUID = airPods.uid
        mock.startRecordingShouldThrow = NSError(domain: "com.apple.coreaudio.avfaudio", code: -10868)
        var preparedUIDs: [String?] = []
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputRouteForRecording: { uid in
                preparedUIDs.append(uid)
                return AudioRecorder.InputPreparationResult(
                    deviceID: airPods.id, didChangeDefaultInput: false, effectiveDevice: airPods
                )
            }
        )
        controller.delegate = spy

        do {
            _ = try await controller.checkInput(captureDuration: .zero)
            XCTFail("The selected microphone failed to start")
        } catch let failure as RecordingController.InputFailure {
            XCTAssertEqual(failure.device, airPods)
            XCTAssertEqual((failure.underlyingError as NSError).code, -10868)
        }

        mock.startRecordingShouldThrow = nil
        let capturedAudio = try await controller.checkInput(captureDuration: .zero)
        XCTAssertFalse(capturedAudio, "A setup test with no audio must fail")
        XCTAssertEqual(preparedUIDs, [airPods.uid, airPods.uid])
        XCTAssertEqual(mock.startRecordingDeviceID, airPods.id)
        XCTAssertEqual(spy.didStartCount, 0, "Setup audio must stay out of dictation")
        XCTAssertTrue(controller.canCheckInput)
    }

    func testDefaultInputRouteChangeDelaysAudioRecorderStart() async throws {
        let preparedDeviceID: AudioDeviceID = 456
        var events: [String] = []
        mock.onStartRecording = {
            events.append("audioRecorderStart")
        }
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputRouteForRecording: { _ in
                events.append("prepareRoute")
                return AudioRecorder.InputPreparationResult(
                    deviceID: preparedDeviceID,
                    didChangeDefaultInput: true
                )
            },
            inputRouteSettleNanoseconds: 20_000_000
        )
        controller.delegate = spy

        controller.startRecording()

        XCTAssertEqual(events, ["prepareRoute"])
        XCTAssertEqual(mock.startRecordingCallCount, 0)
        XCTAssertFalse(controller.isRecording)

        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(events, ["prepareRoute", "audioRecorderStart"])
        XCTAssertEqual(mock.startRecordingDeviceID, preparedDeviceID)
        XCTAssertEqual(mock.startRecordingCallCount, 1)
        XCTAssertTrue(controller.isRecording)
        XCTAssertEqual(spy.didStartCount, 1)
    }

    func testStopDuringDefaultInputRouteSettleCancelsAudioRecorderStart() async throws {
        var events: [String] = []
        mock.onStartRecording = {
            events.append("audioRecorderStart")
        }
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputRouteForRecording: { _ in
                events.append("prepareRoute")
                return AudioRecorder.InputPreparationResult(
                    deviceID: 789,
                    didChangeDefaultInput: true
                )
            },
            inputRouteSettleNanoseconds: 50_000_000
        )
        controller.delegate = spy

        controller.startRecording()
        controller.stopRecording()
        try await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(events, ["prepareRoute"])
        XCTAssertEqual(mock.startRecordingCallCount, 0)
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didStartCount, 0)
        XCTAssertEqual(spy.didCancelCount, 1)
    }

    func testStopAfterDefaultInputRouteSettleStopsAudioRecorder() async throws {
        let expectedURL = URL(fileURLWithPath: "/tmp/route-settle-audio.wav")
        var events: [String] = []
        mock.stopRecordingResult = expectedURL
        mock.onStartRecording = {
            events.append("audioRecorderStart")
        }
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputRouteForRecording: { _ in
                events.append("prepareRoute")
                return AudioRecorder.InputPreparationResult(
                    deviceID: 246,
                    didChangeDefaultInput: true
                )
            },
            inputRouteSettleNanoseconds: 50_000_000
        )
        controller.delegate = spy

        controller.startRecording()
        try await Task.sleep(nanoseconds: 80_000_000)
        controller.stopRecording()
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(events, ["prepareRoute", "audioRecorderStart"])
        XCTAssertEqual(mock.startRecordingCallCount, 1)
        XCTAssertEqual(mock.stopRecordingCallCount, 1)
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didStartCount, 1)
        XCTAssertEqual(spy.didCancelCount, 0)
        XCTAssertEqual(spy.didStopCalls.first?.url, expectedURL)
    }

    func testStartCuePlaysBeforeAudioRecorderStarts() {
        var events: [String] = []
        mock.onStartRecording = {
            events.append("audioRecorderStart")
        }
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputDeviceForRecording: { _ in nil },
            playStartCueBeforeRecording: {
                events.append("startCue")
                return true
            },
            startCuePreRollNanoseconds: 0
        )
        controller.delegate = spy

        controller.startRecording()

        XCTAssertEqual(events, ["startCue", "audioRecorderStart"])
        XCTAssertEqual(mock.startRecordingCallCount, 1)
        XCTAssertTrue(controller.isRecording)
    }

    func testStartCuePreRollDelaysAudioRecorderStart() async throws {
        var events: [String] = []
        mock.onStartRecording = {
            events.append("audioRecorderStart")
        }
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputDeviceForRecording: { _ in nil },
            playStartCueBeforeRecording: {
                events.append("startCue")
                return true
            },
            startCuePreRollNanoseconds: 20_000_000
        )
        controller.delegate = spy

        controller.startRecording()

        XCTAssertEqual(events, ["startCue"])
        XCTAssertEqual(mock.startRecordingCallCount, 0)
        XCTAssertFalse(controller.isRecording)

        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(events, ["startCue", "audioRecorderStart"])
        XCTAssertEqual(mock.startRecordingCallCount, 1)
        XCTAssertTrue(controller.isRecording)
    }

    func testStopDuringStartCuePreRollCancelsAudioRecorderStart() async throws {
        var events: [String] = []
        mock.onStartRecording = {
            events.append("audioRecorderStart")
        }
        controller = RecordingController(
            audioRecorder: mock,
            appState: appState,
            prepareInputDeviceForRecording: { _ in nil },
            playStartCueBeforeRecording: {
                events.append("startCue")
                return true
            },
            startCuePreRollNanoseconds: 50_000_000
        )
        controller.delegate = spy

        controller.startRecording()
        controller.stopRecording()
        try await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(events, ["startCue"])
        XCTAssertEqual(mock.startRecordingCallCount, 0)
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didStartCount, 0)
        XCTAssertEqual(spy.didCancelCount, 1)
    }

    // MARK: - testStartRecordingFailureSetsError

    /// When the mock throws, the controller must catch it, leave isRecording false, and fire didFail.
    func testStartRecordingFailureSetsError() {
        mock.startRecordingShouldThrow = AudioRecorder.RecordingError.audioFormatUnavailable

        controller.startRecording()

        XCTAssertEqual(mock.startRecordingCallCount, 1)
        XCTAssertFalse(controller.isRecording)
        XCTAssertNotEqual(appState.status, .recording)
        XCTAssertEqual(spy.didStartCount, 0)
        XCTAssertEqual(spy.didFailErrors.count, 1)
    }

    // MARK: - testStopRecordingCallsDelegate

    /// Happy path: stopRecording with a URL from the mock fires didStopWithURL.
    func testStopRecordingCallsDelegate() async throws {
        let expectedURL = URL(fileURLWithPath: "/tmp/test-audio.wav")
        mock.stopRecordingResult = expectedURL

        // Put the controller into recording state first
        controller.startRecording()
        XCTAssertTrue(controller.isRecording)

        controller.stopRecording()

        // stopRecording is async internally; yield to the run loop so the Task completes
        try await Task.sleep(nanoseconds: 100_000_000) // 0.1 s

        XCTAssertEqual(mock.stopRecordingCallCount, 1)
        XCTAssertEqual(spy.didStopCalls.count, 1)
        XCTAssertEqual(spy.didStopCalls.first?.url, expectedURL)
        XCTAssertTrue(spy.didFailErrors.isEmpty)
    }

    // MARK: - testStopRecordingWithNoAudioCallsDelegate

    /// When the mock returns nil, the controller must fire didStopWithNoAudio.
    func testStopRecordingWithNoAudioCallsDelegate() async throws {
        mock.stopRecordingResult = nil // default, but explicit for clarity

        controller.startRecording()
        controller.stopRecording()

        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(mock.stopRecordingCallCount, 1)
        XCTAssertEqual(spy.didStopWithNoAudioCount, 1)
        XCTAssertTrue(spy.didStopCalls.isEmpty)
        XCTAssertTrue(spy.didFailErrors.isEmpty)
        XCTAssertEqual(appState.status, .idle)
        XCTAssertEqual(appState.feedbackMessage, "No audio captured")
        XCTAssertEqual(appState.clipboardFeedback, "Try a longer recording or check your microphone input")
    }

    // MARK: - testStopRecordingErrorCallsDelegate

    /// When the mock throws during stop, the controller must fire didFail.
    func testStopRecordingErrorCallsDelegate() async throws {
        mock.stopRecordingShouldThrow = AudioRecorder.RecordingError.conversionFailed(errorCount: 3)

        controller.startRecording()
        controller.stopRecording()

        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(mock.stopRecordingCallCount, 1)
        XCTAssertTrue(spy.didStopCalls.isEmpty)
        XCTAssertEqual(spy.didFailErrors.count, 1)
    }

    // MARK: - testCancelRecordingCallsMock

    /// cancelRecording must reach the mock's cancelRecording method.
    func testCancelRecordingCallsMock() {
        controller.startRecording()
        controller.cancelRecording()

        XCTAssertEqual(mock.cancelRecordingCallCount, 1)
        XCTAssertFalse(controller.isRecording)
        XCTAssertEqual(spy.didCancelCount, 1)
    }
}
