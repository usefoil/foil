import SwiftUI

/// A finish is independent of the display's appearance and contrast setting.
struct FoilPalette: Equatable {
    let finish: FoilFinish
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast

    private var dark: Bool { scheme == .dark }
    var flat: Bool { contrast == .increased || finish == .ink }
    var paper: Color { dark ? Self.ink : .white }
    var text: Color { dark ? .white : Self.ink }
    var secondary: Color { contrast == .increased ? text : Color(foilRGB: dark ? 0xBFBFC3 : 0x535358) }
    var subtle: Color { Color(foilRGB: dark ? 0x161618 : 0xF6F6F8) }
    var divider: Color { contrast == .increased ? text : Color(foilRGB: dark ? 0x434348 : 0xD3D3D5) }
    var outline: Color { contrast == .increased ? text : Color(foilRGB: dark ? 0x77777D : 0x98989E) }

    private static let ink = Color(foilRGB: 0x0A0A0B)
    private var darkHeader: Bool {
        if flat { return dark }
        return finish == .chrome || (finish == .folded && dark)
    }

    var headerText: Color { darkHeader ? .white : Self.ink }
    var headerSecondary: Color {
        if flat { return secondary }
        return darkHeader ? Color(foilRGB: 0xEEEEF0) : Color(foilRGB: 0x202023)
    }
    var actionFill: Color { headerText }
    var actionText: Color { darkHeader ? Self.ink : .white }

    // The sheen runs across the metal. Vertical grain variation stays within
    // the contrast bounds checked at both ends of each gradient segment.
    var surfaceColors: [Color] {
        guard !flat else { return [paper] }
        let stops: [UInt32]
        switch finish {
        case .ink: return [paper]
        case .brushed:
            stops = dark
                ? [0xA2A4A9, 0xDADCDF, 0xB6B8BD, 0xECECEF, 0xA6A8AE]
                : [0xC4C5CA, 0xF6F6F8, 0xD6D7DB, 0xFCFCFD, 0xC2C4C9]
        case .folded:
            stops = dark ? [0x17171A, 0x45464F, 0x111114] : [0xCDCED4, 0xFBFBFD, 0xC9CAD0]
        case .chrome:
            stops = [0x0A0A0B, 0x303036, 0x080809]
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
