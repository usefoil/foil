import Foundation
import Observation

/// Only structured metadata belongs here. Resolve current labels from the
/// approved device list at display time so renames apply to earlier rows.
@MainActor @Observable
final class DictationActivity {
    enum Event: String, Codable {
        case ready = "Connected"
        case identified = "Identified"
        case returned = "Transcript sent"
        case transcribed = "Transcribed"
        case noSpeech = "No speech"
        case unavailable = "Unavailable"
        case busy = "Busy"
        case failed = "Failed"
        case cancelled = "Canceled"
        case disconnected = "Disconnected"
    }

    struct Entry: Codable, Identifiable {
        let id: UUID
        let request: UUID
        let phone: UUID?
        let date: Date
        let event: Event
        let milliseconds: Int?
    }

    private struct History: Codable {
        var entries: [Entry] = []
        var lastSuccess: [UUID: Date] = [:]
    }

    static let key = "foil.dictation.activity.v1"
    private let preferences: UserDefaults?
    private var history: History
    var entries: [Entry] { history.entries }
    func lastSuccess(_ phone: UUID) -> Date? { history.lastSuccess[phone] }

    init(preferences: UserDefaults?) {
        self.preferences = preferences
        history = preferences?.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(History.self, from: $0)
        } ?? History()
    }

    func record(_ event: Event, phone: UUID? = nil, request: UUID = UUID(), started: Date? = nil) {
        let now = Date()
        let ms = started.map { max(0, Int(now.timeIntervalSince($0) * 1000)) }
        let entry = Entry(id: UUID(), request: request, phone: phone, date: now, event: event, milliseconds: ms)
        history.entries.insert(entry, at: 0)
        if history.entries.count > 100 { history.entries.removeLast() }
        if let phone, event == .returned { history.lastSuccess[phone] = now }
        save()
        let source = phone.map { "iphone-\($0.uuidString.prefix(6))" } ?? "mac"
        DiagnosticLog.write("dictation source=\(source) request=\(request.uuidString.prefix(8)) outcome=\(event.rawValue) ms=\(ms.map(String.init) ?? "-")")
    }

    func remove(_ phone: UUID) {
        history.entries.removeAll { $0.phone == phone }
        history.lastSuccess[phone] = nil
        save()
    }

    func clear() {
        history = History()
        preferences?.removeObject(forKey: Self.key)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(history) { preferences?.set(data, forKey: Self.key) }
    }
}
