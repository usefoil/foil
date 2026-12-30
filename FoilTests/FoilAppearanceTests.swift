import AppKit
import Observation
import SwiftUI
import XCTest
@testable import Foil

/// Intercept both reads and writes so even malformed fixture values stay in memory.
private final class ThemeTestDefaults: UserDefaults {
    var values: [String: Any] = [:]
    private(set) var writes: [String] = []

    override func object(forKey key: String) -> Any? { values[key] }

    override func set(_ value: Any?, forKey key: String) {
        writes.append(key)
        values[key] = value
    }
}

@MainActor
final class FoilAppearanceTests: XCTestCase {
    private func makeDefaults() throws -> ThemeTestDefaults {
        try XCTUnwrap(ThemeTestDefaults(suiteName: "FoilAppearanceTests.\(UUID().uuidString)"))
    }

    func testFinishIdentifiersAndDisplayOrder() {
        XCTAssertEqual(FoilFinish.allCases.map(\.id), ["ink", "brushed", "folded", "chrome", "system"])
        XCTAssertEqual(FoilFinish.allCases.map(\.name), ["Ink", "Brushed Aluminum", "Folded Foil", "Black Chrome", "System"])
    }

    func testMissingLegacyAndMalformedValuesFallBackWithoutWriting() throws {
        let invalid: [Any?] = [nil, "Studio", "studio", "", "unknown", 7, true, Data([0xff]), ["ink"]]
        for value in invalid {
            let store = try makeDefaults()
            store.values[FoilThemePreference.key] = value
            let preference = FoilThemePreference(defaults: store)
            XCTAssertEqual(preference.finish, .ink, "Stored value: \(String(describing: value))")
            XCTAssertTrue(store.writes.isEmpty)
        }
    }

    func testDismissalPreservesSelectionAndChoicePersistsBeforeClosing() throws {
        let store = try makeDefaults()
        let key = FoilThemePreference.key
        store.values[key] = "brushed"
        let preference = FoilThemePreference(defaults: store)
        var valuesAtDismissal: [String] = []
        let choices = FoilThemeChoices(preference: preference) {
            valuesAtDismissal.append(store.values[key] as? String ?? "missing")
        }

        choices.dismiss()
        XCTAssertEqual(valuesAtDismissal, ["brushed"])
        XCTAssertEqual(preference.finish, .brushed)
        XCTAssertTrue(store.writes.isEmpty)

        choices.choose(.ink)
        XCTAssertEqual(valuesAtDismissal, ["brushed", "ink"])
        XCTAssertEqual(preference.finish, .ink)
        XCTAssertEqual(store.writes, [key])
        XCTAssertEqual(FoilThemePreference(defaults: store).finish, .ink)
    }

    func testAllChoicesRoundTripInIndependentPreferenceStores() throws {
        let production = try makeDefaults()
        let development = try makeDefaults()
        development.values[FoilThemePreference.key] = "brushed"
        let preference = FoilThemePreference(defaults: production)
        let choices = FoilThemeChoices(preference: preference, dismiss: {})
        for finish in FoilFinish.allCases {
            choices.choose(finish)
            XCTAssertEqual(production.values[FoilThemePreference.key] as? String, finish.rawValue)
            XCTAssertEqual(FoilThemePreference(defaults: production).finish, finish)
            XCTAssertEqual(FoilThemePreference(defaults: development).finish, .brushed)
        }
        XCTAssertTrue(development.writes.isEmpty)
    }

    #if DEBUG
    func testSelectionNotifiesObserversWithoutResettingRecordingState() throws {
        let store = try makeDefaults()
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let state = AppState(snapshotRoot: root, snapshotDefaults: store)
        let preference = state.theme
        state.setStatus(.recording)
        let start = Date(timeIntervalSinceReferenceDate: 1234)
        state.recordingStartTime = start
        state.recordingDuration = 62.5
        state.capturedTargetName = "Example Editor"

        let changed = expectation(description: "Views observing the shared finish are invalidated")
        withObservationTracking {
            _ = state.theme.finish
        } onChange: {
            changed.fulfill()
        }
        FoilThemeChoices(preference: preference, dismiss: {}).choose(.brushed)
        wait(for: [changed], timeout: 1)

        XCTAssertTrue(state.theme === preference)
        XCTAssertEqual(state.theme.finish, .brushed)
        XCTAssertEqual(state.status, .recording)
        XCTAssertEqual(state.recordingStartTime, start)
        XCTAssertEqual(state.recordingDuration, 62.5)
        XCTAssertEqual(state.formattedRecordingDuration, "1:02")
        XCTAssertEqual(state.capturedTargetName, "Example Editor")
        XCTAssertEqual(store.writes, [FoilThemePreference.key])
        XCTAssertEqual(AppState(snapshotRoot: root, snapshotDefaults: store).theme.finish, .brushed)
    }
    #endif

    func testTextContrastAcrossFinishesAppearancesAndAccessibilitySettings() {
        for finish in FoilFinish.allCases {
            for scheme in [ColorScheme.light, .dark] {
                for contrast in [ColorSchemeContrast.standard, .increased] {
                    let palette = FoilPalette(finish: finish, scheme: scheme, contrast: contrast)
                    let context = "\(finish.id) \(scheme) \(contrast)"
                    XCTAssertEqual(palette.flat, finish == .ink || finish == .system || contrast == .increased, context)
                    if palette.flat {
                        XCTAssertEqual(palette.surfaceColors, [palette.paper], context)
                        XCTAssertEqual(palette.grainOpacity, 0, context)
                        XCTAssertEqual(palette.actionColors, [palette.actionFill], context)
                    } else {
                        XCTAssertGreaterThan(palette.surfaceColors.count, 1, context)
                    }
                    if contrast == .increased {
                        XCTAssertEqual(palette.secondary, palette.text, context)
                        XCTAssertEqual(palette.headerSecondary, palette.headerText, context)
                    }
                    for background in [palette.paper, palette.subtle] {
                        checkContrast(palette.text, on: background, scheme: scheme, context: context)
                        checkContrast(palette.secondary, on: background, scheme: scheme, context: context)
                        checkContrast(palette.success, on: background, scheme: scheme, context: context)
                        checkContrast(palette.warning, on: background, scheme: scheme, context: context)
                    }
                    checkContrast(palette.actionText, on: palette.actionFill, scheme: scheme, context: context)
                    for stop in palette.actionColors {
                        checkContrast(palette.actionText, on: stop, scheme: scheme, context: context)
                    }
                    if finish == .folded || palette.flat {
                        checkContrast(palette.headerText, on: palette.subtle, scheme: scheme, context: context)
                        checkContrast(palette.headerSecondary, on: palette.subtle, scheme: scheme, context: context)
                    }
                    for (index, stop) in palette.surfaceColors.enumerated() {
                        // FoilSurface overlays black grain. Check bare and fully covered pixels.
                        for opacity in Set([0, palette.grainOpacity]) {
                            let location = "\(context) stop \(index) grain \(opacity)"
                            checkContrast(palette.headerText, on: stop, grain: opacity, scheme: scheme, context: location)
                            checkContrast(palette.headerSecondary, on: stop, grain: opacity, scheme: scheme, context: location)
                        }
                    }
                }
            }
        }
    }

    func testDistinctMetalSurfacesAdaptWithoutChangingStoredFinish() throws {
        let store = try makeDefaults()
        let preference = FoilThemePreference(defaults: store)
        var lightSurfaces = Set<[Color]>()
        var darkSurfaces = Set<[Color]>()
        for finish in FoilFinish.allCases {
            preference.finish = finish
            let writes = store.writes
            let light = FoilPalette(finish: preference.finish, scheme: .light, contrast: .standard)
            let dark = FoilPalette(finish: preference.finish, scheme: .dark, contrast: .standard)
            if finish == .system {
                var darkEnvironment = EnvironmentValues()
                darkEnvironment.colorScheme = .dark
                var lightEnvironment = EnvironmentValues()
                lightEnvironment.colorScheme = .light
                XCTAssertNotEqual(light.paper.resolve(in: lightEnvironment), dark.paper.resolve(in: darkEnvironment))
            } else {
                XCTAssertNotEqual(light.surfaceColors, dark.surfaceColors)
                XCTAssertEqual(light.text, dark.paper)
                XCTAssertEqual(dark.text, light.paper)
            }
            XCTAssertTrue(lightSurfaces.insert(light.surfaceColors).inserted)
            XCTAssertTrue(darkSurfaces.insert(dark.surfaceColors).inserted)
            XCTAssertEqual(preference.finish, finish)
            XCTAssertEqual(store.writes, writes)
        }
    }

    func testSystemFollowsNativeWindowLabelsAccentsAndSelection() {
        for scheme in [ColorScheme.light, .dark] {
            let palette = FoilPalette(finish: .system, scheme: scheme, contrast: .standard)
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let inset: NSColor
            if #available(macOS 26, *) {
                inset = .underPageBackgroundColor
            } else {
                inset = .controlBackgroundColor
            }
            let expected: [(Color, NSColor)] = [
                (palette.paper, .windowBackgroundColor), (palette.text, .labelColor),
                (palette.controlTint, .controlAccentColor), (palette.headerTint, .controlAccentColor),
                (palette.subtle, inset), (palette.divider, .separatorColor),
                (palette.actionFill, .selectedContentBackgroundColor)
            ]
            for (actual, native) in expected {
                XCTAssertEqual(actual.resolve(in: environment), Color(nsColor: native).resolve(in: environment))
            }
        }
    }

    func testSystemSelectionStaysReadableWithLightAndDarkAccents() {
        for fill in [Color.yellow, .orange, .purple, .gray, .black, .white, Color(white: 0.46)] {
            let text = FoilPalette.selectionText(on: fill.resolve(in: EnvironmentValues()))
            checkContrast(Color(nsColor: text), on: fill, scheme: .light, context: "Accent \(fill)")
        }
    }

    private func checkContrast(_ foreground: Color, on background: Color, grain: Double = 0,
                               scheme: ColorScheme, context: String) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let fg = foreground.resolve(in: environment)
        let bg = background.resolve(in: environment)
        XCTAssertEqual(bg.opacity, 1, context)
        let alpha = Double(fg.opacity)
        // AppKit labels are translucent. Include the underlying surface and any grain.
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        func luminance(_ opacity: Double) -> Double {
            func channel(_ front: Float, _ back: Float) -> Double {
                linear(Double(front) * opacity + Double(back) * (1 - grain) * (1 - opacity))
            }
            return 0.2126 * channel(fg.red, bg.red)
                + 0.7152 * channel(fg.green, bg.green)
                + 0.0722 * channel(fg.blue, bg.blue)
        }
        let text = luminance(alpha)
        let surface = luminance(0)
        let ratio = (max(text, surface) + 0.05) / (min(text, surface) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(context), foreground \(foreground)")
    }
}
