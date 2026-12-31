import Foundation
import SwiftUI

enum LiveAudioLevelScale {
    static let visualCompression: Double = 200

    static func visualLevel(for level: Float) -> Float {
        let boundedLevel = min(max(level.isFinite ? level : 0, 0), 1)
        let compressedLevel = log1p(Double(boundedLevel) * visualCompression) / log1p(visualCompression)
        return Float(compressedLevel)
    }
}

/// The native Mac spinner derives its color from the window appearance,
/// which can be the opposite of a metal surface's foreground.
private struct RecordingProgressStyle: ProgressViewStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(reduceMotion ? -90 : turn * 360))
                .frame(width: 13, height: 13)
        }
        .frame(width: 16, height: 16)
    }
}

struct LiveAudioSignifierView: View {
    @Environment(\.foilPalette) private var palette
    @Bindable var appState: AppState

    var body: some View {
        HStack(spacing: 10) {
            phaseIcon
                .foregroundStyle(palette.headerText)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)

            LiveAudioLevelBars(
                levels: displayedLevels,
                phase: phase,
                barCount: 14,
                height: 22,
                tint: palette.headerText
            )
            .frame(width: 96, height: 24)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            FoilSurface(palette: palette)
                .clipShape(Capsule())
        }
        .overlay {
            Capsule(style: .circular)
                .strokeBorder(palette.outline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.20), radius: 14, x: 0, y: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier("liveAudioSignifier.capsule")
    }

    @ViewBuilder
    private var phaseIcon: some View {
        switch phase {
        case .idle:
            Image(systemName: "waveform")
                .font(.system(size: 14, weight: .semibold))
        case .recording:
            Circle()
                .fill(palette.headerTint)
                .frame(width: 8, height: 8)
                .frame(width: 16, height: 16)
                .overlay { Circle().strokeBorder(palette.headerText, lineWidth: 1.5) }
        case .starting, .processing:
            ProgressView()
                .progressViewStyle(RecordingProgressStyle(tint: palette.headerText))
        case .clipboard:
            RecordingStatusBadge(symbol: "clipboard", tone: .warning, size: 20)
        case .unverified:
            Image(systemName: "paperplane")
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
        case .error:
            RecordingStatusBadge(symbol: "exclamationmark.triangle.fill", tone: .warning, size: 20)
        }
    }

    private var displayedLevels: [Float] {
        switch phase {
        case .recording:
            return appState.audioLevelHistory
        case .processing:
            let high: Float = appState.transcribingIconFrame == 0 ? 0.72 : 0.42
            let low: Float = appState.transcribingIconFrame == 0 ? 0.28 : 0.58
            return (0..<14).map { $0.isMultiple(of: 2) ? high : low }
        case .idle, .starting, .success, .unverified, .clipboard, .error:
            return []
        }
    }

    private var phase: LiveAudioSignifierPhase {
        switch appState.status {
        case .idle:
            switch appState.transientResult {
            case .pasted(let delivery): return delivery.isVerified ? .success : .unverified
            case .clipboardFallback: return .clipboard
            case nil: return .idle
            }
        case .startingRecording:
            return .starting
        case .recording:
            return .recording
        case .transcribing:
            return .processing
        case .error:
            return .error
        }
    }

    private var accessibilityLabel: String {
        switch phase {
        case .idle:
            "Ready"
        case .starting:
            appState.statusText
        case .recording:
            "Recording audio level, \(appState.effectiveTranscriptProcessingMode.displayName)"
        case .processing:
            "Processing recording"
        case .success, .unverified, .clipboard:
            appState.recordingResultLabel
        case .error:
            "Recording error"
        }
    }
}

enum LiveAudioSignifierPhase {
    case idle
    case starting
    case recording
    case processing
    case success
    case unverified
    case clipboard
    case error
}

struct LiveAudioLevelBars: View {
    let levels: [Float]
    let phase: LiveAudioSignifierPhase
    let barCount: Int
    let height: CGFloat
    let tint: Color

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: phase == .idle ? 2 : 3)
                    .fill(tint.opacity(opacity(at: index)))
                    .frame(width: phase == .idle ? 4 : 5, height: barHeight(at: index))
                    .animation(.easeOut(duration: 0.12), value: levels)
                    .animation(.easeInOut(duration: 0.2), value: phase)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private func barHeight(at index: Int) -> CGFloat {
        switch phase {
        case .idle, .starting:
            return 4
        case .success, .unverified, .clipboard, .error:
            return index.isMultiple(of: 2) ? 6 : 4
        case .recording, .processing:
            let floor: CGFloat = 5
            return floor + CGFloat(visualLevel(at: index)) * (height - floor)
        }
    }

    private func opacity(at index: Int) -> Double {
        switch phase {
        case .idle, .starting:
            return [0.35, 0.55, 0.35][index % 3]
        case .success, .unverified, .clipboard, .error:
            return index < 5 || index > barCount - 6 ? 0.25 : 0.7
        case .recording, .processing:
            return 0.35 + Double(visualLevel(at: index)) * 0.65
        }
    }

    private func visualLevel(at index: Int) -> Float {
        LiveAudioLevelScale.visualLevel(for: level(at: index))
    }

    private func level(at index: Int) -> Float {
        guard !levels.isEmpty else { return 0 }
        let array = Array(levels.suffix(barCount))
        let offset = max(0, barCount - array.count)
        let levelIndex = index - offset
        guard array.indices.contains(levelIndex) else { return 0 }
        return min(max(array[levelIndex], 0), 1)
    }
}

/// Warning colors are contrast-tested against paper. Keep the backing opaque
/// even on the metal finishes, whose headers can invert the window appearance.
struct RecordingStatusBadge: View {
    @Environment(\.foilPalette) private var palette
    let symbol: String
    let tone: AppState.SessionTone
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(foreground)
            .frame(width: size, height: size)
            .background {
                switch tone {
                case .active, .progress, .success:
                    FoilActionSurface(palette: palette)
                case .neutral:
                    FoilSurface(palette: palette)
                case .warning:
                    palette.paper
                }
            }
            .clipShape(Circle())
            .overlay {
                if tone == .warning || tone == .neutral {
                    Circle().strokeBorder(foreground, lineWidth: 1)
                }
            }
    }

    private var foreground: Color {
        switch tone {
        case .active, .progress, .success: palette.actionText
        case .neutral: palette.headerText
        case .warning: palette.warning
        }
    }
}

struct FloatingStatusView: View {
    @Environment(\.foilPalette) private var palette
    @Bindable var appState: AppState
    var onDismiss: (() -> Void)?

    private let dismissButtonSize: CGFloat = 28

    private var session: AppState.SessionPresentation {
        appState.sessionPresentation(
            hotkeyLabel: hotkeyLabel,
            hasRetryableFailure: false,
            hasLastSuccess: false
        )
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            RecordingStatusBadge(symbol: session.systemImage, tone: session.tone, size: 30)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(session.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                        .accessibilityIdentifier("liveFeedback.title")

                    if let timerText = session.timerText {
                        Text(timerText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.headerSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityIdentifier("liveFeedback.timer")
                    }

                    Spacer(minLength: 8)

                    if isDismissible {
                        dismissButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(session.detail)
                    .font(.caption)
                    .foregroundStyle(palette.headerSecondary)
                    .lineLimit(allowsExpandedMessage ? 2 : 1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("liveFeedback.detail")

                if showsProgress {
                    ProgressView()
                        .progressViewStyle(RecordingProgressStyle(tint: palette.headerText))
                        .accessibilityLabel("Transcribing")
                        .accessibilityIdentifier("liveFeedback.progress")
                }

                if let clipboard = appState.clipboardFeedback {
                    Label(clipboard, systemImage: "clipboard")
                        .font(.caption2)
                        .foregroundStyle(palette.headerSecondary)
                        .lineLimit(allowsExpandedMessage ? 2 : 1)
                        .truncationMode(.tail)
                        .accessibilityIdentifier("liveFeedback.clipboard")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 320, alignment: .leading)
        .foregroundStyle(palette.headerText)
        .background {
            FoilSurface(palette: palette)
                .clipShape(.rect(cornerRadius: 12))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(palette.outline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("liveFeedback.hud")
    }

    private var dismissButton: some View {
        Button {
            onDismiss?()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: dismissButtonSize, height: dismissButtonSize)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.headerSecondary)
        .accessibilityLabel("Dismiss live feedback")
        .accessibilityIdentifier("liveFeedback.dismissButton")
        .accessibilitySortPriority(1)
        .keyboardShortcut(.cancelAction)
        .help("Dismiss live feedback")
    }

    private var showsProgress: Bool {
        switch appState.status {
        case .transcribing:
            true
        default:
            false
        }
    }

    private var isDismissible: Bool {
        switch appState.status {
        case .idle, .error:
            true
        case .startingRecording, .recording, .transcribing:
            false
        }
    }

    private var allowsExpandedMessage: Bool {
        switch session.tone {
        case .warning:
            true
        case .neutral, .active, .progress, .success:
            false
        }
    }

    private var hotkeyLabel: String {
        switch appState.hotkeyChoice {
        case .rightCommand:
            "Right Command"
        case .rightOption:
            "Right Option"
        case .globeFn:
            "Globe/Fn"
        case .custom:
            appState.customHotkeyLabel.isEmpty ? "Custom" : appState.customHotkeyLabel
        }
    }
}
