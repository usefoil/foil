import SwiftUI

/// A finish is independent of the display's appearance and contrast setting.
struct FoilPalette: Equatable {
    let finish: FoilFinish
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast

    private var dark: Bool { scheme == .dark }
    private var system: Bool { finish == .system }
    var flat: Bool { contrast == .increased || finish == .ink || system }

    var paper: Color { system ? Color(nsColor: .windowBackgroundColor) : (dark ? Self.ink : .white) }
    var text: Color { system ? Color(nsColor: .labelColor) : (dark ? .white : Self.ink) }
    var secondary: Color {
        if contrast == .increased { return text }
        // secondaryLabelColor is too faint for captions on a light sidebar.
        return system ? text.opacity(0.78) : Color(foilRGB: dark ? 0xBFBFC3 : 0x535358)
    }
    var subtle: Color {
        guard system else { return Color(foilRGB: dark ? 0x161618 : 0xF6F6F8) }
        // Before Tahoe the under-page color is translucent gray, unsuitable behind labels.
        if #available(macOS 26, *) { return Color(nsColor: .underPageBackgroundColor) }
        return Color(nsColor: .controlBackgroundColor)
    }
    var divider: Color {
        if contrast == .increased { return text }
        return system ? Color(nsColor: .separatorColor) : Color(foilRGB: dark ? 0x434348 : 0xD3D3D5)
    }
    var outline: Color {
        if contrast == .increased { return text }
        return system ? Color(nsColor: .tertiaryLabelColor) : Color(foilRGB: dark ? 0x77777D : 0x98989E)
    }
    var controlTint: Color { system ? Color(nsColor: .controlAccentColor) : text }
    var headerTint: Color { system ? controlTint : headerText }

    private static let ink = Color(foilRGB: 0x0A0A0B)
    private var darkHeader: Bool {
        if flat { return dark }
        return finish == .chrome || (finish == .folded && dark)
    }

    var headerText: Color { flat ? text : (darkHeader ? .white : Self.ink) }
    var headerSecondary: Color {
        if flat { return secondary }
        return darkHeader ? Color(foilRGB: 0xEEEEF0) : Color(foilRGB: 0x202023)
    }
    var success: Color { contrast == .increased ? text : Color(foilRGB: dark ? 0x8ADBB8 : 0x125632) }
    var warning: Color { contrast == .increased ? text : Color(foilRGB: dark ? 0xFFB99F : 0x952B1D) }
    var actionFill: Color {
        if system { return Color(nsColor: .selectedContentBackgroundColor) }
        return !flat && finish == .folded ? .white : headerText
    }
    var actionText: Color {
        if system { return Self.systemActionText }
        return darkHeader || (!flat && finish == .folded) ? Self.ink : .white
    }

    // Resolve the foreground alongside AppKit's live selection color, including
    // bright accents like yellow. The two contrast ratios meet at ~0.179.
    private static let systemActionText = Color(nsColor: NSColor(name: nil) { appearance in
        var environment = EnvironmentValues()
        environment.colorScheme = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        let fill = Color(nsColor: .selectedContentBackgroundColor).resolve(in: environment)
        return selectionText(on: fill)
    })

    static func selectionText(on fill: Color.Resolved) -> NSColor {
        let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
        return luminance > 0.179 ? .black : .white
    }

    var actionColors: [Color] {
        guard !flat else { return [actionFill] }
        switch finish {
        case .ink, .system: return [actionFill]
        case .brushed: return [0x2C2C32, 0x080809].map(Color.init(foilRGB:))
        case .folded: return Self.pearl
        case .chrome:
            return [0xFFFFFF, 0xD9DADE, 0xA5A6AE, 0xE7E8EB, 0xFCFCFC, 0xB5B6BB].map(Color.init(foilRGB:))
        }
    }

    private static let pearl: [Color] = [
        0xEDEEF0, 0xBCBEC4, 0xE0E0E1, 0xF5F5F7, 0xBCBEC4, 0xF7F7FA,
        0xD2D2D9, 0xF5F6FA, 0xFAFAFA, 0xE1E1E6, 0xB8BAC0, 0xEDEEF0
    ].map(Color.init(foilRGB:))

    // The sheen runs across the metal. Vertical grain variation stays within
    // the contrast bounds checked at both ends of each gradient segment.
    var surfaceColors: [Color] {
        guard !flat else { return [paper] }
        let stops: [UInt32]
        switch finish {
        case .ink, .system: return [paper]
        case .brushed:
            stops = dark
                ? [0xA2A4A9, 0xDADCDF, 0xB6B8BD, 0xECECEF, 0xA6A8AE]
                : [0xC4C5CA, 0xF6F6F8, 0xD6D7DB, 0xFCFCFD, 0xC2C4C9]
        case .folded:
            if !dark { return Self.pearl }
            stops = [
                0x111217, 0x43444A, 0x121215, 0x08090A, 0x42434B, 0x16171C,
                0x35363A, 0x0E0F13, 0x030406, 0x24252B, 0x4B4C52, 0x111217
            ]
        case .chrome:
            stops = dark ? [0x27272B, 0x101013, 0x050506] : [0x34343B, 0x18181B, 0x080809]
        }
        return stops.map(Color.init(foilRGB:))
    }

    var grainOpacity: Double { finish == .brushed && !flat ? 0.07 : 0 }
}

private extension Color {
    init(foilRGB value: UInt32) {
        self.init(.sRGB, red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }
}

private enum FoilPaletteKey: EnvironmentKey {
    static let defaultValue = FoilPalette(finish: .ink, scheme: .light, contrast: .standard)
}

extension EnvironmentValues {
    var foilPalette: FoilPalette {
        get { self[FoilPaletteKey.self] }
        set { self[FoilPaletteKey.self] = newValue }
    }
}

private struct FoilAppearance: ViewModifier {
    let preference: FoilThemePreference
    let contrastOverride: ColorSchemeContrast?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let palette = FoilPalette(finish: preference.finish, scheme: scheme, contrast: contrastOverride ?? contrast)
        content.environment(\.foilPalette, palette)
    }
}

extension View {
    func foilAppearance(_ preference: FoilThemePreference, contrast: ColorSchemeContrast? = nil) -> some View {
        modifier(FoilAppearance(preference: preference, contrastOverride: contrast))
    }
}
