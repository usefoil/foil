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
        XCTAssertEqual(FoilFinish.allCases.map(\.id), ["ink", "brushed", "folded", "chrome"])
        XCTAssertEqual(FoilFinish.allCases.map(\.name), ["Ink", "Brushed Aluminum", "Folded Foil", "Black Chrome"])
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

    func testTextContrastAcrossFinishesAppearancesAndAccessibilitySettings() throws {
        for finish in FoilFinish.allCases {
            for scheme in [ColorScheme.light, .dark] {
                for contrast in [ColorSchemeContrast.standard, .increased] {
                    let palette = FoilPalette(finish: finish, scheme: scheme, contrast: contrast)
                    let context = "\(finish.id) \(scheme) \(contrast)"
                    XCTAssertEqual(palette.flat, finish == .ink || contrast == .increased, context)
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
                        try checkContrast(palette.text, on: background, context: context)
                        try checkContrast(palette.secondary, on: background, context: context)
                        try checkContrast(palette.success, on: background, context: context)
                        try checkContrast(palette.warning, on: background, context: context)
                    }
                    try checkContrast(palette.actionText, on: palette.actionFill, context: context)
                    for stop in palette.actionColors {
                        try checkContrast(palette.actionText, on: stop, context: context)
                    }
                    if finish == .folded || palette.flat {
                        try checkContrast(palette.headerText, on: palette.subtle, context: context)
                        try checkContrast(palette.headerSecondary, on: palette.subtle, context: context)
                    }
                    for (index, stop) in palette.surfaceColors.enumerated() {
                        // FoilSurface overlays black grain. Check bare and fully covered pixels.
                        for opacity in Set([0, palette.grainOpacity]) {
                            let location = "\(context) stop \(index) grain \(opacity)"
                            try checkContrast(palette.headerText, on: stop, grain: opacity, context: location)
                            try checkContrast(palette.headerSecondary, on: stop, grain: opacity, context: location)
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
            XCTAssertNotEqual(light.surfaceColors, dark.surfaceColors)
            XCTAssertEqual(light.text, dark.paper)
            XCTAssertEqual(dark.text, light.paper)
            XCTAssertTrue(lightSurfaces.insert(light.surfaceColors).inserted)
            XCTAssertTrue(darkSurfaces.insert(dark.surfaceColors).inserted)
            XCTAssertEqual(preference.finish, finish)
            XCTAssertEqual(store.writes, writes)
        }
    }

    private func checkContrast(_ foreground: Color, on background: Color, grain: Double = 0, context: String) throws {
        let text = try luminance(foreground)
        let surface = try luminance(background, grain: grain)
        let ratio = (max(text, surface) + 0.05) / (min(text, surface) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(context), foreground \(foreground)")
    }

    private func luminance(_ color: Color, grain: Double = 0) throws -> Double {
        let rgb = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
        func linear(_ value: CGFloat) -> Double {
            let channel = Double(value) * (1 - grain)
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
    }
}
