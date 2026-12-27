import AppKit
import Foundation

/// A nonactivating status panel can own keyboard focus while the editor
/// remains frontmost. Snapshot the destination immediately before dismissing the menu.
@MainActor
struct StudioPasteHandoff {
    enum Action { case paste, copied, cancelled }

    private let window: NSWindow?
    private let currentTarget: () -> PasteTarget?
    private let target: PasteTarget?
    private let pasteboard: NSPasteboard
    private let changeCount: Int

    init(
        window: NSWindow?,
        dismissMenu: () -> Void,
        currentTarget: @escaping () -> PasteTarget? = PasteTarget.captureCurrentTarget,
        pasteboard: NSPasteboard = .general
    ) {
        self.window = window
        self.currentTarget = currentTarget
        self.pasteboard = pasteboard
        changeCount = pasteboard.changeCount
        target = currentTarget()
        if window?.isVisible == true { dismissMenu() }
    }

    func prepare(text: String) async -> Action {
        // Allow AppKit to return keyboard focus before posting command-V.
        do { try await Task.sleep(for: .milliseconds(100)) }
        catch { return .cancelled }
        let current = currentTarget()
        guard pasteboard.changeCount == changeCount else { return .cancelled }
        if let window, !window.isVisible, target?.matchesFrontmostWindow(current) == true {
            return .paste
        }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string) ? .copied : .cancelled
    }
}

// MARK: - Delegate protocol

@MainActor
protocol PasteControllerDelegate: AnyObject {
    /// Called when a paste operation completes.
    func pasteController(_ controller: PasteController, didPaste text: String, delivery: PasteDelivery)
}

// MARK: - PasteController

/// Owns paste routing logic: captures the async target window before recording,
/// routes transcribed text through the PasteQueue (async path) or TextInserter
/// (sync path), and notifies its delegate on completion.
@MainActor
final class PasteController {

    // MARK: Dependencies

    private let textInserter: TextInserter
    private let appState: AppState
    private(set) lazy var pasteQueue: PasteQueue = PasteQueue { [weak self] text, target, keepOnClipboard in
        guard let self else { return .clipboardFallback }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            DiagnosticLog.write("UITest paste queue: route=asyncQueued target=\(target.appName) bytes=\(text.utf8.count)")
            return .asyncQueued
        }
        return await self.textInserter.insertAsync(
            text: text,
            target: target,
            keepOnClipboard: keepOnClipboard,
            allowSkyLight: self.appState.experimentalSkyLightPasteEnabled
        )
    }

    // MARK: State

    private(set) var pendingTarget: PasteTarget?
    private(set) var pendingRecordingStartTime: Date?

    // MARK: Delegate

    weak var delegate: PasteControllerDelegate?

    // MARK: Init

    init(textInserter: TextInserter, appState: AppState) {
        self.textInserter = textInserter
        self.appState = appState
    }

    // MARK: - Target capture

    /// Captures the current frontmost window as the pending paste target,
    /// but only when async paste is enabled. Clears the target otherwise.
    func captureTarget() {
        let shouldCapture = appState.asyncPasteEnabled || appState.queuedPasteEnabled
        let capturedTarget = shouldCapture ? PasteTarget.captureCurrentTarget() : nil
        DiagnosticLog.write("PasteController.captureTarget: asyncEnabled=\(appState.asyncPasteEnabled) queuedEnabled=\(appState.queuedPasteEnabled) capturedTarget=\(String(describing: capturedTarget))")
        pendingTarget = capturedTarget
        pendingRecordingStartTime = shouldCapture ? Date() : nil
    }

    /// Nils the pending target without capturing a new one.
    func clearPendingTarget() {
        pendingTarget = nil
        pendingRecordingStartTime = nil
    }

    /// Sets a pre-captured paste target directly. Use this when the caller has
    /// already captured the target through other means (e.g. automation smoke).
    func setPendingTarget(_ target: PasteTarget?) {
        pendingTarget = target
        pendingRecordingStartTime = Date()
    }

    func consumePendingContext() -> (target: PasteTarget?, recordingStartTime: Date?) {
        let context = (pendingTarget, pendingRecordingStartTime)
        pendingTarget = nil
        pendingRecordingStartTime = nil
        return context
    }

    // MARK: - Paste routing

    /// Routes text through the PasteQueue if an async target is available,
    /// otherwise falls back to a direct insert into the current app.
    /// Notifies the delegate on completion.
    @discardableResult
    func paste(
        text: String,
        studioHandoff: () -> StudioPasteHandoff? = { nil }
    ) async -> PasteDelivery? {
        let asyncOn = appState.asyncPasteEnabled
        let target = consumePendingContext().target
        DiagnosticLog.write("PasteController.paste: asyncOn=\(asyncOn) target=\(String(describing: target))")

        if asyncOn, let target {
            DiagnosticLog.write("ASYNC PATH: pasting into \(target.appName) pid=\(target.pid)")
            if let delivery = await pasteQueue.enqueue(
                text: text,
                target: target,
                keepOnClipboard: appState.keepOnClipboard
            ) {
                delegate?.pasteController(self, didPaste: text, delivery: delivery)
                return delivery
            }
        }

        // Current-app mode follows the editor active at completion. Only relinquish
        // Studio's keyboard focus when we are about to send Command-V there.
        DiagnosticLog.write("SYNC PATH: pasting into current app")
        return await pasteDirectly(text: text, handoff: studioHandoff())
    }

    /// A cancelled handoff preserves a newer copy and must not report a delivery.
    @discardableResult
    func pasteDirectly(text: String, handoff: StudioPasteHandoff? = nil) async -> PasteDelivery? {
        if let handoff {
            switch await handoff.prepare(text: text) {
            case .paste:
                break
            case .copied:
                delegate?.pasteController(self, didPaste: text, delivery: .clipboardFallback)
                return .clipboardFallback
            case .cancelled:
                appState.showError("Paste cancelled. Your transcript is still available in Studio.")
                return nil
            }
        }
        let delivery = await textInserter.insert(text: text, keepOnClipboard: appState.keepOnClipboard)
        delegate?.pasteController(self, didPaste: text, delivery: delivery)
        return delivery
    }

    @discardableResult
    func pasteQueued(text: String, target: PasteTarget) async -> PasteDelivery {
        DiagnosticLog.write("PasteController.pasteQueued: target=\(target.appName) pid=\(target.pid)")
        let delivery: PasteDelivery
        if let queued = await pasteQueue.enqueue(
            text: text,
            target: target,
            keepOnClipboard: appState.keepOnClipboard
        ) {
            delivery = queued
        } else {
            delivery = await textInserter.insert(text: text, keepOnClipboard: true)
        }
        delegate?.pasteController(self, didPaste: text, delivery: delivery)
        return delivery
    }
}
