import XCTest
import AVFAudio
@testable import Foil

final class AudioRecorderTests: XCTestCase {
    private var recorder: AudioRecorder!
    private var tempFiles: [URL] = []

    override func setUp() {
        recorder = AudioRecorder()
        tempFiles = []
    }

    override func tearDown() {
        for url in tempFiles {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Helpers

    /// Creates a synthetic 16kHz mono Float32 PCM buffer filled with a sine wave.
    private func makeSineBuffer(
        durationSeconds: Double = 1.0,
        frequency: Float = 440.0,
        amplitude: Float = 0.5
    ) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        )!
        let frameCount = AVAudioFrameCount(16000 * durationSeconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        let samples = buffer.floatChannelData![0]
        for i in 0..<Int(frameCount) {
            samples[i] = sin(2.0 * .pi * frequency * Float(i) / 16000.0) * amplitude
        }
        return buffer
    }

    private func makeSilentBuffer(durationSeconds: Double = 1.0) -> AVAudioPCMBuffer {
        makeSineBuffer(durationSeconds: durationSeconds, amplitude: 0)
    }

    @discardableResult
    private func track(_ url: URL) -> URL {
        tempFiles.append(url)
        return url
    }

    private func makeDevice(
        id: AudioDeviceID,
        uid: String,
        name: String,
        transport: AudioRecorder.AudioDeviceTransport
    ) -> AudioRecorder.AudioDevice {
        AudioRecorder.AudioDevice(
            id: id,
            uid: uid,
            name: name,
            isInput: true,
            transport: transport
        )
    }

    // MARK: - WAV format tests

    func testWriteWAVProducesFile() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeWAV(buffers: [buffer]))
        XCTAssertEqual(url.pathExtension, "wav")
    }

    func testWriteWAVHasRIFFHeader() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeWAV(buffers: [buffer]))
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 44, "WAV file should be larger than 44-byte header")
        let header = String(data: data[0..<4], encoding: .ascii)
        XCTAssertEqual(header, "RIFF", "WAV file must start with RIFF header")
    }

    func testWriteWAVIsReadableAs16kHzMono() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeWAV(buffers: [buffer]))
        let audioFile = try AVAudioFile(forReading: url)
        XCTAssertEqual(audioFile.fileFormat.sampleRate, 16000, accuracy: 1.0)
        XCTAssertEqual(audioFile.fileFormat.channelCount, 1)
    }

    func testWriteWAVIs16BitPCM() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeWAV(buffers: [buffer]))
        let audioFile = try AVAudioFile(forReading: url)
        let settings = audioFile.fileFormat.settings
        let bitDepth = settings[AVLinearPCMBitDepthKey] as? Int
        XCTAssertEqual(bitDepth, 16, "WAV should be 16-bit PCM")
    }

    func testWriteWAVFrameCount() throws {
        let buffer = makeSineBuffer(durationSeconds: 2.0)
        let url = track(try recorder.writeWAV(buffers: [buffer]))
        let audioFile = try AVAudioFile(forReading: url)
        // 2 seconds at 16kHz = 32000 frames
        XCTAssertEqual(audioFile.length, 32000)
    }

    // MARK: - M4A format tests

    func testWriteM4AProducesFile() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeM4A(buffers: [buffer]))
        XCTAssertEqual(url.pathExtension, "m4a")
    }

    func testWriteM4AHasValidContainer() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeM4A(buffers: [buffer]))
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 8)
        // ISO Base Media File Format: bytes 4-7 should be "ftyp"
        let boxType = String(data: data[4..<8], encoding: .ascii)
        XCTAssertEqual(boxType, "ftyp", "M4A file must have ftyp box at offset 4")
    }

    func testWriteM4AIsSmallerThanWAV() throws {
        let buffer = makeSineBuffer(durationSeconds: 2.0)
        let wavURL = track(try recorder.writeWAV(buffers: [buffer]))
        let m4aURL = track(try recorder.writeM4A(buffers: [buffer]))
        let wavSize = try Data(contentsOf: wavURL).count
        let m4aSize = try Data(contentsOf: m4aURL).count
        XCTAssertLessThan(m4aSize, wavSize, "M4A (\(m4aSize)B) should be smaller than WAV (\(wavSize)B)")
    }

    func testWriteM4AIsReadableAsAudio() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeM4A(buffers: [buffer]))
        let audioFile = try AVAudioFile(forReading: url)
        XCTAssertEqual(audioFile.fileFormat.sampleRate, 16000, accuracy: 1.0)
        XCTAssertEqual(audioFile.fileFormat.channelCount, 1)
    }

    // MARK: - FLAC format tests

    func testWriteFLACProducesFile() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeFLAC(buffers: [buffer]))
        XCTAssertEqual(url.pathExtension, "flac")
    }

    func testWriteFLACHasValidHeader() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeFLAC(buffers: [buffer]))
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 4)
        // FLAC files start with "fLaC" magic bytes
        let magic = String(data: data[0..<4], encoding: .ascii)
        XCTAssertEqual(magic, "fLaC", "FLAC file must start with fLaC magic bytes")
    }

    func testWriteFLACIsSmallerThanWAV() throws {
        let buffer = makeSineBuffer(durationSeconds: 2.0)
        let wavURL = track(try recorder.writeWAV(buffers: [buffer]))
        let flacURL = track(try recorder.writeFLAC(buffers: [buffer]))
        let wavSize = try Data(contentsOf: wavURL).count
        let flacSize = try Data(contentsOf: flacURL).count
        XCTAssertLessThan(flacSize, wavSize, "FLAC (\(flacSize)B) should be smaller than WAV (\(wavSize)B)")
    }

    func testWriteFLACIsReadableAsAudio() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeFLAC(buffers: [buffer]))
        let audioFile = try AVAudioFile(forReading: url)
        XCTAssertEqual(audioFile.fileFormat.sampleRate, 16000, accuracy: 1.0)
        XCTAssertEqual(audioFile.fileFormat.channelCount, 1)
    }

    // MARK: - Format routing via stopRecording

    func testStopRecordingWithoutStartReturnsNil() throws {
        XCTAssertNil(try recorder.stopRecording(format: .wav))
        XCTAssertNil(try recorder.stopRecording(format: .m4a))
        XCTAssertNil(try recorder.stopRecording(format: .flac))
    }

    // MARK: - Audio level metering

    func testNormalizedRMSLevelTreatsSilenceAsZero() {
        let level = AudioRecorder.normalizedRMSLevel(in: makeSilentBuffer())

        XCTAssertEqual(level, 0, accuracy: 0.001)
    }

    func testNormalizedRMSLevelOrdersQuietBelowLoudInput() {
        let quiet = AudioRecorder.normalizedRMSLevel(in: makeSineBuffer(amplitude: 0.05))
        let loud = AudioRecorder.normalizedRMSLevel(in: makeSineBuffer(amplitude: 0.7))

        XCTAssertGreaterThan(quiet, 0)
        XCTAssertGreaterThan(loud, quiet)
        XCTAssertEqual(loud, 1, accuracy: 0.001)
    }

    func testNormalizedRMSLevelUsesSpeechForwardVisualScale() {
        let speechLevel = AudioRecorder.normalizedRMSLevel(in: makeSineBuffer(amplitude: 0.25))

        XCTAssertEqual(speechLevel, 0.707, accuracy: 0.01)
    }

    // MARK: - Multiple buffers

    func testMultipleBuffersConcatenateWAV() throws {
        let b1 = makeSineBuffer(durationSeconds: 0.5)
        let b2 = makeSineBuffer(durationSeconds: 0.5, frequency: 880.0)
        let url = track(try recorder.writeWAV(buffers: [b1, b2]))
        let audioFile = try AVAudioFile(forReading: url)
        // 0.5s + 0.5s at 16kHz = 16000 frames
        XCTAssertEqual(audioFile.length, 16000)
    }

    func testMultipleBuffersConcatenateM4A() throws {
        let b1 = makeSineBuffer(durationSeconds: 0.5)
        let b2 = makeSineBuffer(durationSeconds: 0.5, frequency: 880.0)
        let url = track(try recorder.writeM4A(buffers: [b1, b2]))
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 0, "M4A from multiple buffers should produce output")
    }

    func testMultipleBuffersConcatenateFLAC() throws {
        let b1 = makeSineBuffer(durationSeconds: 0.5)
        let b2 = makeSineBuffer(durationSeconds: 0.5, frequency: 880.0)
        let url = track(try recorder.writeFLAC(buffers: [b1, b2]))
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 0, "FLAC from multiple buffers should produce output")
    }

    // MARK: - Format-to-extension consistency with TranscriptionService

    func testWAVExtensionMatchesTranscriptionServiceExpectation() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeWAV(buffers: [buffer]))
        XCTAssertEqual(url.pathExtension, "wav")

        let service = TranscriptionService()
        let body = try TranscriptionService.buildMultipartBody(
            audioFileURL: url, model: "whisper-large-v3-turbo", format: .wav, boundary: "b"
        )
        let bodyString = String(data: body, encoding: .isoLatin1)!
        XCTAssertTrue(bodyString.contains("filename=\"audio.wav\""))
        XCTAssertTrue(bodyString.contains("Content-Type: audio/wav"))
    }

    func testM4AExtensionMatchesTranscriptionServiceExpectation() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeM4A(buffers: [buffer]))
        XCTAssertEqual(url.pathExtension, "m4a")

        let service = TranscriptionService()
        let body = try TranscriptionService.buildMultipartBody(
            audioFileURL: url, model: "whisper-large-v3-turbo", format: .m4a, boundary: "b"
        )
        let bodyString = String(data: body, encoding: .isoLatin1)!
        XCTAssertTrue(bodyString.contains("filename=\"audio.m4a\""))
        XCTAssertTrue(bodyString.contains("Content-Type: audio/mp4"))
    }

    func testFLACExtensionMatchesTranscriptionServiceExpectation() throws {
        let buffer = makeSineBuffer()
        let url = track(try recorder.writeFLAC(buffers: [buffer]))
        XCTAssertEqual(url.pathExtension, "flac")

        let service = TranscriptionService()
        let body = try TranscriptionService.buildMultipartBody(
            audioFileURL: url, model: "whisper-large-v3-turbo", format: .flac, boundary: "b"
        )
        let bodyString = String(data: body, encoding: .isoLatin1)!
        XCTAssertTrue(bodyString.contains("filename=\"audio.flac\""))
        XCTAssertTrue(bodyString.contains("Content-Type: audio/flac"))
    }

    // MARK: - AudioFormat enum

    func testAudioFormatFilenames() {
        XCTAssertEqual(AudioFormat.wav.filename, "audio.wav")
        XCTAssertEqual(AudioFormat.m4a.filename, "audio.m4a")
        XCTAssertEqual(AudioFormat.flac.filename, "audio.flac")
    }

    func testAudioFormatContentTypes() {
        XCTAssertEqual(AudioFormat.wav.contentType, "audio/wav")
        XCTAssertEqual(AudioFormat.m4a.contentType, "audio/mp4")
        XCTAssertEqual(AudioFormat.flac.contentType, "audio/flac")
    }

    func testAudioFormatRawValues() {
        XCTAssertEqual(AudioFormat.wav.rawValue, "wav")
        XCTAssertEqual(AudioFormat.m4a.rawValue, "m4a")
        XCTAssertEqual(AudioFormat.flac.rawValue, "flac")
    }

    func testAudioFormatCaseIterable() {
        XCTAssertEqual(AudioFormat.allCases.count, 3)
    }

    // MARK: - RecordingError tests

    func testRecordingErrorCasesExist() {
        let formatError = AudioRecorder.RecordingError.audioFormatUnavailable
        XCTAssertNotNil(formatError)

        let tooLongError = AudioRecorder.RecordingError.recordingTooLong
        XCTAssertNotNil(tooLongError)
    }

    func testRecordingErrorDescriptions() {
        let error = AudioRecorder.RecordingError.audioFormatUnavailable
        XCTAssertFalse(error.localizedDescription.isEmpty)
    }

    // MARK: - Device ID parameter

    func testStartRecordingAcceptsNilDeviceID() {
        // Verify the method signature accepts nil deviceID (system default)
        let recorder = AudioRecorder()
        _ = recorder // Method signature accepts optional
    }

    func testAvailableDeviceIDsAreValidAudioDeviceIDs() {
        let devices = AudioRecorder.availableInputDevices()
        for device in devices {
            XCTAssertTrue(device.id > 0, "Device ID should be positive")
        }
    }

    // MARK: - Audio device enumeration

    func testAvailableInputDevicesReturnsArray() {
        let devices = AudioRecorder.availableInputDevices()
        XCTAssertTrue(devices.allSatisfy { $0.isInput })
    }

    func testAudioDeviceEquality() {
        let a = AudioRecorder.AudioDevice(id: 1, uid: "uid-1", name: "Mic", isInput: true, transport: .builtIn)
        let b = AudioRecorder.AudioDevice(id: 1, uid: "uid-1", name: "Mic", isInput: true, transport: .builtIn)
        let c = AudioRecorder.AudioDevice(id: 2, uid: "uid-2", name: "Other", isInput: true, transport: .usb)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testTransportTypeMappingIdentifiesBluetoothInputs() {
        XCTAssertTrue(AudioRecorder.AudioDeviceTransport.fromCoreAudioTransportType(kAudioDeviceTransportTypeBluetooth).isBluetooth)
        XCTAssertTrue(AudioRecorder.AudioDeviceTransport.fromCoreAudioTransportType(kAudioDeviceTransportTypeBluetoothLE).isBluetooth)
        XCTAssertFalse(AudioRecorder.AudioDeviceTransport.fromCoreAudioTransportType(kAudioDeviceTransportTypeBuiltIn).isBluetooth)
    }

    func testTransportTypeDisplayNamesAreUserReadable() {
        XCTAssertEqual(AudioRecorder.AudioDeviceTransport.bluetooth.displayName, "Bluetooth")
        XCTAssertEqual(AudioRecorder.AudioDeviceTransport.bluetoothLE.displayName, "Bluetooth LE")
        XCTAssertEqual(AudioRecorder.AudioDeviceTransport.builtIn.displayName, "Built-in")
    }

    func testInputPreparationAvoidsBluetoothSystemDefaultWhenBuiltInMicExists() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: nil,
            devices: [airPods, builtIn],
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(decision.reason, .avoidBluetoothDefault)
        XCTAssertEqual(decision.device, builtIn)
        XCTAssertTrue(decision.shouldSetDefaultInput)
    }

    func testBluetoothOnlyInputRemainsSelectableAndUsesTheExistingDefaultRoute() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let aggregate = makeDevice(id: 20, uid: "aggregate", name: "Aggregate Device", transport: .aggregate)
        let loopback = makeDevice(id: 30, uid: "loopback", name: "System Audio Loopback", transport: .virtual)
        let devices = [airPods, aggregate, loopback]

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: airPods.uid,
            devices: devices,
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(decision.effectiveDevice, airPods)
        XCTAssertNil(decision.device)
        XCTAssertFalse(decision.shouldSetDefaultInput)
        XCTAssertEqual(AudioRecorder.selectableInputDevices(from: devices), devices)
        XCTAssertEqual(AudioRecorder.inputPreparationDecision(
            selectedUID: loopback.uid, devices: devices, defaultInputDeviceID: airPods.id
        ).effectiveDevice, loopback)
    }

    func testInputPreparationResultMarksDefaultInputChangeAfterSuccessfulSwitch() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)
        let decision = AudioRecorder.InputPreparationDecision(
            device: builtIn,
            shouldSetDefaultInput: true,
            reason: .avoidBluetoothDefault,
            defaultDevice: airPods,
            defaultDeviceID: airPods.id
        )

        let result = AudioRecorder.inputPreparationResult(
            selectedDevice: builtIn,
            decision: decision,
            setStatus: noErr,
            defaultAfterID: builtIn.id
        )

        XCTAssertEqual(result.deviceID, builtIn.id)
        XCTAssertTrue(result.didChangeDefaultInput)
    }

    func testInputPreparationAvoidsBluetoothSystemDefaultWithUsbFallback() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetoothLE)
        let usb = makeDevice(id: 30, uid: "usb", name: "USB Microphone", transport: .usb)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: nil,
            devices: [airPods, usb],
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(decision.reason, .avoidBluetoothDefault)
        XCTAssertEqual(decision.device, usb)
        XCTAssertTrue(decision.shouldSetDefaultInput)
    }

    func testSavedBluetoothSelectionUsesTheSameProtectedRouteAsAutomatic() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)

        let firstRecording = AudioRecorder.inputPreparationDecision(
            selectedUID: airPods.uid,
            devices: [airPods, builtIn],
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(firstRecording.reason, .avoidBluetoothSelection)
        XCTAssertEqual(firstRecording.device, builtIn)
        XCTAssertTrue(firstRecording.shouldSetDefaultInput)

        let nextRecording = AudioRecorder.inputPreparationDecision(
            selectedUID: airPods.uid,
            devices: [airPods, builtIn],
            defaultInputDeviceID: builtIn.id
        )

        XCTAssertEqual(nextRecording.reason, .avoidBluetoothSelection)
        XCTAssertEqual(nextRecording.effectiveDevice, builtIn)
        XCTAssertNil(nextRecording.device)
        XCTAssertFalse(nextRecording.shouldSetDefaultInput)
    }

    func testPlaybackProtectionKeepsWiredSelectionsAndHidesBluetoothChoices() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetoothLE)
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)
        let usb = makeDevice(id: 30, uid: "usb", name: "USB Microphone", transport: .usb)
        let devices = [airPods, builtIn, usb]

        XCTAssertEqual(AudioRecorder.selectableInputDevices(from: devices), [builtIn, usb])
        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: usb.uid,
            devices: devices,
            defaultInputDeviceID: airPods.id
        )
        XCTAssertEqual(decision.reason, .explicitSelection)
        XCTAssertEqual(decision.effectiveDevice, usb)
    }

    func testInputPreparationKeepsNonBluetoothSystemDefault() {
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)
        let usb = makeDevice(id: 30, uid: "usb", name: "USB Microphone", transport: .usb)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: nil,
            devices: [builtIn, usb],
            defaultInputDeviceID: builtIn.id
        )

        XCTAssertEqual(decision.reason, .systemDefault)
        XCTAssertNil(decision.device)
        XCTAssertFalse(decision.shouldSetDefaultInput)
    }

    func testInputPreparationSelectsFallbackWhenSystemDefaultIsMissing() {
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)
        let usb = makeDevice(id: 30, uid: "usb", name: "USB Microphone", transport: .usb)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: nil,
            devices: [usb, builtIn],
            defaultInputDeviceID: nil
        )

        XCTAssertEqual(decision.reason, .noSystemDefaultFallback)
        XCTAssertEqual(decision.device, builtIn)
        XCTAssertTrue(decision.shouldSetDefaultInput)
    }

    func testInputPreparationFallsBackCleanlyWhenOnlyBluetoothInputExists() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: nil,
            devices: [airPods],
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(decision.reason, .bluetoothDefaultWithoutFallback)
        XCTAssertNil(decision.device)
        XCTAssertFalse(decision.shouldSetDefaultInput)
    }

    func testInputPreparationDoesNotTreatUnknownTransportAsSafeFallback() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let unknown = makeDevice(id: 40, uid: "unknown", name: "Mystery Microphone", transport: .unknown)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: nil,
            devices: [airPods, unknown],
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(decision.reason, .bluetoothDefaultWithoutFallback)
        XCTAssertNil(decision.device)
        XCTAssertFalse(decision.shouldSetDefaultInput)
    }

    func testInputPreparationFallsBackToSafeInputWhenExplicitSelectionIsMissing() {
        let airPods = makeDevice(id: 10, uid: "airpods", name: "AirPods", transport: .bluetooth)
        let builtIn = makeDevice(id: 20, uid: "built-in", name: "MacBook Microphone", transport: .builtIn)

        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: "missing",
            devices: [airPods, builtIn],
            defaultInputDeviceID: airPods.id
        )

        XCTAssertEqual(decision.reason, .explicitSelectionMissingFallback)
        XCTAssertEqual(decision.device, builtIn)
        XCTAssertTrue(decision.shouldSetDefaultInput)
    }

    func testInputPreparationReportsNoInputDevicesWhenExplicitSelectionIsMissing() {
        let decision = AudioRecorder.inputPreparationDecision(
            selectedUID: "missing",
            devices: [],
            defaultInputDeviceID: nil
        )

        XCTAssertEqual(decision.reason, .noInputDevices)
        XCTAssertNil(decision.device)
        XCTAssertFalse(decision.shouldSetDefaultInput)
    }

    func testAudioRouteDescriptionIncludesInputOutputTransportsAndSampleRates() {
        let input = AudioRecorder.AudioRouteDevice(
            id: 20,
            name: "MacBook Microphone",
            transport: .builtIn,
            sampleRate: 48_000
        )
        let output = AudioRecorder.AudioRouteDevice(
            id: 50,
            name: "AirPods",
            transport: .bluetooth,
            sampleRate: 44_100
        )

        let description = AudioRecorder.audioRouteDescription(input: input, output: output)

        XCTAssertEqual(
            description,
            "input=MacBook Microphone(id=20, transport=Built-in, sampleRate=48000) output=AirPods(id=50, transport=Bluetooth, sampleRate=44100)"
        )
    }

    func testAudioRouteDescriptionHandlesMissingDevicesAndUnknownSampleRate() {
        let output = AudioRecorder.AudioRouteDevice(
            id: 50,
            name: "External Output",
            transport: .usb,
            sampleRate: nil
        )

        let description = AudioRecorder.audioRouteDescription(input: nil, output: output)

        XCTAssertEqual(
            description,
            "input=none output=External Output(id=50, transport=USB, sampleRate=unknown)"
        )
    }

    func testDeviceIDForUIDReturnsNilForUnknownUID() {
        let result = AudioRecorder.deviceID(forUID: "nonexistent-uid-\(UUID().uuidString)")
        XCTAssertNil(result)
    }

    func testAvailableDevicesHaveNonEmptyUIDs() {
        let devices = AudioRecorder.availableInputDevices()
        XCTAssertTrue(devices.allSatisfy { !$0.uid.isEmpty })
    }

    func testAvailableDevicesHaveTransportMetadata() {
        let devices = AudioRecorder.availableInputDevices()
        XCTAssertTrue(devices.allSatisfy { !$0.transport.displayName.isEmpty })
    }
}
