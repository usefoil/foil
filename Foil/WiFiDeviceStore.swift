import Foundation

struct WiFiDevice: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var tag: String { String(id.uuidString.prefix(6)) }
    func label(among devices: [WiFiDevice]) -> String {
        let duplicate = devices.contains { $0.id != id && $0.matches(name) }
        return duplicate ? "\(name) · \(tag)" : name
    }

    private func matches(_ candidate: String) -> Bool {
        name.trimmingCharacters(in: .whitespaces)
            .caseInsensitiveCompare(candidate.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    static func availableName(_ proposed: String, among devices: [WiFiDevice]) -> String {
        let base = proposed.trimmingCharacters(in: .whitespaces)
        var candidate = base
        var index = 2
        while devices.contains(where: { $0.matches(candidate) }) {
            let suffix = " \(index)"
            candidate = String(base.prefix(40 - suffix.count)) + suffix
            index += 1
        }
        return candidate
    }
    let approved: Date
    let port: UInt16
    let key: Data
}

protocol WiFiDeviceStoring {
    func load() throws -> [WiFiDevice]
    func save(_ devices: [WiFiDevice]) throws
}

struct WiFiDeviceStore: WiFiDeviceStoring {
    func load() throws -> [WiFiDevice] {
        guard let data = try KeychainHelper.readWiFiDevices() else { return [] }
        let devices = try JSONDecoder().decode([WiFiDevice].self, from: data)
        guard devices.count <= 8, Set(devices.map(\.port)).count == devices.count,
              Set(devices.map(\.id)).count == devices.count, Set(devices.map(\.key)).count == devices.count,
              devices.allSatisfy({ $0.port > 0 && $0.key.count == 32 }) else { throw WiFiWireError.invalidPairing }
        return devices
    }

    func save(_ devices: [WiFiDevice]) throws {
        try KeychainHelper.saveWiFiDevices(JSONEncoder().encode(devices))
    }
}
