import AppKit
import SwiftUI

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
                .foregroundStyle(compact ? palette.headerText : palette.actionText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background {
                    if !compact {
                        FoilActionSurface(palette: palette).clipShape(.rect(cornerRadius: 6))
                    }
                }
                .overlay {
                    if compact {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(palette.headerSecondary)
                    }
                }
            Text("to talk")
                .fixedSize()
        }
        .font(compact ? .body.weight(.medium) : .title3.weight(.semibold))
        .foregroundStyle(palette.headerText)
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
    @Environment(\.foilPalette) private var palette
    var detail: String
    @ViewBuilder var title: () -> Title
    @ViewBuilder var illustration: () -> Illustration

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                title().font(.title3.weight(.semibold))
                Text(detail)
                    .foregroundStyle(palette.headerSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            illustration().accessibilityHidden(true)
        }
        .foilSectionHeader(palette)
    }
}

extension View {
    func foilSectionHeader(_ palette: FoilPalette) -> some View {
        foregroundStyle(palette.headerText)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { FoilSurface(palette: palette).clipShape(.rect(cornerRadius: 14)) }
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(palette.outline).allowsHitTesting(false)
            }
    }
}

struct FoilPrimaryButtonStyle: ButtonStyle {
    @Environment(\.foilPalette) private var palette
    @Environment(\.isEnabled) private var enabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: palette.finish == .folded ? 10 : (prominent ? 18 : 14), style: .circular)
        configuration.label
            .fontWeight(prominent ? .bold : .semibold)
            .foregroundStyle(enabled ? palette.actionText : palette.secondary)
            .padding(.horizontal, prominent ? 14 : 11)
            .padding(.vertical, prominent ? 8 : 6)
            .frame(minWidth: prominent ? 100 : nil, minHeight: prominent ? 37 : 28)
            .background {
                if enabled {
                    FoilActionSurface(palette: palette)
                } else {
                    palette.subtle
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(palette.outline, lineWidth: palette.flat && enabled ? 0 : 1) }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct AppVersionFooter: View {
    @Environment(\.foilPalette) private var palette
    let accessibilityIdentifier: String

    var body: some View {
        Text(AppBrand.versionDisplay)
            .font(.caption2)
            .foregroundStyle(palette.secondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityIdentifier(accessibilityIdentifier)
    }
}
