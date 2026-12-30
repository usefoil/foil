import SwiftUI

enum FoilAppSection: String, Hashable, CaseIterable {
    case home
    case insights
    case history
    case general
    case agentAccess
    case recording
    case transcription
    case iphone
    case cleanup
    case paste
    case storage
    case whatsNew
    case experimental

    var title: String {
        switch self {
        case .home: "Home"
        case .insights: "Insights"
        case .history: "History"
        case .agentAccess: "Agent Access"
        case .general: "General"
        case .recording: "Recording"
        case .transcription: "Transcription"
        case .iphone: "iPhone Dictation"
        case .cleanup: "Cleanup"
        case .paste: "Paste"
        case .storage: "Storage"
        case .whatsNew: "What's New"
        case .experimental: "Experimental"
        }
    }

    var systemImage: String? {
        switch self {
        case .home: "house"
        case .insights: "chart.bar.xaxis"
        case .history: "clock"
        case .agentAccess: nil
        case .general: "gearshape"
        case .recording: "mic"
        case .transcription: "waveform"
        case .iphone: "iphone"
        case .cleanup: "wand.and.stars"
        case .paste: "text.cursor"
        case .storage: "lock"
        case .whatsNew: "sparkles"
        case .experimental: "testtube.2"
        }
    }

    @ViewBuilder
    var icon: some View {
        if self == .agentAccess {
            AgentAccessRobotIcon()
        } else if let systemImage {
            Image(systemName: systemImage)
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .home: "appShell.nav.home"
        case .insights: "appShell.nav.insights"
        case .history: "appShell.nav.history"
        case .agentAccess: "appShell.nav.settings.agentAccess"
        case .general: "appShell.nav.settings.general"
        case .recording: "appShell.nav.settings.recording"
        case .transcription: "appShell.nav.settings.transcription"
        case .iphone: "appShell.nav.settings.iphone"
        case .cleanup: "appShell.nav.settings.cleanup"
        case .paste: "appShell.nav.settings.paste"
        case .storage: "appShell.nav.settings.storage"
        case .whatsNew: "appShell.nav.settings.whatsNew"
        case .experimental: "appShell.nav.settings.experimental"
        }
    }

    static let workspace: [FoilAppSection] = [.home, .history, .insights]
    static let dictation: [FoilAppSection] = [.recording, .transcription, .cleanup, .paste]
    static let connections: [FoilAppSection] = [.iphone, .agentAccess]
    static let app: [FoilAppSection] = [.general, .storage, .experimental, .whatsNew]

    private static let pendingSelectionKey = "FoilAppShell.pendingSelection"
    static let selectionRequestedNotification = Notification.Name("FoilAppShell.selectionRequested")

    static func request(_ section: FoilAppSection) {
        UserDefaults.standard.set(section.rawValue, forKey: pendingSelectionKey)
        NotificationCenter.default.post(
            name: selectionRequestedNotification,
            object: nil,
            userInfo: ["section": section.rawValue]
        )
    }

    static func takePendingRequest() -> FoilAppSection? {
        let defaults = UserDefaults.standard
        guard let rawValue = defaults.string(forKey: pendingSelectionKey) else {
            return nil
        }
        defaults.removeObject(forKey: pendingSelectionKey)
        return FoilAppSection(rawValue: rawValue)
    }
}

struct AgentAccessRobotIcon: View {
    var body: some View {
        RobotOutline()
            .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            .frame(width: 15, height: 15)
            .accessibilityHidden(true)
    }
}

private struct RobotOutline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(
            in: CGRect(x: 5, y: 6, width: 22, height: 20),
            cornerSize: CGSize(width: 2.5, height: 2.5)
        )
        path.move(to: CGPoint(x: 16, y: 6))
        path.addLine(to: CGPoint(x: 16, y: 2.5))
        path.addEllipse(in: CGRect(x: 15, y: 1, width: 2, height: 2))
        path.move(to: CGPoint(x: 5, y: 14))
        path.addLines([CGPoint(x: 2, y: 14), CGPoint(x: 2, y: 19), CGPoint(x: 5, y: 19)])
        path.move(to: CGPoint(x: 27, y: 14))
        path.addLines([CGPoint(x: 30, y: 14), CGPoint(x: 30, y: 19), CGPoint(x: 27, y: 19)])
        path.move(to: CGPoint(x: 11, y: 15))
        path.addLine(to: CGPoint(x: 13, y: 15))
        path.move(to: CGPoint(x: 19, y: 15))
        path.addLine(to: CGPoint(x: 21, y: 15))
        path.move(to: CGPoint(x: 12, y: 21))
        path.addLine(to: CGPoint(x: 20, y: 21))
        return path.applying(CGAffineTransform(
            a: rect.width / 32,
            b: 0,
            c: 0,
            d: rect.height / 32,
            tx: rect.minX,
            ty: rect.minY
        ))
    }
}

struct FoilSidebarView: View {
    @Environment(\.foilPalette) private var palette
    @Binding var selection: FoilAppSection
    var appState: AppState

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    brandHeader
                    sidebarGroup(sections: FoilAppSection.workspace)
                    sidebarGroup(title: "Dictation", sections: FoilAppSection.dictation)
                    sidebarGroup(title: "Connections", sections: FoilAppSection.connections)
                    sidebarGroup(title: "App", sections: FoilAppSection.app)
                }
                .padding(12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selection, initial: true) { _, section in
                proxy.scrollTo(section)
            }
        }
        .frame(width: 204)
        .background { FoilSurface(palette: palette, sidebar: true) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("appShell.sidebar")
    }

    private var brandHeader: some View {
        HStack(spacing: 8) {
            Image(nsImage: FoilMenuMark.image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 24)
                .accessibilityHidden(true)
            Text(AppBrand.name)
                .font(.title2.bold())
        }
        .foregroundStyle(palette.headerText)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
    }

    private func sidebarGroup(title: String? = nil, sections: [FoilAppSection]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.headerSecondary)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 3)
            }

            ForEach(sections, id: \.self) { section in
                sidebarButton(section).id(section)
            }
        }
    }

    private func sidebarButton(_ section: FoilAppSection) -> some View {
        Button {
            selection = section
        } label: {
            HStack(spacing: 6) {
                Label { Text(section.title) } icon: { section.icon.frame(width: 17) }
                    .font(.body.weight(selection == section ? .semibold : .regular))
                Spacer(minLength: 0)
                if section == .agentAccess {
                    agentAccessSidebarIndicators
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .foregroundStyle(selection == section ? palette.actionText : palette.headerText)
            .background {
                if selection == section {
                    FoilActionSurface(palette: palette)
                        .clipShape(.rect(cornerRadius: 7))
                        .overlay {
                            if palette.finish == .folded && !palette.flat {
                                RoundedRectangle(cornerRadius: 7).strokeBorder(palette.headerText)
                            }
                        }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(section.accessibilityIdentifier)
        .accessibilityValue(sidebarAccessibilityValue(for: section))
    }

    @ViewBuilder
    private var agentAccessSidebarIndicators: some View {
        if appState.agentAccessPendingApprovalCount > 0 {
            Text("\(appState.agentAccessPendingApprovalCount)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(selection == .agentAccess ? palette.actionFill : palette.actionText)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(selection == .agentAccess ? palette.actionText : palette.actionFill, in: Capsule())
                .accessibilityHidden(true)
        }

        switch appState.agentAccessPresentationState {
        case .off:
            EmptyView()
        case .starting:
            ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
        case .running:
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .accessibilityHidden(true)
        case .error:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .accessibilityHidden(true)
        }
    }

    private func sidebarAccessibilityValue(for section: FoilAppSection) -> String {
        var parts: [String] = []
        if selection == section { parts.append("Selected") }
        if section == .agentAccess {
            parts.append("Service \(appState.agentAccessPresentationState.rawValue)")
            let count = appState.agentAccessPendingApprovalCount
            if count > 0 {
                parts.append("\(count) pending Vocabulary \(count == 1 ? "approval" : "approvals")")
            }
        }
        return parts.joined(separator: ", ")
    }
}
