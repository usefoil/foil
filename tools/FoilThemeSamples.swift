// Built by scripts/render-theme-samples.sh against the matching Debug product.
// Never instantiate FoilApp or AppDelegate. All views are detached from the desktop.
import AppKit
import CryptoKit
import SwiftUI
@testable import Foil

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

// Offscreen AppKit has no popover presentation. Composite the production
// choices over the same native pane and verify dismissal restores its pixels.
@MainActor @Observable
private final class OverlayState {
    var isPresented = false
    func dismiss() { isPresented = false }
}

private struct OffscreenChoices: View {
    let state: OverlayState
    let choices: FoilThemeChoices

    var body: some View {
        if state.isPresented {
            choices
                .clipShape(.rect(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.gray) }
                .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                .padding(.trailing, 48)
                .padding(.top, 115)
        }
    }
}

private final class SampleWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@main @MainActor
private struct ThemeSamples {
    static let scale = 2
    let directory: URL
    let version: String
    let build: String
    let commit: String
    let dirty: Bool
    let finishes: [FoilFinish]
    let schemes: [ColorScheme]

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 9 else { throw CocoaError(.fileReadUnknown) }
        let finishes = FoilFinish.allCases.filter { args[7] == "all" || args[7] == $0.id }
        let schemes = [ColorScheme.light, .dark].filter { args[8] == "all" || args[8] == ($0 == .light ? "light" : "dark") }
        guard !finishes.isEmpty, !schemes.isEmpty else { throw CocoaError(.fileReadUnknown) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        try ThemeSamples(directory: URL(fileURLWithPath: args[1], isDirectory: true),
                         version: args[2], build: args[3], commit: args[4], dirty: args[5] == "dirty",
                         finishes: finishes, schemes: schemes)
            .render(scratch: URL(fileURLWithPath: args[6], isDirectory: true))
    }

    func render(scratch: URL) throws {
        guard AppBrand.succinctVersionDisplay == "\(version) (\(AppBrand.shortBuildDisplay(build) ?? build))" else {
            throw SampleError.version
        }
        let defaults = MemoryDefaults(suiteName: "Foil.Sample.\(UUID().uuidString)")!
        AppState.testPreferences = ("Foil.Sample", defaults)
        defer { AppState.testPreferences = nil }
        let history = TranscriptionHistory(storageDirectory: scratch.appendingPathComponent("history"),
                                           isPersistenceEnabled: true)
        history.addSuccess(text: "Previous example.")
        history.addSuccess(text: "My thumbs just filed for early retirement.")
        // Hold visible fixture ages constant even if the machine sleeps between passes.
        let timestampLabel: (TranscriptionRecord) -> String = { _ in "just now" }
        let queue = QueuedPasteQueue { _, _ in .currentAppCommandPosted }
        var artifacts: [[String: Any]] = []
        for scheme in schemes {
            let mode = scheme == .dark ? "dark" : "light"
            let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
            NSApp.appearance = appearance
            // Keep recording feedback from one appearance out of the next.
            let state = AppState(snapshotRoot: scratch, snapshotDefaults: defaults)
            state.accessibilityState = .ready
            state.microphoneState = .ready
            state.apiKeyState = .ready
            state.completeSetupCheck()
            state.theme.finish = .ink
            let overlay = OverlayState()
            let choices = FoilThemeChoices(preference: state.theme, dismiss: overlay.dismiss)
            let settings = FoilShellLayout(selection: .constant(.general), appState: state) {
                GeneralSettingsPane(appState: state, launchAtLogin: .constant(true),
                                    notifications: .constant(false), automaticUpdates: .constant(true),
                                    canCheckForUpdates: true, checkForUpdates: {},
                                    version: AppBrand.succinctVersionDisplay)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
            }
            .frame(width: 940, height: 640)
            .overlay(alignment: .topTrailing) { OffscreenChoices(state: overlay, choices: choices) }
            let menu = MenuBarView(appState: state, queuedPasteQueue: queue, history: history,
                                   timestampLabel: timestampLabel, onStartRecording: {}, onRefreshSetupHealth: {})
            let expanded = MenuBarView(appState: state, queuedPasteQueue: queue, history: history,
                                       timestampLabel: timestampLabel, onStartRecording: {},
                                       onRefreshSetupHealth: {}, showsDetails: true)
            let home = FoilShellLayout(selection: .constant(.home), appState: state) {
                FoilHomeView(appState: state, queuedPasteQueue: queue, history: history,
                             timestampLabel: timestampLabel, onStartRecording: {})
            }
            .frame(width: 940, height: 640)
            let indicator = LiveAudioSignifierView(appState: state)
                .frame(width: 178, height: 74)
            let panel = FloatingStatusView(appState: state)
                .frame(width: 340, height: 96)
            var windows: [NSWindow] = []
            func host<V: View>(_ view: V) -> NSView {
                let root = view.foilAppearance(state.theme, contrast: .standard)
                    .environment(\.displayScale, CGFloat(Self.scale))
                    .environment(\.locale, Locale(identifier: "en_US"))
                let hosting = NSHostingView(rootView: root)
                hosting.appearance = appearance
                hosting.wantsLayer = true
                hosting.layer?.contentsScale = CGFloat(Self.scale)
                hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
                let window = SampleWindow(contentRect: hosting.frame, styleMask: .borderless,
                                          backing: .buffered, defer: true)
                window.appearance = appearance
                window.isReleasedWhenClosed = false
                window.isExcludedFromWindowsMenu = true
                window.isOpaque = false
                window.backgroundColor = .clear
                window.contentView = hosting
                windows.append(window)
                hosting.layoutSubtreeIfNeeded()
                precondition(!window.isVisible)
                return hosting
            }
            let settingsHost = host(settings)
            let panelHost = host(panel)
            let views = [
                ("menu", "MenuBarView", host(menu)),
                ("settings", "FoilShellLayout + GeneralSettingsPane", settingsHost),
                ("settings-open", "GeneralSettingsPane + FoilThemeChoices (offscreen overlay)", settingsHost),
                ("panel", "FloatingStatusView", panelHost),
                ("menu-expanded", "MenuBarView (More options)", host(expanded)),
                ("home", "FoilShellLayout + FoilHomeView", host(home)),
                ("indicator", "LiveAudioSignifierView", host(indicator))
            ]
            var captures: [String: Data] = [:]
            for finish in finishes {
                if finish != state.theme.finish {
                    overlay.isPresented = true
                    choices.choose(finish)
                    guard !overlay.isPresented else { throw SampleError.preference }
                }
                for (name, source, view) in views {
                    if name == "settings-open" { overlay.isPresented = true }
                    let png = try capture(view)
                    if name == "settings-open" {
                        choices.dismiss()
                        guard !overlay.isPresented, state.theme.finish == finish, png != captures["settings"],
                              try capture(settingsHost) == captures["settings"] else {
                            throw SampleError.dismissal
                        }
                        print("PASS: \(mode) \(finish.id) dismissal preserved preference and restored Settings pixels")
                    }
                    if let original = captures[name], png == original {
                        throw SampleError.unchanged("\(mode) \(name)")
                    }
                    captures[name] = png
                    let file = "\(finish.rawValue)-\(mode)-\(name).png"
                    try png.write(to: directory.appendingPathComponent(file), options: .withoutOverwriting)
                    let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
                    artifacts.append([
                        "file": file, "view": name, "sourceView": source, "finish": finish.rawValue,
                        "appearance": mode, "scale": Self.scale,
                        "pixelWidth": Int(view.bounds.width) * Self.scale,
                        "pixelHeight": Int(view.bounds.height) * Self.scale,
                        "byteCount": png.count, "sha256": digest
                    ])
                    print(file, digest)
                }
            }
            guard FoilThemePreference(defaults: defaults).finish == finishes.last else { throw SampleError.preference }
            state.setStatus(.recording)
            state.recordingDuration = 62.5
            let recording = try capture(panelHost)
            choices.choose(state.theme.finish == .ink ? .chrome : .ink)
            guard state.status == .recording, state.recordingDuration == 62.5,
                  try capture(panelHost) != recording else { throw SampleError.unchanged("Recording panel") }
            print("PASS: \(mode) recording panel updated in place at 1:02 without resetting synthetic recording")
            let finish = state.theme.finish
            let before = try capture(panelHost)
            panelHost.appearance = NSAppearance(named: scheme == .dark ? .aqua : .darkAqua)
            let after = try capture(panelHost)
            panelHost.appearance = appearance
            guard before != after, try capture(panelHost) == before,
                  state.status == .recording, state.recordingDuration == 62.5,
                  state.theme.finish == finish else { throw SampleError.unchanged("Panel appearance") }
            print("PASS: \(mode) changed native appearance and back in place, preserving finish and recording")
            for window in windows {
                precondition(!window.isVisible)
                window.contentView = nil
                window.close()
            }
        }
        let receipt: [String: Any] = [
            "schemaVersion": 1, "repository": "usefoil/foil", "commit": commit, "dirty": dirty,
            "version": version, "build": build, "scale": Self.scale, "synthetic": true,
            "contrast": "standard", "configuration": "Debug",
            "rendererBackend": "NSHostingView.cacheDisplay.bitmapImageRep",
            "artifacts": artifacts
        ]
        let json = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try json.write(to: directory.appendingPathComponent("receipt.json"), options: .withoutOverwriting)
    }

    private enum SampleError: Error {
        case unchanged(String), preference, dismissal, version
    }

    private func capture(_ view: NSView) throws -> Data {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard size.width > 0, size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                 pixelsWide: Int(size.width) * Self.scale, pixelsHigh: Int(size.height) * Self.scale,
                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
