import SwiftUI

struct DeviceActivityView: View {
    @Environment(\.foilPalette) private var palette
    let server: WiFiDictationServer
    let revoke: (WiFiDevice) -> Void
    @State private var editing: WiFiDevice?
    @State private var showAll = false
    @State private var highlighted: UUID?

    var body: some View {
        if !server.devices.isEmpty {
            Section("Paired iPhones") {
                ForEach(server.devices) { device in
                    let label = device.label(among: server.devices)
                    HStack {
                        Image(systemName: highlighted == device.id ? "iphone.radiowaves.left.and.right" : "iphone")
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(label).font(.headline).textSelection(.enabled)
                                .help("Device ID \(device.tag)")
                            if highlighted == device.id {
                                Text("Just identified").foregroundStyle(palette.success).fontWeight(.semibold)
                            }
                            if let last = server.lastSeen[device.id] {
                                Text("Last contact \(last, style: .relative) ago").font(.caption)
                            } else {
                                Text("Paired \(device.approved.formatted(date: .abbreviated, time: .omitted))").font(.caption)
                            }
                            if let last = server.activity.lastSuccess(device.id) {
                                Text("Last dictation \(last, style: .relative) ago").font(.caption)
                            }
                        }
                        .foregroundStyle(palette.text)
                        Spacer()
                        Button("Rename") { editing = device }
                            .accessibilityLabel("Rename \(label)")
                        Button("Revoke", role: .destructive) { revoke(device) }
                            .accessibilityLabel("Revoke access for \(label)")
                    }
                }
                Text("In Foil on your iPhone, tap **Setup & tools → Identify on Mac** or dictate once to see its activity.")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            .sheet(item: $editing) {
                RenamePhone(server: server, device: $0)
            }
            .task(id: server.activity.entries.first(where: { $0.event == .identified })?.id) {
                highlighted = nil
                guard let entry = server.activity.entries.first(where: { $0.event == .identified }) else { return }
                let remaining = 20 - Date().timeIntervalSince(entry.date)
                guard remaining > 0 else { return }
                highlighted = entry.phone
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                highlighted = nil
            }
        }
        Section("Dictation activity") {
            let entries = server.activity.entries
            if entries.isEmpty {
                Text("No recent activity").foregroundStyle(palette.secondary)
            } else {
                ForEach(entries.prefix(showAll ? 100 : 5)) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(source(entry.phone)).fontWeight(.medium).foregroundStyle(palette.text)
                            Spacer()
                            Text(entry.event.rawValue)
                                .foregroundStyle(eventColor(entry.event))
                        }
                        HStack {
                            Text(entry.date.formatted(date: .abbreviated, time: .standard))
                            if let ms = entry.milliseconds { Text("\(ms) ms") }
                            Spacer()
                            Text("#" + entry.request.uuidString.prefix(8)).monospaced().textSelection(.enabled)
                        }
                        .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
                HStack {
                    if entries.count > 5 {
                        Button(showAll ? "Show less" : "Show all (\(entries.count))") { showAll.toggle() }
                    }
                    Spacer()
                    Button("Clear activity") { server.activity.clear() }
                }
            }
            Text("Last 100 events on this Mac. No audio or transcript text.")
                .font(.caption).foregroundStyle(palette.secondary)
        }
    }

    private func eventColor(_ event: DictationActivity.Event) -> Color {
        switch event {
        case .identified, .ready, .returned, .transcribed: palette.success
        case .unavailable, .failed: palette.warning
        case .noSpeech, .busy, .cancelled, .disconnected: palette.secondary
        }
    }

    private func source(_ id: UUID?) -> String {
        guard let id else { return "This Mac" }
        return server.devices.first { $0.id == id }?.label(among: server.devices) ?? "iPhone · \(id.uuidString.prefix(6))"
    }
}

private struct RenamePhone: View {
    @Environment(\.foilPalette) private var palette
    let server: WiFiDictationServer
    let device: WiFiDevice
    @State private var name: String
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(server: WiFiDictationServer, device: WiFiDevice) {
        self.server = server
        self.device = device
        _name = State(initialValue: device.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename iPhone").font(.headline).foilSectionHeader(palette)
            TextField("iPhone name", text: $name)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(palette.text)
            let error = server.nameError(name, for: device.id)
            if let error { Text(error).foregroundStyle(palette.warning) }
            if failed {
                Text("Couldn’t save this name. Check Keychain access and try again.")
                    .foregroundStyle(palette.warning)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        try server.rename(device.id, to: name)
                        dismiss()
                    } catch { failed = true }
                }
                .buttonStyle(FoilPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(error != nil || name.trimmingCharacters(in: .whitespaces) == device.name)
            }
        }
        .padding(20)
        .frame(width: 360)
        .background(palette.paper)
    }
}
