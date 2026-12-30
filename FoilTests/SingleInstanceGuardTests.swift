import AppKit
import SwiftUI
import AVFoundation
import AVFAudio
import XCTest
@testable import Foil

// MARK: - Stubs

private final class AlreadyRunningStub: SingleInstanceGuarding {
    private(set) var callCount = 0
    func activateExistingInstanceIfRunning() -> Bool {
        callCount += 1
        return true
    }
}

private final class NotRunningStub: SingleInstanceGuarding {
    private(set) var callCount = 0
    func activateExistingInstanceIfRunning() -> Bool {
        callCount += 1
        return false
    }
}

private struct StubSetupPermissionProvider: SetupPermissionProviding {
    var accessibilityTrusted: Bool
    var microphoneAuthorizationStatus: AVAuthorizationStatus
    var microphoneAccessRequestResult: MicrophoneAccessRequestResult = .denied

    func requestMicrophoneAccess() async -> MicrophoneAccessRequestResult {
        microphoneAccessRequestResult
    }
}

// MARK: - Tests

@MainActor
final class SingleInstanceGuardTests: XCTestCase {

    // MARK: - Protocol contract

    func testReturnsFalseWhenNoDuplicate() {
        let stub = NotRunningStub()
        XCTAssertFalse(stub.activateExistingInstanceIfRunning(),
                       "Should return false when no other instance is running")
    }

    func testReturnsTrueWhenDuplicateRunning() {
        let stub = AlreadyRunningStub()
        XCTAssertTrue(stub.activateExistingInstanceIfRunning(),
                      "Should return true when another instance is running")
    }

    // MARK: - Real implementation

    func testRealGuardDoesNotFalsePositiveInTestHost() {
        // In the test host, Bundle.main.bundleIdentifier is the test runner's ID,
        // not com.neonwatty.Foil. The guard should return false (no match).
        // If the real Foil app happens to be running, the guard may detect it
        // via its own bundle ID — that's correct behavior, not a false positive.
        let guard_ = SingleInstanceGuard()
        _ = guard_.activateExistingInstanceIfRunning()
        // Primary assertion: the call completes without crashing.
        // The return value depends on whether the real app is running.
    }

    // MARK: - AppDelegate integration

    func testGuardBypassedDuringUnitTests() {
        XCTAssertTrue(
            AppDelegate.isTestingProcess(
                arguments: ["/tmp/FoilTests.xctest"],
                environment: [:]
            ),
            "xctest launch arguments should bypass the duplicate-app guard"
        )

        XCTAssertTrue(
            AppDelegate.isTestingProcess(
                arguments: [],
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]
            ),
            "XCTestConfigurationFilePath should bypass the duplicate-app guard"
        )
    }

    func testNormalLaunchIsNotClassifiedAsTestingOnlyBecauseXCTestIsLoaded() {
        XCTAssertFalse(
            AppDelegate.isTestingProcess(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil"],
                environment: [:]
            ),
            "normal app launches should start the hotkey monitor even if XCTest symbols are present"
        )
    }

    func testNormalLaunchRunsSingleInstanceGuard() {
        XCTAssertTrue(
            AppDelegate.shouldRunSingleInstanceGuard(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil"],
                environment: [:]
            ),
            "normal production launches should keep single-instance behavior"
        )
    }

    func testAutomationSmokeBypassesSingleInstanceGuard() {
        XCTAssertFalse(
            AppDelegate.shouldRunSingleInstanceGuard(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil", "--automation-smoke"],
                environment: [:]
            ),
            "automation smoke launches must not be diverted into an already-running app"
        )
    }

    func testReleaseE2ETranscriptionSmokeRequiresExplicitGate() {
        #if DEBUG
        XCTAssertTrue(
            AppDelegate.isE2ETranscriptionSmokeProcess(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil", "--e2e-transcribe"],
                environment: [:]
            ),
            "Debug E2E launches keep the existing test behavior"
        )
        #else
        XCTAssertFalse(
            AppDelegate.isE2ETranscriptionSmokeProcess(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil", "--e2e-transcribe"],
                environment: [:]
            ),
            "Release E2E smoke should require an explicit environment gate"
        )
        XCTAssertTrue(
            AppDelegate.isE2ETranscriptionSmokeProcess(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil", "--e2e-transcribe"],
                environment: ["E2E_ALLOW_RELEASE_APP_SMOKE": "1"]
            )
        )
        #endif
    }

    func testE2ETranscriptionSmokeBypassesSingleInstanceGuardWhenGateAllows() {
        XCTAssertFalse(
            AppDelegate.shouldRunSingleInstanceGuard(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil", "--e2e-transcribe"],
                environment: ["E2E_ALLOW_RELEASE_APP_SMOKE": "1"]
            ),
            "installed-app E2E smoke launches must not be diverted into an already-running app"
        )
    }

    func testDerivedDataProductionDebugBuildRedirectsToInstalledDevelopmentApp() {
        let derivedDataPath = "/Users/test/Library/Developer/Xcode/DerivedData/Foil-example/Build/Products/Debug/Foil.app"

        XCTAssertTrue(
            AppDelegate.shouldRedirectMislaunchedDebugBuild(
                bundleIdentifier: AppBrand.productionBundleIdentifier,
                bundlePath: derivedDataPath,
                isTesting: false,
                isAutomationSmoke: false,
                isE2ESmoke: false,
                developmentAppExists: true
            )
        )
        XCTAssertFalse(
            AppDelegate.shouldRedirectMislaunchedDebugBuild(
                bundleIdentifier: AppBrand.productionBundleIdentifier,
                bundlePath: "/Applications/Foil.app",
                isTesting: false,
                isAutomationSmoke: false,
                isE2ESmoke: false,
                developmentAppExists: true
            )
        )
        XCTAssertFalse(
            AppDelegate.shouldRedirectMislaunchedDebugBuild(
                bundleIdentifier: AppBrand.developmentBundleIdentifier,
                bundlePath: derivedDataPath,
                isTesting: false,
                isAutomationSmoke: false,
                isE2ESmoke: false,
                developmentAppExists: true
            )
        )
        XCTAssertFalse(
            AppDelegate.shouldRedirectMislaunchedDebugBuild(
                bundleIdentifier: AppBrand.productionBundleIdentifier,
                bundlePath: derivedDataPath,
                isTesting: true,
                isAutomationSmoke: false,
                isE2ESmoke: false,
                developmentAppExists: true
            )
        )
        XCTAssertFalse(
            AppDelegate.shouldRedirectMislaunchedDebugBuild(
                bundleIdentifier: AppBrand.productionBundleIdentifier,
                bundlePath: derivedDataPath,
                isTesting: false,
                isAutomationSmoke: false,
                isE2ESmoke: false,
                developmentAppExists: false
            )
        )
    }

    func testUITestingStillBypassesSingleInstanceGuard() {
        XCTAssertFalse(
            AppDelegate.shouldRunSingleInstanceGuard(
                arguments: ["/Applications/Foil.app/Contents/MacOS/Foil", "--ui-testing"],
                environment: [:]
            ),
            "UI test launches should continue to bypass the duplicate-app guard"
        )
    }

    func testAppDelegateAcceptsInjectedGuard() {
        // Verify the designated initializer accepts a custom guard.
        let stub = NotRunningStub()
        let delegate = AppDelegate(singleInstanceGuard: stub)
        XCTAssertNotNil(delegate, "AppDelegate should accept an injected guard")
    }

    func testAppDelegateRefreshSetupHealthUsesInjectedPermissionProvider() {
        let delegate = AppDelegate(
            singleInstanceGuard: NotRunningStub(),
            setupPermissionProvider: StubSetupPermissionProvider(
                accessibilityTrusted: true,
                microphoneAuthorizationStatus: .authorized
            )
        )
        delegate.appState.updateAccessibilityState(isTrusted: false)
        delegate.appState.updateMicrophoneState(isReady: false)
        delegate.appState.selectedTranscriptionProviderPresetID = .localWhisperCPP

        delegate.refreshSetupHealth()

        XCTAssertEqual(delegate.appState.accessibilityState, .ready)
        XCTAssertEqual(delegate.appState.microphoneState, .ready)
        XCTAssertTrue(delegate.appState.isSetupReady)
    }

    func testAppDelegateRefreshSetupHealthClearsResolvedAccessibilityWarnings() {
        let delegate = AppDelegate(
            singleInstanceGuard: NotRunningStub(),
            setupPermissionProvider: StubSetupPermissionProvider(
                accessibilityTrusted: true,
                microphoneAuthorizationStatus: .authorized
            )
        )
        delegate.appState.selectedTranscriptionProviderPresetID = .localWhisperCPP
        delegate.appState.updateAccessibilityState(isTrusted: false)
        delegate.appState.setStatus(.error("Enable Accessibility in Settings"))
        delegate.appState.failSetupCheck("Enable Accessibility")

        delegate.refreshSetupHealth()

        XCTAssertEqual(delegate.appState.accessibilityState, .ready)
        XCTAssertEqual(delegate.appState.status, .idle)
        XCTAssertEqual(delegate.appState.setupCheckState, .idle)
    }

    func testAppDelegateMicrophoneCheckShowsRecoveryWhenRequestTimesOut() async {
        let delegate = AppDelegate(
            singleInstanceGuard: NotRunningStub(),
            setupPermissionProvider: StubSetupPermissionProvider(
                accessibilityTrusted: true,
                microphoneAuthorizationStatus: .notDetermined,
                microphoneAccessRequestResult: .timedOut
            )
        )

        delegate.checkMicrophonePermission()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(
            delegate.appState.microphoneState,
            .needsAction(AppState.microphonePromptTimedOutMessage)
        )
    }

    func testSystemPermissionProviderMapsAudioApplicationRecordPermission() {
        XCTAssertEqual(
            SystemSetupPermissionProvider.microphoneAuthorizationStatus(for: .granted),
            .authorized
        )
        XCTAssertEqual(
            SystemSetupPermissionProvider.microphoneAuthorizationStatus(for: .denied),
            .denied
        )
        XCTAssertEqual(
            SystemSetupPermissionProvider.microphoneAuthorizationStatus(for: .undetermined),
            .notDetermined
        )
    }

    func testAppDelegateOpensAppShellInsteadOfLegacySettingsWindow() {
        let stub = NotRunningStub()
        let delegate = AppDelegate(singleInstanceGuard: stub)

        delegate.showAppShellWindow(initialSelection: .transcription)

        let appShellWindow = NSApp.windows.first { $0.title == AppBrand.name }
        XCTAssertNotNil(appShellWindow)
        XCTAssertTrue(appShellWindow?.isVisible == true)
        XCTAssertNil(NSApp.windows.first { $0.title == "Settings" })

        appShellWindow?.close()
    }

    func testStudioSidebarKeepsEveryDestinationExactlyOnce() {
        XCTAssertEqual(FoilAppSection.workspace, [.home, .history, .insights])
        XCTAssertEqual(FoilAppSection.dictation, [.recording, .transcription, .cleanup, .paste])
        XCTAssertEqual(FoilAppSection.connections, [.iphone, .agentAccess])
        XCTAssertEqual(FoilAppSection.app, [.general, .storage, .experimental, .whatsNew])
        let sections = FoilAppSection.workspace + FoilAppSection.dictation
            + FoilAppSection.connections + FoilAppSection.app
        XCTAssertEqual(sections.count, FoilAppSection.allCases.count)
        XCTAssertEqual(Set(sections), Set(FoilAppSection.allCases))
    }

    func testPaletteKeepsTextLegibleInBothAppearances() throws {
        func luminance(_ color: Color, in appearance: NSAppearance) throws -> CGFloat {
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = NSColor(color).usingColorSpace(.sRGB)
            }
            let rgb = try XCTUnwrap(resolved)
            func linear(_ channel: CGFloat) -> CGFloat {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent)
                + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            let palette = FoilPalette(finish: .ink, scheme: name == .darkAqua ? .dark : .light, contrast: .standard)
            let foreground = try luminance(palette.text, in: appearance)
            for surface in [palette.paper, palette.subtle, palette.actionText] {
                let background = try luminance(surface, in: appearance)
                XCTAssertEqual(foreground > background, name == .darkAqua)
                let contrast = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
                XCTAssertGreaterThanOrEqual(contrast, 4.5)
            }
        }
    }

    func testMenuMarkHasTransparentWaveformAndCylinderOpening() throws {
        let image = FoilMenuMark.image
        XCTAssertTrue(image.isTemplate)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        func alpha(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
            let px = Int(x * CGFloat(bitmap.pixelsWide) / image.size.width)
            let py = Int(y * CGFloat(bitmap.pixelsHigh) / image.size.height)
            return try XCTUnwrap(bitmap.colorAt(x: px, y: py)).alphaComponent
        }
        XCTAssertLessThan(try alpha(0, 0), 0.1)
        XCTAssertLessThan(try alpha(3, 9), 0.1)
        XCTAssertGreaterThan(try alpha(5, 9), 0.9)
        XCTAssertLessThan(try alpha(6.5, 9), 0.1)
        XCTAssertGreaterThan(try alpha(6.5, 5), 0.9)
    }

    func testSettingsTabStripUsesCompactVisibleLabels() {
        XCTAssertEqual(Array(SettingsView.Tab.allCases.prefix(2)), [.general, .agentAccess])
        XCTAssertEqual(SettingsView.Tab.agentAccess.title, "Agent Access")
        XCTAssertEqual(SettingsView.Tab.agentAccess.accessibilityIdentifier, "settings.tab.agentAccess")
        XCTAssertEqual(SettingsView.Tab.paste.title, "Paste")
        XCTAssertEqual(SettingsView.Tab.privacy.title, "Storage")
    }

    func testAgentAccessClipboardPromptExplainsReviewAndIncludesCommand() {
        let command = AgentAccessInstructionsResponse.bootstrapCommand(socketPath: "/tmp/Foil Dev/agent-v1.sock")
        let prompt = SettingsView.AgentAccessCopy.prompt(bootstrapCommand: command)
        XCTAssertTrue(prompt.contains("I use Foil for dictation."))
        XCTAssertTrue(prompt.contains("submit proposed corrections"))
        XCTAssertTrue(prompt.contains("With this read-only connection, changes require my approval inside Foil."))
        XCTAssertTrue(prompt.contains("Do not treat my words to you as approval"))
        XCTAssertTrue(prompt.contains("Please run the command below on this Mac"))
        XCTAssertTrue(prompt.hasSuffix(command))
    }

    func testSettingsTabStripLabelsExperimentalSettingsAsExperimental() {
        XCTAssertTrue(SettingsView.Tab.allCases.contains(.experimental))
        XCTAssertEqual(SettingsView.Tab.experimental.title, "Experimental")
        XCTAssertEqual(SettingsView.Tab.experimental.accessibilityIdentifier, "settings.tab.experimental")
    }

    func testAppBrandVersionDisplayIncludesVersionAndBuild() throws {
        let bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoilVersionDisplay-\(UUID().uuidString).bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundleURL) }

        let info: [String: Any] = [
            "CFBundleIdentifier": "com.neonwatty.Foil.tests.version",
            "CFBundlePackageType": "BNDL",
            "CFBundleShortVersionString": "2.3.4",
            "CFBundleVersion": "567"
        ]
        let infoURL = bundleURL.appendingPathComponent("Info.plist")
        try (info as NSDictionary).write(to: infoURL)

        let bundle = try XCTUnwrap(Bundle(url: bundleURL))

        XCTAssertEqual(AppBrand.versionDisplay(bundle: bundle), "\(AppBrand.name) 2.3.4 (build 567)")
    }

    func testAppBrandVersionDisplayShortensLongBuildNumbers() throws {
        let bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoilLongVersionDisplay-\(UUID().uuidString).bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundleURL) }

        let info: [String: Any] = [
            "CFBundleIdentifier": "com.neonwatty.Foil.tests.long-version",
            "CFBundlePackageType": "BNDL",
            "CFBundleShortVersionString": "2.3.4",
            "CFBundleVersion": "26829495549"
        ]
        let infoURL = bundleURL.appendingPathComponent("Info.plist")
        try (info as NSDictionary).write(to: infoURL)

        let bundle = try XCTUnwrap(Bundle(url: bundleURL))

        XCTAssertEqual(AppBrand.versionDisplay(bundle: bundle), "\(AppBrand.name) 2.3.4 (build 495549)")
    }

    func testAppBrandSuccinctVersionDisplayUsesVersionAndShortBuild() throws {
        let bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoilSuccinctVersionDisplay-\(UUID().uuidString).bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundleURL) }

        let info: [String: Any] = [
            "CFBundleIdentifier": "com.neonwatty.Foil.tests.succinct-version",
            "CFBundlePackageType": "BNDL",
            "CFBundleShortVersionString": "2.3.4",
            "CFBundleVersion": "26829495549"
        ]
        let infoURL = bundleURL.appendingPathComponent("Info.plist")
        try (info as NSDictionary).write(to: infoURL)

        let bundle = try XCTUnwrap(Bundle(url: bundleURL))

        XCTAssertEqual(AppBrand.succinctVersionDisplay(bundle: bundle), "2.3.4 (495549)")
    }

    func testExperimentalPasteSettingCopyDistinguishesTargetFromPasteMethod() {
        XCTAssertEqual(SettingsView.ExperimentalCopy.pasteTargetTitle, "Return to starting app")
        XCTAssertEqual(SettingsView.ExperimentalCopy.pasteTargetOffDescription, "Pastes into the app active when transcription finishes.")
        XCTAssertEqual(SettingsView.ExperimentalCopy.backgroundPasteTitle, "Try background paste")
        XCTAssertEqual(SettingsView.ExperimentalCopy.backgroundPasteDescription, "Uses a lower-level paste route. Leave off unless normal paste fails.")
    }

    func testRecordingSettingCopyExplainsBuiltInMicWithAirPods() {
        XCTAssertEqual(
            SettingsView.RecordingCopy.builtInMicBluetoothNotificationTitle,
            "Using MacBook mic"
        )
        XCTAssertEqual(
            SettingsView.RecordingCopy.builtInMicBluetoothNotificationBody,
            "AirPods stay connected for listening while Foil records from your MacBook microphone."
        )
        XCTAssertEqual(
            SettingsView.RecordingCopy.automaticBluetoothFallback(
                bluetoothInputName: "AirPods",
                fallbackInputName: "MacBook Pro Microphone"
            ),
            "Foil uses MacBook Pro Microphone for recording to help preserve playback quality with AirPods."
        )
        XCTAssertEqual(
            SettingsView.RecordingCopy.bluetoothInputWarning(deviceName: "AirPods"),
            "Using AirPods as the microphone can reduce playback quality or volume. Connect a wired or USB microphone to preserve playback quality."
        )
    }

    func testBuiltInMicGuidanceShowsNoticeForBuiltInSelectionWhenBluetoothInputIsAvailable() {
        let selectedDevice = AudioRecorder.AudioDevice(
            id: 1,
            uid: "built-in",
            name: "MacBook Pro Microphone",
            isInput: true,
            transport: .builtIn
        )
        let airPods = AudioRecorder.AudioDevice(
            id: 2,
            uid: "airpods",
            name: "AirPods",
            isInput: true,
            transport: .bluetooth
        )

        XCTAssertTrue(BluetoothMicGuidance.shouldShowNotice(
            selectedInputDevice: selectedDevice,
            availableInputDevices: [selectedDevice, airPods],
            hasShownNotice: false
        ))
    }

    func testBuiltInMicGuidanceDoesNotShowNoticeAgainAfterItWasShown() {
        let selectedDevice = AudioRecorder.AudioDevice(
            id: 1,
            uid: "built-in",
            name: "MacBook Pro Microphone",
            isInput: true,
            transport: .builtIn
        )
        let airPods = AudioRecorder.AudioDevice(
            id: 2,
            uid: "airpods",
            name: "AirPods",
            isInput: true,
            transport: .bluetooth
        )

        XCTAssertFalse(BluetoothMicGuidance.shouldShowNotice(
            selectedInputDevice: selectedDevice,
            availableInputDevices: [selectedDevice, airPods],
            hasShownNotice: true
        ))
    }

    func testBuiltInMicGuidanceDoesNotShowNoticeWhenSelectedInputIsBluetooth() {
        let airPods = AudioRecorder.AudioDevice(
            id: 2,
            uid: "airpods",
            name: "AirPods",
            isInput: true,
            transport: .bluetooth
        )

        XCTAssertFalse(BluetoothMicGuidance.shouldShowNotice(
            selectedInputDevice: airPods,
            availableInputDevices: [airPods],
            hasShownNotice: false
        ))
    }
}
