import AppKit
import SwiftUI

struct MenuBarView: View {
    @Bindable var appState: AppState
    @Bindable var queuedPasteQueue: QueuedPasteQueue
    var history: TranscriptionHistory
    var onRetry: (() -> Void)?
    var onRetryRecord: ((TranscriptionRecord) -> Void)?
    var onPasteLast: (() -> Void)?
    var onPasteText: ((String) -> Void)?
    var onStartRecording: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onCancelRecording: (() -> Void)?
    var onCancelTranscription: (() -> Void)?
    var onHotkeyChanged: (() -> Void)?
    var onOpenFoil: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenAccessibility: (() -> Void)?
    var onOpenMicrophone: (() -> Void)?
    var onCheckMicrophone: (() -> Void)?
    var onRefreshSetupHealth: (() -> Void)?
    var onRunSetupCheck: (() -> Void)?
    var onRetryRecordingInput: (() -> Void)?
    var onCopySetupReport: (() -> Void)?
    var onSimulateSuccess: (() -> Void)?
    var onSimulateFailure: (() -> Void)?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.foilPalette) private var palette

    @State private var showsDetails = false
    @State private var showsRecent = false

    private var recentSuccesses: [TranscriptionRecord] {
        history.recentSuccessfulRecords(limit: 3)
    }

    private var session: AppState.SessionPresentation {
        appState.sessionPresentation(
            hotkeyLabel: appState.hotkeyDisplayName,
            hasRetryableFailure: appState.isError && history.retryableRecord != nil,
            hasLastSuccess: history.lastRecoverableText != nil
        )
    }

    private struct SetupIssue {
        let title: String
        let state: AppState.PermissionState
        let reason: String
        let recovery: String
        let actionTitle: String
        let action: (() -> Void)?
    }

    // The header presents the first unresolved issue. Other fixes stay available below it.
    private var setupIssues: [SetupIssue] {
        var issues: [SetupIssue] = []
        if appState.accessibilityState != .ready {
            issues.append(SetupIssue(
                title: "Accessibility", state: appState.accessibilityState,
                reason: "Enable Accessibility before recording.", recovery: accessibilityRecoveryDetail,
                actionTitle: "Open Settings", action: onOpenAccessibility
            ))
        }
        switch appState.microphoneState {
        case .unknown:
            issues.append(SetupIssue(
                title: "Microphone", state: .unknown,
                reason: "Check microphone access before recording.", recovery: microphoneRecoveryDetail,
                actionTitle: "Check", action: onCheckMicrophone
            ))
        case .needsAction(let message):
            let missingInput = message == AppState.noMicrophoneDetectedMessage
                || message == AppState.selectedMicrophoneUnavailableMessage
            issues.append(SetupIssue(
                title: "Microphone", state: appState.microphoneState,
                reason: microphoneBlockedReason(for: message), recovery: microphoneRecoveryDetail,
                actionTitle: missingInput ? "Recording Settings" : "Open Settings",
                action: missingInput ? openRecordingSettings : onOpenMicrophone
            ))
        case .ready:
            break
        }
        if appState.apiKeyState != .ready {
            let provider = appState.selectedTranscriptionProvider
            let needsKey = provider.requiresAPIKey
            issues.append(SetupIssue(
                title: needsKey ? "\(provider.displayName) API key" : provider.displayName,
                state: appState.apiKeyState,
                reason: needsKey ? "Add your \(provider.displayName) API key before recording." : "Finish provider setup before recording.",
                recovery: needsKey ? "Add your \(provider.displayName) API key to enable transcription." : "Check the provider in Transcription settings.",
                actionTitle: needsKey ? "Add Key" : "Transcription",
                action: needsKey ? { openWindow(id: "api-key-setup") } : openTranscriptionSettings
            ))
        }
        return issues
    }

    var body: some View {
        VStack(spacing: 0) {
            menuHeader

            let maxDetailsHeight: CGFloat = 355
            ViewThatFits(in: .vertical) {
                details.fixedSize(horizontal: false, vertical: true)
                ScrollView { details }
                    .frame(height: maxDetailsHeight)
                    .id(showsDetails) // Reveal the new controls even if the transcript was scrolled.
            }
            .frame(maxHeight: maxDetailsHeight)
            // MenuBarExtra otherwise collapses the scrollable fallback to zero height.
            .fixedSize(horizontal: false, vertical: true)

            palette.divider.frame(height: 1)
            HStack {
                Button(action: openHistory) {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityIdentifier("menu.historyButton")
                Spacer()
                Button(action: openSettings) {
                    Label("Settings", systemImage: "slider.horizontal.3")
                }
                .accessibilityIdentifier("menu.settingsButton")
                Spacer()
                Button("Quit", systemImage: "power") { NSApplication.shared.terminate(nil) }
                    .accessibilityIdentifier("menu.quitButton")
                    .accessibilityLabel("Quit \(AppBrand.name)")
                    .help("Quit \(AppBrand.name)")
            }
            .buttonStyle(.plain)
            .fontWeight(.medium)
            .padding(.horizontal, 18)
            .frame(minHeight: 43)
        }
        .frame(width: 352)
        .foregroundStyle(palette.text)
        .background(palette.paper)
        .clipShape(.rect(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(palette.finish == .ink ? palette.text : palette.outline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.controlCenter")
        .onAppear {
            if let onRefreshSetupHealth {
                onRefreshSetupHealth()
            } else if !isUITesting {
                appState.refreshApiKeyState()
            }
        }
        .onDisappear {
            showsDetails = false
            showsRecent = false
        }
    }

    private var showsSessionStrip: Bool {
        appState.status != .idle || (appState.canStartRecordingControl && (session.tone != .neutral || appState.transientResult != nil))
    }

    private var menuHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: openFoil) {
                    HStack(spacing: 6) {
                        Image(nsImage: FoilMenuMark.image)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 31, height: 25)
                            .accessibilityHidden(true)
                        Text(AppBrand.name).font(.title2.bold())
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Open Foil")
                .accessibilityIdentifier("menu.openFoilButton")
                .help("Open Foil")

                Spacer()
                if appState.status == .recording {
                    LiveAudioLevelBars(
                        levels: appState.audioLevelHistory, phase: .recording,
                        barCount: 10, height: 18, tint: palette.headerText
                    )
                }
                if let timer = session.timerText {
                    Text(timer)
                        .monospacedDigit()
                        .accessibilityIdentifier("menu.status.timer")
                }
                if appState.canStartRecordingControl && !showsSessionStrip {
                    HStack(spacing: 6) {
                        Circle().frame(width: 6, height: 6).accessibilityHidden(true)
                        Text(session.title)
                            .font(.body.weight(.medium))
                            .accessibilityIdentifier("menu.status.title")
                    }
                }
                Button {
                    showsDetails.toggle()
                } label: {
                    Group {
                        if showsDetails {
                            Text("Done")
                                .fontWeight(.medium)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .overlay { Capsule().strokeBorder(palette.headerSecondary) }
                        } else {
                            Image(systemName: "ellipsis")
                        }
                    }
                    .frame(minWidth: 28, minHeight: 26)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(showsDetails ? "Hide details" : "More options")
                .accessibilityIdentifier("menu.moreButton")
                .help(showsDetails ? "Hide details" : "Show setup, cleanup and help")
            }

            if let blocker = recordingBlocker {
                Text(blocker.detail)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("menu.recording.blockedReason")
                if let title = blocker.actionTitle, let action = blocker.action {
                    Button(title, action: action)
                        .buttonStyle(MenuActionStyle())
                        .accessibilityIdentifier("menu.recording.blockedAction")
                }
            } else {
                if showsSessionStrip {
                    sessionStrip
                }
                if appState.canStartRecordingControl {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            StudioShortcut(appState: appState, compact: true)
                                .fixedSize()
                            Spacer(minLength: 6)
                            startButton
                        }
                        VStack(alignment: .leading, spacing: 9) {
                            StudioShortcut(appState: appState, compact: true)
                            startButton
                        }
                    }
                } else if appState.canCancelRecordingControl || appState.canCancelTranscriptionControl {
                    recordingControls
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.headerText)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background { FoilSurface(palette: palette) }
        .overlay(alignment: .bottom) {
            (palette.finish == .ink ? palette.divider : palette.outline)
                .frame(height: 1)
                .padding(.horizontal, palette.finish == .ink ? 18 : 0)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsDetails {
                additionalActions
            }
            if let failure = appState.recordingInputFailure {
                recordingInputRecovery(failure)
            }
            let issues = setupIssues
            if !issues.isEmpty {
                setupPanel(issues)
            } else if showsDetails || appState.isSetupCheckRunning || appState.needsSetupAttention {
                setupCheckRow
            }
            if shouldShowFeedbackPanel {
                feedbackPanel
            }
            if shouldShowQueuedPasteSection {
                queuedPasteSection
            }
            recentTranscriptionsSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .padding(.horizontal, 18)
    }

    private var additionalActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("More options")
                .font(.headline)
            if appState.canStartRecordingControl && !showsSessionStrip {
                Text(session.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            CleanupGroupStatusView(
                group: appState.defaultCleanupGroup,
                effectiveMode: appState.effectiveTranscriptProcessingMode,
                title: "Default cleanup group",
                accessibilityIdentifier: "menu.recording.cleanupGroupStatus",
                descriptionAccessibilityIdentifier: "menu.recording.cleanupGroupDescription"
            )
            if history.retryableRecord != nil {
                Button("Retry Last Failure", systemImage: "arrow.clockwise") { onRetry?() }
            }
            HStack {
                Button("Help", systemImage: "questionmark.circle", action: openTroubleshooting)
                    .accessibilityIdentifier("menu.helpButton")
                Spacer()
                Button("Copy Setup Report", systemImage: "doc.on.clipboard", action: copySetupReport)
                    .accessibilityIdentifier("menu.copySetupReportButton")
            }
            AppVersionFooter(accessibilityIdentifier: "menu.appVersionFooter")
            Divider()
        }
        .buttonStyle(.borderless)
    }

    private func setupPanel(_ issues: [SetupIssue]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Setup")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Label("Needs attention", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(FoilTheme.statusWarning)
                    .accessibilityIdentifier("menu.setup.summary")
            }

            ForEach(issues, id: \.title) { issue in
                let inHeader = appState.status == .idle && !appState.isSetupCheckRunning && issues.first?.title == issue.title
                permissionRow(
                    title: issue.title,
                    state: issue.state,
                    actionTitle: inHeader ? nil : issue.actionTitle,
                    recoveryDetail: issue.recovery,
                    action: issue.action
                )
            }

            Divider()
                .opacity(0.5)

            setupCheckRow
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.setup.panel")
    }

    private var setupCheckRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(setupCheckTitle, systemImage: setupCheckIcon)
                    .foregroundStyle(setupCheckColor)
                    .accessibilityIdentifier("menu.setup.test.label")
                Spacer()
                Text(setupCheckDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .accessibilityIdentifier("menu.setup.test.state")
                Button(setupCheckButtonTitle) {
                    showsDetails = true
                    onRunSetupCheck?()
                }
                .buttonStyle(.borderless)
                .frame(minWidth: 48, minHeight: 18)
                .disabled(appState.isSetupCheckRunning || (appState.status != .idle && !appState.isError))
                .accessibilityIdentifier("menu.setup.test.action")
            }
            .font(.caption)

            if let recoveryDetail = setupCheckRecoveryDetail {
                Text(recoveryDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("menu.setup.test.recovery")
            }
        }
    }

    private func permissionRow(
        title: String,
        state: AppState.PermissionState,
        actionTitle: String?,
        recoveryDetail: String,
        action: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(title, systemImage: permissionIcon(for: state))
                    .foregroundStyle(permissionColor(for: state))
                    .accessibilityIdentifier("menu.setup.\(title).label")
                Spacer()
                Text(permissionText(for: state))
                    .font(.caption)
                    .foregroundStyle(permissionColor(for: state))
                    .lineLimit(2)
                    .accessibilityIdentifier("menu.setup.\(title).state")
                if let actionTitle, let action {
                    Button(actionTitle) {
                        action()
                    }
                    .buttonStyle(.borderless)
                    .frame(minWidth: 48, minHeight: 18)
                    .accessibilityIdentifier("menu.setup.\(title).action")
                }
            }
            .font(.caption)

            if permissionNeedsRecovery(state) {
                Text(recoveryDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("menu.setup.\(title).recovery")
            }
        }
    }

    private var sessionStrip: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: session.systemImage)
                    .fontWeight(session.tone == .warning ? .bold : .regular)
                Text(session.title)
                    .font(.headline)
                    .lineLimit(3)
                    .accessibilityIdentifier("menu.status.title")
                Spacer(minLength: 0)
                if let action = session.primaryAction, action != .copy, action != .pasteAgain {
                    Button(action.title) {
                        performSessionAction(action)
                    }
                    .buttonStyle(MenuActionStyle())
                    .accessibilityIdentifier("menu.status.action")
                }
            }
            Text(session.detail)
                .font(.callout)
                .foregroundStyle(palette.headerSecondary)
                .lineLimit(3)
                .help(session.detail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("menu.status.detail")
            if appState.isApproachingTimeLimit {
                Label("\(appState.formattedRemainingTime) remaining", systemImage: "exclamationmark.triangle.fill")
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("menu.status.timeLimitWarning")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.sessionStrip")
    }

    private var supplementalFeedback: String? {
        guard let message = appState.feedbackMessage,
              message != appState.recordingInputFailure?.message,
              message != appState.lastPasteSummary,
              message != appState.statusText,
              message != session.title,
              message != appState.capturedTargetName.map({ "Target: \($0)" }),
              !(appState.status == .transcribing && message == "Sending audio...") else { return nil }
        return message
    }

    private var targetFeedback: String? {
        if let target = appState.capturedTargetName {
            let detail = "Target: \(target)"
            return showsSessionStrip && session.detail.contains(detail) ? nil : detail
        }
        if appState.asyncPasteEnabled && appState.status == .recording {
            return "Target will be captured when recording starts"
        }
        return nil
    }

    private var clipboardFeedback: String? {
        guard let message = appState.clipboardFeedback else { return nil }
        if showsSessionStrip && (session.detail.contains(message) || appState.transientResult == .clipboardFallback) { return nil }
        return message
    }

    private var shouldShowFeedbackPanel: Bool {
        targetFeedback != nil || supplementalFeedback != nil || clipboardFeedback != nil
    }

    private var feedbackPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let target = targetFeedback {
                Label(target, systemImage: "scope")
                    .accessibilityIdentifier("menu.feedback.target")
            }
            if let message = supplementalFeedback {
                Label(message, systemImage: feedbackIcon)
                    .accessibilityIdentifier("menu.feedback.message")
            }
            if let clipboard = clipboardFeedback {
                Label(clipboard, systemImage: "clipboard")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("menu.feedback.clipboard")
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private func recordingInputRecovery(_ failure: AppState.RecordingInputFailure) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if failure.builtInMicrophone != nil {
                Button("Use Mac Microphone") { appState.useBuiltInMicrophoneAfterFailure() }
                    .accessibilityIdentifier("menu.useMacMicrophone")
                if let output = AudioRecorder.defaultOutputDevice(), output.transport.isBluetooth {
                    Text("Playback is set to \(output.name).")
                        .foregroundStyle(.secondary)
                }
            }
            if let onRetryRecordingInput {
                Button(failure.retryTitle, action: onRetryRecordingInput)
                    .accessibilityIdentifier("menu.retryRecordingInput")
            }
        }
        .font(.caption)
        .disabled(appState.isSetupCheckRunning)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.recordingInputRecovery")
    }

    private var shouldShowQueuedPasteSection: Bool {
        appState.queuedPasteEnabled || queuedPasteQueue.hasItems
    }

    private var queuedPasteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Paste Queue", systemImage: "tray.full")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(queueCountSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("menu.queuedPaste.count")
            }

            if queuedPasteQueue.hasItems {
                HStack(spacing: 8) {
                    Button {
                        Task { await queuedPasteQueue.deliverNext() }
                    } label: {
                        Label("Paste Next", systemImage: "arrow.down.doc")
                    }
                    .disabled(queuedPasteQueue.pendingCount == 0)
                    .accessibilityIdentifier("menu.queuedPaste.pasteNextButton")

                    Button {
                        Task { await queuedPasteQueue.drain() }
                    } label: {
                        Label("Drain", systemImage: "forward.end")
                    }
                    .disabled(queuedPasteQueue.pendingCount == 0)
                    .accessibilityIdentifier("menu.queuedPaste.drainButton")
                }
                .buttonStyle(.borderless)

                ForEach(queuedPasteQueue.items.prefix(4)) { item in
                    queuedPasteRow(item)
                }
            } else {
                Text(appState.queuedPasteEnabled ? "Queued transcripts will appear here." : "Queued paste is off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("menu.queuedPaste.empty")
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("menu.queuedPaste.section")
    }

    private var queueCountSummary: String {
        if queuedPasteQueue.pendingCount == 0 && queuedPasteQueue.blockedCount == 0 {
            return "0 queued"
        }
        if queuedPasteQueue.blockedCount == 0 {
            return "\(queuedPasteQueue.pendingCount) queued"
        }
        return "\(queuedPasteQueue.pendingCount) queued, \(queuedPasteQueue.blockedCount) need attention"
    }

    private func queuedPasteRow(_ item: QueuedPasteItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.targetName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(item.status.displayName)
                    .font(.caption2)
                    .foregroundStyle(statusColor(for: item.status))
            }

            Text(item.previewText)
                .font(.caption)
                .lineLimit(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let failureReason = item.failureReason {
                Text(failureReason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                Button {
                    copy(item.text)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("menu.queuedPaste.copyButton")

                Button {
                    Task { await queuedPasteQueue.retry(id: item.id) }
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .disabled(!item.canDeliver)
                .accessibilityIdentifier("menu.queuedPaste.retryButton")

                Button {
                    queuedPasteQueue.remove(id: item.id)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                .accessibilityIdentifier("menu.queuedPaste.removeButton")
            }
            .buttonStyle(.borderless)
            .labelStyle(.titleAndIcon)
        }
        .padding(8)
        .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityIdentifier("menu.queuedPaste.item")
    }

    private var recentTranscriptionsSection: some View {
        let latest = history.lastRecoverableText
        let preview = history.isPersistenceEnabled ? history.lastRecoverableRecord : nil
        let previous = recentSuccesses.filter { $0.id != preview?.id }.prefix(2)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Last transcript")
                    .textCase(.uppercase)
                    .tracking(1)
                    .fontWeight(.semibold)
                Spacer()
                if let preview {
                    Text(preview.relativeTimestamp)
                }
            }
            .font(.caption)
            .foregroundStyle(palette.secondary)

            if let latest {
                if preview != nil {
                    Text(latest)
                        .font(.title2.bold())
                        .lineSpacing(2)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("menu.lastResult.text")
                } else {
                    Text(history.isPersistenceEnabled ? "Last transcript available for this session." : "History is off. Preview hidden.")
                        .foregroundStyle(palette.secondary)
                }
                HStack(spacing: 12) {
                    Button { copy(latest) } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.finish == .brushed ? palette.headerText : palette.text)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background {
                                if palette.finish == .brushed {
                                    FoilSurface(palette: palette).clipShape(.rect(cornerRadius: 9))
                                }
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(palette.finish == .ink ? palette.text : palette.outline)
                            }
                    }
                    .accessibilityLabel("Copy")
                    .accessibilityIdentifier("menu.lastResult.copyButton")
                    Button("Paste Again", systemImage: "arrow.turn.down.left") {
                        onPasteLast?()
                    }
                    .accessibilityIdentifier("menu.lastResult.pasteAgainButton")
                    Spacer()
                    if !previous.isEmpty {
                        Button {
                            showsRecent.toggle()
                        } label: {
                            Image(systemName: showsRecent ? "chevron.up" : "chevron.down")
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .help("Recent Transcriptions")
                        .accessibilityLabel(showsRecent ? "Hide recent transcriptions" : "Show recent transcriptions")
                        .accessibilityIdentifier("menu.recentButton")
                    }
                }
                .buttonStyle(.plain)
                .fontWeight(.medium)
            } else {
                Text("No successful transcriptions yet.")
                    .foregroundStyle(palette.secondary)
                    .accessibilityIdentifier("menu.lastResult.empty")
            }
            if let summary = appState.lastPasteSummary, summary != session.title,
               !(showsSessionStrip && appState.transientResult == .clipboardFallback) {
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(palette.secondary)
                    .accessibilityIdentifier("menu.lastPaste.summary")
            }
            if showsRecent && !previous.isEmpty {
                Divider()
                Text("Recent Transcriptions").font(.headline)
                ForEach(previous) { record in
                    if let text = record.text {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(text)
                                .lineLimit(2)
                                .textSelection(.enabled)
                                .accessibilityIdentifier("menu.recentResult.text")
                            HStack {
                                Button("Copy", systemImage: "doc.on.doc") { copy(text) }
                                    .buttonStyle(.borderless)
                                    .accessibilityIdentifier("menu.recentResult.copyButton")
                                Spacer()
                                Text(record.relativeTimestamp).foregroundStyle(palette.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var startButton: some View {
        Button("Record", systemImage: "mic") { onStartRecording?() }
            .buttonStyle(MenuActionStyle())
            .keyboardShortcut("r", modifiers: [.command])
            .accessibilityLabel("Start recording")
            .accessibilityHint("Begins recording audio for transcription.")
            .accessibilityIdentifier("menu.recording.startButton")
            .help("Start recording")
    }

    private var recordingControls: some View {
        HStack(spacing: 14) {
            Spacer()
            Button(role: .cancel) {
                if appState.canCancelTranscriptionControl {
                    onCancelTranscription?()
                } else {
                    onCancelRecording?()
                }
            } label: {
                Label("Cancel", systemImage: "xmark.circle")
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(appState.canCancelTranscriptionControl ? "Cancel transcription" : "Cancel recording")
            .accessibilityHint(appState.canCancelTranscriptionControl ? "Stops waiting for the current transcription." : "Stops recording without transcription.")
            .accessibilityIdentifier("menu.recording.cancelButton")

            if appState.canStopRecordingControl {
                Button("Stop", systemImage: "stop.fill") { onStopRecording?() }
                    .buttonStyle(MenuActionStyle())
                    .keyboardShortcut(.return, modifiers: [])
                    .accessibilityLabel("Stop recording")
                    .accessibilityHint("Stops recording and starts transcription.")
                    .accessibilityIdentifier("menu.recording.stopButton")
                    .help("Stop recording and transcribe")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.recording.controls")
    }

    private var recordingBlocker: (detail: String, actionTitle: String?, action: (() -> Void)?)? {
        guard appState.status == .idle, !appState.canStartRecordingControl else { return nil }
        if appState.isSetupCheckRunning { return ("Testing setup…", nil, nil) }

        if let issue = setupIssues.first {
            return (issue.reason, issue.actionTitle, issue.action)
        }
        return ("Start a local model before recording.", "Transcription", openTranscriptionSettings)
    }

    private func openTranscriptionSettings() {
        FoilAppSection.request(.transcription)
        openAndActivateWindow(id: "main")
    }

    private func statusColor(for status: QueuedPasteStatus) -> Color {
        switch status {
        case .pending:
            .blue
        case .pasted:
            .green
        case .failed, .needsManualPaste:
            .orange
        }
    }

    private func performSessionAction(_ action: AppState.SessionAction) {
        switch action {
        case .retry:
            onRetry?()
        case .openAccessibility:
            onOpenAccessibility?()
        case .openMicrophone:
            onOpenMicrophone?()
        case .openRecordingSettings:
            openRecordingSettings()
        case .addKey:
            openWindow(id: "api-key-setup")
        case .pasteAgain:
            onPasteLast?()
        case .copy:
            if let text = history.lastRecoverableText {
                copy(text)
            }
        }
    }

    private var feedbackIcon: String {
        switch appState.status {
        case .idle:
            "checkmark.circle"
        case .startingRecording:
            "mic"
        case .recording:
            "record.circle"
        case .transcribing:
            "arrow.triangle.2.circlepath"
        case .error:
            "exclamationmark.triangle"
        }
    }

    private func permissionIcon(for state: AppState.PermissionState) -> String {
        switch state {
        case .ready:
            "checkmark.circle.fill"
        case .needsAction:
            "exclamationmark.triangle.fill"
        case .unknown:
            "questionmark.circle"
        }
    }

    private func permissionColor(for state: AppState.PermissionState) -> Color {
        switch state {
        case .ready:
            FoilTheme.statusSuccess
        case .needsAction:
            FoilTheme.statusWarning
        case .unknown:
            .secondary
        }
    }

    private func permissionText(for state: AppState.PermissionState) -> String {
        switch state {
        case .ready:
            "Ready"
        case .needsAction(let message):
            message
        case .unknown:
            "Not checked"
        }
    }

    private func permissionNeedsRecovery(_ state: AppState.PermissionState) -> Bool {
        if case .needsAction = state { return true }
        return false
    }

    private var microphoneRecoveryDetail: String {
        switch appState.microphoneState {
        case .needsAction(let message) where message == AppState.noMicrophoneDetectedMessage:
            "Connect a microphone or choose an available input in Sound settings."
        case .needsAction(let message) where message == AppState.selectedMicrophoneUnavailableMessage:
            "Open Recording settings and choose Automatic or another available input."
        case .needsAction(let message) where message == AppState.microphonePromptTimedOutMessage:
            "Open Microphone privacy, allow \(AppBrand.name), then return to \(AppBrand.name)."
        default:
            "Open Microphone privacy and allow \(AppBrand.name)."
        }
    }

    private func microphoneBlockedReason(for message: String) -> String {
        if message == AppState.noMicrophoneDetectedMessage {
            return "Connect or select a working microphone before recording."
        }
        if message == AppState.selectedMicrophoneUnavailableMessage {
            return "Choose Automatic or another available input before recording."
        }
        if message == AppState.microphonePromptTimedOutMessage {
            return "\(AppState.microphonePromptTimedOutMessage) before recording."
        }
        return "Allow microphone access before recording."
    }

    // A previously successful test can outlive a permission or provider change.
    private var currentSetupCheck: AppState.SetupCheckState {
        if case .passed = appState.setupCheckState, !appState.isSetupReady { return .idle }
        return appState.setupCheckState
    }

    private var setupCheckTitle: String {
        switch currentSetupCheck {
        case .idle, .running:
            "Test Setup"
        case .passed:
            "Setup Tested"
        case .failed:
            "Setup Check Failed"
        }
    }

    private var setupCheckDetail: String {
        switch currentSetupCheck {
        case .idle:
            "Run local check"
        case .running:
            "Checking..."
        case .passed:
            appState.setupCheckSuccessDetail
        case .failed(let message):
            message
        }
    }

    private var setupCheckButtonTitle: String {
        switch currentSetupCheck {
        case .failed:
            "Retry"
        case .running:
            "Checking"
        default:
            "Test"
        }
    }

    private var setupCheckIcon: String {
        switch currentSetupCheck {
        case .idle:
            "checklist"
        case .running:
            "arrow.triangle.2.circlepath"
        case .passed:
            "checkmark.circle.fill"
        case .failed:
            "exclamationmark.triangle.fill"
        }
    }

    private var setupCheckColor: Color {
        switch currentSetupCheck {
        case .passed:
            FoilTheme.statusSuccess
        case .failed:
            FoilTheme.statusWarning
        case .idle, .running:
            .secondary
        }
    }

    private var setupCheckRecoveryDetail: String? {
        guard case .failed(let message) = appState.setupCheckState else { return nil }
        if appState.recordingInputFailure?.message == message { return nil }
        if message == AppState.noMicrophoneDetectedMessage {
            return "Connect a microphone, then rerun the test."
        }
        if message.localizedCaseInsensitiveContains("api key") {
            return "Add a \(appState.selectedTranscriptionProvider.displayName) API key, then run the setup test again."
        }
        if message.localizedCaseInsensitiveContains("accessibility") {
            return accessibilityRecoveryDetail
        }
        if message.localizedCaseInsensitiveContains("microphone") {
            return "Check Microphone privacy or audio input, then rerun the test."
        }
        return "Resolve the setup item above, then rerun the test."
    }

    private var accessibilityRecoveryDetail: String {
        #if DEBUG
        AppState.accessibilityRecoveryDetail(isDebugBuild: true)
        #else
        AppState.accessibilityRecoveryDetail(isDebugBuild: false)
        #endif
    }

    private func openRecordingSettings() {
        FoilAppSection.request(.recording)
        openAndActivateWindow(id: "main")
    }

    private var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-testing")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func copySetupReport() {
        if let onCopySetupReport {
            onCopySetupReport()
        } else {
            copy(DiagnosticLog.setupReportText(appState: appState))
        }
    }

    private func openTroubleshooting() {
        let urlString = "https://github.com/usefoil/foil#troubleshooting"
        if isUITesting,
           let path = ProcessInfo.processInfo.environment["FOIL_UITEST_OPENED_URL_PATH"] {
            try? urlString.write(toFile: path, atomically: true, encoding: .utf8)
            return
        }
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    private func openHistory() {
        if let onOpenHistory {
            onOpenHistory()
        } else {
            FoilAppSection.request(.history)
            openAndActivateWindow(id: "main")
        }
    }

    private func openFoil() {
        if let onOpenFoil {
            onOpenFoil()
        } else {
            FoilAppSection.request(.home)
            openAndActivateWindow(id: "main")
        }
    }

    private func openSettings() {
        if let onOpenSettings {
            onOpenSettings()
        } else {
            FoilAppSection.request(.general)
            openAndActivateWindow(id: "main")
        }
    }

    private func openAndActivateWindow(id: String) {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: id)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if id == "main",
               let window = NSApp.windows.first(where: { $0.title == AppBrand.name && $0.canBecomeKey }) {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}

private struct MenuActionStyle: ButtonStyle {
    @Environment(\.foilPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.bold())
            .foregroundStyle(isEnabled ? palette.actionText : palette.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: 100, minHeight: 37)
            .background(isEnabled ? palette.actionFill : palette.subtle, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
