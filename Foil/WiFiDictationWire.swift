import Foundation
import Network
import Security
import CryptoKit

// Keep this small wire contract identical in foil and foil-ios. One request per
// mutually authenticated connection. The pairing secret never goes on the wire.
struct WiFiPairing: Equatable, Sendable {
    let address: String
    let port: UInt16
    let key: Data

    var code: String { "foil2:\(address):\(port):\(key.base64EncodedString())" }

    init(address: String, port: UInt16, key: Data) throws {
        guard let ip = IPv4Address(address), Self.isPrivate(ip), port > 0, key.count == 32 else {
            throw WiFiWireError.invalidPairing
        }
        self.address = address
        self.port = port
        self.key = key
    }

    init(code: String) throws {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "foil2", let port = UInt16(parts[2]),
              let key = Data(base64Encoded: String(parts[3])) else { throw WiFiWireError.invalidPairing }
        try self.init(address: String(parts[1]), port: port, key: key)
    }

    static func isPrivate(_ ip: IPv4Address) -> Bool {
        let bytes = ip.rawValue
        return bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
            || (bytes[0] == 192 && bytes[1] == 168)
    }
}

// Existing pairings can both locate the same Bonjour service without publishing
// a device name, account, invitation or pairing credential. The name is only a
// locator. The connection still has to complete the original TLS-PSK handshake.
enum FoilBonjour {
    static let type = "_foil-dict._tcp"

    static func name(for key: Data) -> String {
        let tag = HMAC<SHA256>.authenticationCode(
            for: Data("foil.bonjour.v1".utf8), using: SymmetricKey(data: key)
        )
        return "foil-" + tag.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// An invitation can only reach a short-lived approval listener. It is never
// accepted by a transcription listener or stored as an approved device.
struct WiFiInvitation: Equatable, Sendable {
    let endpoint: WiFiPairing
    var code: String { "foil-invite:" + endpoint.code }

    init(endpoint: WiFiPairing) { self.endpoint = endpoint }

    init(code: String) throws {
        let input = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "foil-invite:"
        guard input.hasPrefix(prefix), input.utf8.count <= 160 else { throw WiFiWireError.invalidPairing }
        endpoint = try WiFiPairing(code: String(input.dropFirst(prefix.count)))
    }
}

struct WiFiJoin: Codable, Equatable, Sendable {
    let name: String
    let number: Int

    init(name: String, number: Int = Int.random(in: 100000...999999)) {
        self.name = name
        self.number = number
    }

    var isValid: Bool {
        (100000...999999).contains(number) && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && name.count <= 40 && name.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
            }
    }
}

struct WiFiDecision: Codable, Sendable {
    let credential: String?
}

enum WiFiWireError: Error { case invalidPairing, unavailable, invalidFrame, denied, noSpeech }

struct WiFiReply: Codable {
    enum State: String, Codable { case ready, complete, noSpeech, busy, unavailable }
    let state: State
    var text: String?
    // Optional so previously paired builds can still perform a health check.
    var computerName: String?
    var modelName: String?
    var phoneName: String?
    var phoneTag: String?
    var activityVersion: Int?
    var identificationRequest: UUID?
}

// Negotiate the optional envelope with a ready reply. An older phone still
// sends raw audio. Only the authenticated listener determines device identity.
@MainActor
enum WiFiActivityFrame {
    static let identify = Data("FOIL-ID/1".utf8)
    static let prefix = Data("FOIL-AUDIO/1:".utf8)
    static let overhead = prefix.count + 36

    static func tag(_ audio: Data, request: UUID) throws -> Data {
        guard !audio.isEmpty, audio.count <= WiFiPipe.maxAudio else { throw WiFiWireError.invalidFrame }
        return prefix + Data(request.uuidString.utf8) + audio
    }

    static func decode(_ data: Data) throws -> (UUID, Data) {
        guard data.starts(with: prefix) else {
            guard data.count <= WiFiPipe.maxAudio else { throw WiFiWireError.invalidFrame }
            return (UUID(), data)
        }
        guard data.count > overhead, data.count - overhead <= WiFiPipe.maxAudio,
              let id = UUID(uuidString: String(decoding: data.dropFirst(prefix.count).prefix(36), as: UTF8.self))
        else { throw WiFiWireError.invalidFrame }
        return (id, Data(data.dropFirst(overhead)))
    }
}

// TLS-PSK with a random 256-bit secret shared out of band. Require the PSK
// suite on both sides before accepting any application bytes.
@MainActor
final class WiFiPipe {
    static let maxAudio = 4 * 1024 * 1024
    static let maxReply = 256 * 1024
    private static let suite = tls_ciphersuite_t(rawValue: 0x00A8)! // TLS_PSK_WITH_AES_128_GCM_SHA256
    private let connection: NWConnection
    private var timer: Task<Void, Never>?
    private var ready: CheckedContinuation<Void, Error>?
    private var closed = false

    static func parameters(key: Data, interface: NWInterface.InterfaceType = .wifi) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, suite)
        sec_protocol_options_add_pre_shared_key(options,
            key.withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData,
            Data("foil-wifi-v2".utf8).withUnsafeBytes { DispatchData(bytes: $0) } as __DispatchData)
        let params = NWParameters(tls: tls, tcp: .init())
        params.requiredInterfaceType = interface
        params.includePeerToPeer = false
        return params
    }

    init(_ connection: NWConnection) { self.connection = connection }

    func open(timeout: Int = 10) async throws {
        try Task.checkCancellation()
        guard !closed else { throw WiFiWireError.unavailable }
        armTimeout(timeout)
        try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            connection.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.update(state) }
            }
            connection.start(queue: .main)
        }
    }

    private func update(_ state: NWConnection.State) {
        switch state {
        case .ready:
            guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                  sec_protocol_metadata_get_negotiated_tls_ciphersuite(metadata.securityProtocolMetadata) == Self.suite else {
                close()
                return
            }
            ready?.resume()
            ready = nil
        case .failed, .cancelled, .waiting(.posix(.ECONNREFUSED)): close()
        default: break
        }
    }

    func armTimeout(_ seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.close()
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        timer?.cancel()
        connection.cancel()
        ready?.resume(throwing: WiFiWireError.unavailable)
        ready = nil
    }

    func send(_ data: Data) async throws {
        guard !closed else { throw WiFiWireError.unavailable }
        var length = UInt32(data.count).bigEndian
        let frame = withUnsafeBytes(of: &length) { Data($0) } + data
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    func receive(limit: Int) async throws -> Data {
        let header = try await read(4)
        let count = header.reduce(0) { ($0 << 8) | Int($1) }
        guard count <= limit else { throw WiFiWireError.invalidFrame }
        return count == 0 ? Data() : try await read(count)
    }

    private func read(_ count: Int) async throws -> Data {
        var result = Data()
        while result.count < count {
            guard !closed else { throw WiFiWireError.unavailable }
            let remaining = count - result.count
            let bytes: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 65536)) { data, _, _, error in
                    guard error == nil, let data, !data.isEmpty else {
                        continuation.resume(throwing: WiFiWireError.unavailable)
                        return
                    }
                    continuation.resume(returning: data)
                }
            }
            result.append(bytes)
        }
        return result
    }

    static func join(_ invitation: WiFiInvitation, request: WiFiJoin, loopback: Bool = false) async throws -> WiFiPairing {
        guard request.isValid else { throw WiFiWireError.invalidPairing }
        let data = try await exchange(JSONEncoder().encode(request), pairing: invitation.endpoint,
                                      timeout: 125, limit: 512, loopback: loopback, discover: false)
        guard let code = try JSONDecoder().decode(WiFiDecision.self, from: data).credential else {
            throw WiFiWireError.denied
        }
        let approved = try WiFiPairing(code: code)
        guard approved.address == invitation.endpoint.address, approved.key != invitation.endpoint.key else {
            throw WiFiWireError.invalidPairing
        }
        return approved
    }

    static func request(_ audio: Data, pairing: WiFiPairing, loopback: Bool = false) async throws -> WiFiReply {
        let result = try await exchange(audio, pairing: pairing, timeout: audio.isEmpty || audio == WiFiActivityFrame.identify ? 8 : 120,
                                        limit: maxReply, loopback: loopback, discover: !loopback)
        return try JSONDecoder().decode(WiFiReply.self, from: result)
    }

    // Only approved requests use discovery. Never route a pending invitation
    // elsewhere, and never resend a frame after a response is lost.
    private static var lastPeer: (service: String, endpoint: NWEndpoint)?

    private static func exchange(_ audio: Data, pairing: WiFiPairing, timeout: Int, limit: Int,
                                 loopback: Bool, discover: Bool) async throws -> Data {
        guard audio.count <= maxAudio + (audio.starts(with: WiFiActivityFrame.prefix) ? WiFiActivityFrame.overhead : 0),
              let port = NWEndpoint.Port(rawValue: pairing.port) else {
            throw WiFiWireError.invalidFrame
        }
        guard let ip = IPv4Address(pairing.address) else { throw WiFiWireError.invalidPairing }
        let direct = NWEndpoint.hostPort(host: .ipv4(loopback ? .loopback : ip), port: port)
        let pipe: WiFiPipe
        if discover {
            let service = FoilBonjour.name(for: pairing.key)
            let preferred = lastPeer.flatMap { $0.service == service ? $0.endpoint : nil } ?? direct
            let endpoint = NWEndpoint.service(name: service, type: FoilBonjour.type, domain: "local.", interface: nil)
            let candidates = preferred == direct ? [direct, endpoint] : [preferred, endpoint, direct]
            pipe = try await firstAvailable(candidates) { candidate in
                let connected = try await connect(candidate, key: pairing.key, loopback: false, timeout: candidate == endpoint ? 7 : 2)
                guard case .hostPort(.ipv4(let address), let port) = connected.connection.currentPath?.remoteEndpoint,
                      WiFiPairing.isPrivate(address) else {
                    connected.close()
                    throw WiFiWireError.unavailable
                }
                lastPeer = (service, .hostPort(host: .ipv4(address), port: port))
                return connected
            }
        } else {
            pipe = try await connect(direct, key: pairing.key, loopback: loopback, timeout: 10)
        }
        return try await withTaskCancellationHandler {
            defer { pipe.close() }
            try Task.checkCancellation()
            pipe.armTimeout(timeout)
            try await pipe.send(audio)
            return try await pipe.receive(limit: limit)
        } onCancel: {
            Task { @MainActor in pipe.close() }
        }
    }

    static func firstAvailable<T>(_ endpoints: [NWEndpoint],
                                  connect: (NWEndpoint) async throws -> T) async throws -> T {
        for endpoint in endpoints {
            try Task.checkCancellation()
            do { return try await connect(endpoint) }
            catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation() }
        }
        throw WiFiWireError.unavailable
    }

    private static func connect(_ endpoint: NWEndpoint, key: Data, loopback: Bool, timeout: Int) async throws -> WiFiPipe {
        let options = parameters(key: key, interface: loopback ? .loopback : .wifi)
        (options.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let pipe = WiFiPipe(NWConnection(to: endpoint, using: options))
        return try await withTaskCancellationHandler {
            do {
                try await pipe.open(timeout: timeout)
                try Task.checkCancellation()
                return pipe
            } catch {
                pipe.close()
                throw error
            }
        } onCancel: {
            Task { @MainActor in pipe.close() }
        }
    }
}
