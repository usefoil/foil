import AppKit
import SwiftUI

enum FoilTheme {
    // Resolve against the drawing appearance so existing windows follow macOS changes.
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }

    static let deepTeal = adaptive(0x104346, 0xA0E5D5)
    static let midTeal = adaptive(0x1E5E66, 0x8DCCBF)
    static let selection = adaptive(0xD0E4DC, 0x284D46)
    static let statusSuccess = adaptive(0x085733, 0x88D8AD)
    static let statusWarning = adaptive(0xAB291F, 0xFFA99E)
    static let windowBackground = adaptive(0xFCFCF9, 0x202625)
    static let sidebarBackground = adaptive(0xEDF1EC, 0x1A201F)
    static let panelBackground = adaptive(0xFFFFFF, 0x2C3432)
    static let separator = adaptive(0xDFE5DF, 0x394340)

    // The Studio header has the same high-contrast palette in both appearances.
    static let studio = Color(red: 0.043, green: 0.255, blue: 0.267)
    static let warmYellow = Color(red: 1, green: 0.765, blue: 0.306)
}

/// The small template uses fewer, wider slots than the full-color app icon.
/// The cylinder opening and audio bars are holes, including on tinted menu bars.
enum FoilMenuMark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 23, height: 18), flipped: false) { _ in
            let path = NSBezierPath()
            path.windingRule = .evenOdd
            path.move(to: NSPoint(x: 3, y: 1))
            path.line(to: NSPoint(x: 20, y: 1))
            path.curve(to: NSPoint(x: 20, y: 17),
                       controlPoint1: NSPoint(x: 23.65, y: 1), controlPoint2: NSPoint(x: 23.65, y: 17))
            path.line(to: NSPoint(x: 3, y: 17))
            path.curve(to: NSPoint(x: 3, y: 1),
                       controlPoint1: NSPoint(x: -0.65, y: 17), controlPoint2: NSPoint(x: -0.65, y: 1))
            path.close()
            path.appendOval(in: NSRect(x: 1.6, y: 2.4, width: 2.8, height: 13.2))
            let heights: [CGFloat] = [3.5, 7.5, 10.5, 7.5, 13.5, 8.5, 3.5]
            for (index, height) in heights.enumerated() {
                let slot = NSRect(x: 6 + CGFloat(index) * 2.25, y: 9 - height / 2, width: 1.5, height: height)
                path.appendRoundedRect(slot, xRadius: 0.75, yRadius: 0.75)
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

struct StudioShortcut: View {
    var appState: AppState
    var compact = false
    @Environment(\.foilPalette) private var palette

    var body: some View {
        if appState.hasUnsetRecordingShortcut {
            Text("No shortcut set")
        } else {
            shortcut
        }
    }

    private var shortcut: some View {
        let hold = appState.recordingMode == .hold
        return HStack(spacing: 5) {
            Text(hold ? "Hold" : "Press").fixedSize()
            Text(key)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .fontWeight(.semibold)
                .foregroundStyle(compact ? palette.headerText : FoilTheme.studio)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(compact ? Color.clear : FoilTheme.warmYellow, in: .rect(cornerRadius: 6))
                .overlay {
                    if compact {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(palette.headerSecondary)
                    }
                }
            Text("to talk")
                .fixedSize()
        }
        .font(compact ? .body.weight(.medium) : .title3.weight(.semibold))
        .foregroundStyle(compact ? palette.headerText : Color.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(hold ? "Hold" : "Press") \(appState.hotkeyDisplayName) to talk")
    }

    private var key: String {
        switch appState.hotkeyChoice {
        case .rightCommand: "Right ⌘"
        case .rightOption: "Right ⌥"
        case .globeFn, .custom: appState.hotkeyDisplayName
        }
    }
}

struct StudioBanner<Title: View, Illustration: View>: View {
    var detail: String
    @ViewBuilder var title: () -> Title
    @ViewBuilder var illustration: () -> Illustration

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                title().font(.title3.weight(.semibold))
                Text(detail)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            illustration().accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .foregroundStyle(.white)
        .background(FoilTheme.studio, in: .rect(cornerRadius: 14))
    }
}
