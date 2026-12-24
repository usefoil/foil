import AVFAudio
import CoreWLAN
import CryptoKit
import Foundation
import Network
import Observation
import OSLog
import SystemConfiguration

@MainActor @Observable
final class WiFiDictationServer {
    struct Approval: Identifiable {
        let id: UUID
        let request: WiFiJoin
    }

    private(set) var invitation: WiFiInvitation?
    private(set) var expires: Date?
    private(set) var pending: Approval?
    private(set) var devices: [WiFiDevice] = []
    let activity: DictationActivity
    @ObservationIgnored private var health: [UUID: WiFiReply.State] = [:]
    private(set) var lastSeen: [UUID: Date] = [:]
    private(set) var status = "Off"
    private(set) var completed = 0
    private(set) var lastTranscription: Date?
    private(set) var isRunning = false
    private(set) var sharingRequested = false
    private(set) var resumeOnLaunch = false
    static let resumeKey = "foil.iphone.resumeSharing.v1"
    private static let log = Logger(subsystem: "com.neonwatty.Foil", category: "iPhoneDictation")
    private let preferences: UserDefaults?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var recovery: Task<Void, Never>?
    @ObservationIgnored private var healthCheck: Task<Void, Never>?
    private let networkAddress: () -> IPv4Address?
    private(set) var inviteID: UUID?
    private(set) var readyDevices: Set<UUID> = []

    private var failedRevocations: Set<UUID> = []
    private let store: WiFiDeviceStoring
    private let loopback: Bool
    @ObservationIgnored private var address: IPv4Address?
    @ObservationIgnored private var model: (@MainActor () -> WiFiDictationModel?)?
    @ObservationIgnored private var listeners: [UUID: NWListener] = [:]
    @ObservationIgnored private var clients: [UUID: (owner: UUID, pipe: WiFiPipe)] = [:]
    @ObservationIgnored private var processing: UUID?
    @ObservationIgnored private var expiration: Task<Void, Never>?
    @ObservationIgnored private var decision: CheckedContinuation<Bool, Never>?

    init(store: WiFiDeviceStoring = WiFiDeviceStore(), loopback: Bool = false,
         preferences: UserDefaults? = nil, networkAddress: (() -> IPv4Address?)? = nil) {
        self.store = store
        self.loopback = loopback
        self.preferences = preferences
        activity = DictationActivity(preferences: preferences)
        self.networkAddress = networkAddress ?? { loopback ? IPv4Address("192.168.1.1") : Self.wifiAddress() }
        resumeOnLaunch = preferences?.bool(forKey: Self.resumeKey) ?? false
    }

    var canEnableResume: Bool { !devices.isEmpty && failedRevocations.isEmpty }

    func setResumeOnLaunch(_ enabled: Bool, model: @escaping @MainActor () -> WiFiDictationModel?) {
        guard enabled else { saveResumePreference(false); return }
        guard failedRevocations.isEmpty, loadDevices(), canEnableResume else { return }
        saveResumePreference(true)
        requestApprovedSharing(model: model)
    }

    private func saveResumePreference(_ enabled: Bool) {
        guard resumeOnLaunch != enabled else { return }
        resumeOnLaunch = enabled
        preferences?.set(enabled, forKey: Self.resumeKey)
    }

    func restoreIfEnabled(model: @escaping @MainActor () -> WiFiDictationModel?) {
        guard resumeOnLaunch, !sharingRequested, failedRevocations.isEmpty, loadDevices() else { return }
        guard !devices.isEmpty else {
            Self.log.notice("No approved iPhones. Pair an iPhone before resuming sharing")
            saveResumePreference(false)
            return
        }
        requestApprovedSharing(model: model)
    }

    private func requestApprovedSharing(model: @escaping @MainActor () -> WiFiDictationModel?) {
        guard !sharingRequested else { return }
        self.model = model
        sharingRequested = true
        Self.log.notice("Resuming local sharing for approved iPhones")
        watchNetwork()
        reconcile()
    }

    // A change of Wi-Fi address invalidates the listener and any open QR code.
    // Never regenerate an invitation or turn on sharing from a network event.
    func reconcile(afterWake: Bool = false) {
        guard sharingRequested, failedRevocations.isEmpty else { return }
        let current = networkAddress()
        if isRunning && (afterWake || address != current || model?() == nil) { suspendListeners() }
        guard !isRunning, healthCheck == nil else { return }
        guard let current else { status = "Waiting for private Wi-Fi"; return }
        guard let active = model?() else { status = "Waiting for local Whisper"; return }
        status = "Checking local Whisper…"
        healthCheck = Task { @MainActor [weak self] in
            let healthy = await active.healthy()
            guard let self, !Task.isCancelled else { return }
            self.healthCheck = nil
            guard self.sharingRequested, healthy, self.model?()?.name == active.name,
                  self.networkAddress() == current else {
                self.status = "Waiting for Wi-Fi and local Whisper"
                return
            }
            self.openListeners(on: current)
        }
    }

    private func watchNetwork() {
        guard !loopback else { return }
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.reconcile() }
        }
        monitor.start(queue: .main)
        // DHCP renewal and a late model startup need not change NWPath status.
        recovery = Task { @MainActor [weak self] in
            while self != nil {
                let delay = self?.isRunning == true ? 15 : 5
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.reconcile()
            }
        }
    }

    @discardableResult
    func loadDevices() -> Bool {
        guard !isRunning else { return true }
        do { devices = try store.load(); return true }
        catch { status = "Couldn’t read approved iPhones. Check Keychain access."; return false }
    }

    func start(model: @escaping @MainActor () -> WiFiDictationModel?) {
        guard !sharingRequested else { return }
        guard failedRevocations.isEmpty else {
            status = "Retry the failed revocation before enabling sharing."
            return
        }
        guard model() != nil else {
            status = "Start local Whisper in Transcription first."
            return
        }
        guard loadDevices() else { return }
        self.model = model
        sharingRequested = true
        watchNetwork()
        guard let address = networkAddress() else {
            status = "Waiting for private Wi-Fi"
            return
        }
        openListeners(on: address)
    }

    private func openListeners(on address: IPv4Address) {
        self.address = address
        isRunning = true
        status = devices.isEmpty ? "Ready to pair" : "Starting…"
        do {
            for device in devices {
                try listen(id: device.id, port: device.port, key: device.key)
            }
        } catch { fail() }
    }

    func invite(lifetime: TimeInterval = 120) {
        guard isRunning, inviteID == nil, devices.count < 8, model?() != nil else { return }
        let id = UUID()
        inviteID = id
        status = "Creating invitation…"
        expires = Date().addingTimeInterval(lifetime)
        expiration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(lifetime)) } catch { return }
            guard let self, self.inviteID == id else { return }
            self.cancelInvitation()
            self.status = "Invitation expired. Pair again."
        }
        do { try listen(id: id, port: 0, key: Self.newKey()) }
        catch { cancelInvitation(); status = "Couldn’t open pairing. Check Wi-Fi." }
    }

    private static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    func decide(_ id: UUID, allow: Bool) {
        guard pending?.id == id, let decision else { return }
        self.decision = nil
        decision.resume(returning: allow && (expires ?? .distantPast) > Date())
    }

    func cancelInvitation() {
        guard let id = inviteID else { return }
        inviteID = nil
        expiration?.cancel()
        expiration = nil
        expires = nil
        invitation = nil
        pending = nil
        decision?.resume(returning: false)
        decision = nil
        disconnect(id)
        status = "Sharing on"
    }

    func nameError(_ proposed: String, for id: UUID) -> String? {
        let name = proposed.trimmingCharacters(in: .whitespaces)
        guard WiFiJoin(name: name, number: 100000).isValid else { return "Use 1–40 characters on one line." }
        guard WiFiDevice.availableName(name, among: devices.filter { $0.id != id }) == name else {
            return "Another iPhone already has this name."
        }
        return nil
    }

    func rename(_ id: UUID, to proposed: String) throws {
        guard let index = devices.firstIndex(where: { $0.id == id }),
              nameError(proposed, for: id) == nil, try store.load() == devices else {
            throw WiFiWireError.invalidPairing
        }
        var updated = devices
        updated[index].name = proposed.trimmingCharacters(in: .whitespaces)
        try store.save(updated)
        devices = updated
    }

    func revoke(_ id: UUID) {
        guard devices.contains(where: { $0.id == id }) else { return }
        let remaining = devices.filter { $0.id != id }
        disconnect(id)
        do {
            try store.save(remaining)
            devices = remaining
            if remaining.isEmpty { saveResumePreference(false) }
            failedRevocations.remove(id)
            lastSeen[id] = nil
            health[id] = nil
            activity.remove(id)
            status = isRunning ? "Access revoked" : "Off"
        } catch {
            failedRevocations.insert(id)
            disableSharing()
            status = "Sharing stopped. Couldn’t save revocation. Retry before enabling."
        }
    }

    func disableSharing() {
        saveResumePreference(false)
        stop()
    }

    // App shutdown preserves the opt-in. Explicit Off always uses disableSharing.
    func stop() {
        sharingRequested = false
        monitor?.cancel()
        monitor = nil
        recovery?.cancel()
        recovery = nil
        healthCheck?.cancel()
        healthCheck = nil
        suspendListeners()
        model = nil
        status = "Off"
    }

    private func suspendListeners() {
        cancelInvitation()
        for id in Array(listeners.keys) { disconnect(id) }
        health.removeAll()
        address = nil
        isRunning = false
    }

    private func disconnect(_ id: UUID) {
        listeners.removeValue(forKey: id)?.cancel()
        readyDevices.remove(id)
        for (clientID, client) in clients where client.owner == id {
            client.pipe.close()
            clients[clientID] = nil
        }
    }

    private func fail() {
        suspendListeners()
        status = "Reconnecting. Check Wi-Fi and Local Network access."
    }

    // Every approved device has its own TLS-PSK listener. The invitation port
    // understands only a small join message and never accepts audio.
    private func listen(id: UUID, port: UInt16, key: Data, retries: Int = 3) throws {
        guard let address, let localPort = NWEndpoint.Port(rawValue: port) else { throw WiFiWireError.unavailable }
        let parameters = WiFiPipe.parameters(key: key, interface: loopback ? .loopback : .wifi)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(loopback ? .loopback : address), port: localPort)
        parameters.allowLocalEndpointReuse = true
        let server = try NWListener(using: parameters)
        if !loopback, inviteID != id, devices.contains(where: { $0.id == id }) {
            server.service = .init(name: FoilBonjour.name(for: key), type: FoilBonjour.type, domain: "local.")
        }
        listeners[id] = server
        server.stateUpdateHandler = { [weak self, weak server] state in
            Task { @MainActor in
                guard let self, let server, self.listeners[id] === server else { return }
                switch state {
                case .ready:
                    guard let port = server.port else { self.fail(); return }
                    if self.inviteID == id {
                        guard let endpoint = try? WiFiPairing(address: address.debugDescription,
                                                               port: port.rawValue, key: key) else { self.fail(); return }
                        self.invitation = WiFiInvitation(endpoint: endpoint)
                        self.status = "Waiting for iPhone"
                    } else {
                        self.readyDevices.insert(id)
                        self.status = "Sharing on"
                        Self.log.notice("Approved iPhone listener ready")
                    }
                case .failed(.posix(.EADDRINUSE)), .waiting(.posix(.EADDRINUSE)):
                    // Network.framework releases the previous listener asynchronously.
                    guard port != 0 else { self.fail(); return }
                    server.stateUpdateHandler = nil
                    server.cancel()
                    try? await Task.sleep(for: .milliseconds(350))
                    guard self.listeners[id] === server else { return }
                    // A different process may now own the saved port. Keep the
                    // approval and advertise a new port until the next rebind.
                    do {
                        try self.listen(id: id, port: retries > 0 ? port : 0, key: key, retries: max(0, retries - 1))
                    } catch { self.fail() }
                case .failed, .cancelled, .waiting: self.fail()
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self, weak server] connection in
            Task { @MainActor in
                guard let self, let server, self.listeners[id] === server, self.clients.count < 8,
                      case .hostPort(.ipv4(let peer), _) = connection.endpoint,
                      self.loopback ? peer == .loopback : WiFiPairing.isPrivate(peer) else { connection.cancel(); return }
                await self.serve(connection, owner: id)
            }
        }
        server.start(queue: .main)
    }

    private func serve(_ connection: NWConnection, owner: UUID) async {
        let id = UUID()
        let pipe = WiFiPipe(connection)
        clients[id] = (owner, pipe)
        defer {
            pipe.close()
            clients[id] = nil
            if processing == id { processing = nil }
        }
        var attempt: (request: UUID, started: Date)?
        do {
            try await pipe.open()
            pipe.armTimeout(15)
            if owner == inviteID {
                try await pair(pipe, owner: owner)
                return
            }
            guard devices.contains(where: { $0.id == owner }) else { return }
            let frame = try await pipe.receive(limit: WiFiPipe.maxAudio + WiFiActivityFrame.overhead)
            guard clients[id] != nil else { return }
            let identify = frame == WiFiActivityFrame.identify
            let (request, audio) = try WiFiActivityFrame.decode(identify ? Data() : frame)
            let started = Date()
            if !audio.isEmpty { attempt = (request, started) }
            let previous = lastSeen[owner]
            lastSeen[owner] = started
            var reply = WiFiReply(state: .unavailable)
            if let active = model?() {
                if audio.isEmpty {
                    if await active.healthy(), model?()?.name == active.name,
                       let phone = devices.first(where: { $0.id == owner }) {
                        reply = WiFiReply(
                            state: .ready,
                            computerName: SCDynamicStoreCopyComputerName(nil, nil) as String?,
                            modelName: ManagedLocalPresentation.name(for: active.name),
                            phoneName: phone.name, phoneTag: phone.tag, activityVersion: 1,
                            identificationRequest: identify ? request : nil
                        )
                    }
                } else if processing != nil {
                    reply = WiFiReply(state: .busy)
                } else {
                    processing = id
                    pipe.armTimeout(120)
                    status = "Transcribing on this Mac…"
                    reply = await Self.transcribe(audio, model: active)
                }
            }
            guard clients[id] != nil else { return }
            try await pipe.send(JSONEncoder().encode(reply))
            guard clients[id] != nil else { return }
            if audio.isEmpty {
                // Routine polling must not push dictations out of recent activity.
                if identify || health[owner] != reply.state || started.timeIntervalSince(previous ?? .distantPast) > 90 {
                    let event: DictationActivity.Event = identify ? .identified : .ready
                    activity.record(reply.state == .ready ? event : .unavailable, phone: owner, request: request)
                }
                health[owner] = reply.state
            } else {
                let event: DictationActivity.Event
                switch reply.state {
                case .complete: event = .returned; completed += 1; lastTranscription = Date()
                case .noSpeech: event = .noSpeech
                case .busy: event = .busy
                case .unavailable, .ready: event = .unavailable
                }
                activity.record(event, phone: owner, request: request, started: started)
            }
            guard processing == nil || processing == id else { return }
            switch reply.state {
            case .ready:
                if status != "iPhone connected" { Self.log.notice("Sent ready response to approved iPhone") }
                status = "iPhone connected"
            case .complete: status = "Transcript returned"
            case .noSpeech: status = "No speech detected"
            case .unavailable: status = "Check the local model or recording."
            case .busy: break
            }
        } catch {
            if let attempt, devices.contains(where: { $0.id == owner }) {
                activity.record(.disconnected, phone: owner, request: attempt.request, started: attempt.started)
            }
            if processing == id && clients[id] != nil { status = "iPhone disconnected" }
        }
    }

    private func pair(_ pipe: WiFiPipe, owner: UUID) async throws {
        let data = try await pipe.receive(limit: 512)
        let join = try JSONDecoder().decode(WiFiJoin.self, from: data)
        guard join.isValid, inviteID == owner, pending == nil, let address else { return }
        let approval = Approval(id: UUID(), request: join)
        pending = approval
        invitation = nil
        status = "Compare the numbers before allowing access"
        pipe.armTimeout(125)
        // There is no second client frame. Detect cancellation while the
        // Mac user is deciding, so a closed phone cannot leave a stale prompt.
        Task { [weak self] in
            _ = try? await pipe.receive(limit: 0)
            guard let self, self.inviteID == owner, self.pending?.id == approval.id,
                  self.decision != nil else { return }
            self.cancelInvitation()
        }
        let allowed = await withCheckedContinuation { decision = $0 }
        guard inviteID == owner else { return }
        defer { if inviteID == owner { cancelInvitation() } }
        guard allowed else {
            try await pipe.send(JSONEncoder().encode(WiFiDecision(credential: nil)))
            return
        }
        guard let active = model?(), await active.healthy() else {
            if inviteID == owner {
                cancelInvitation()
                status = "Local Whisper unavailable. Check Transcription and pair again."
            }
            return
        }
        guard inviteID == owner else { return }
        let id = approval.id
        let key = Self.newKey()
        var saved = false
        defer { if !saved { disconnect(id) } }
        try listen(id: id, port: 0, key: key)
        for _ in 0..<50 where inviteID == owner && !readyDevices.contains(id) {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard inviteID == owner, readyDevices.contains(id), let port = listeners[id]?.port,
              (expires ?? .distantPast) > Date(), model?() != nil else { return }
        let credential = try WiFiPairing(address: address.debugDescription, port: port.rawValue, key: key)
        let device = WiFiDevice(id: id, name: WiFiDevice.availableName(join.name, among: devices), approved: Date(), port: port.rawValue, key: key)
        do { try store.save(devices + [device]) }
        catch {
            cancelInvitation()
            status = "Couldn’t save the iPhone in Keychain. Pair again."
            return
        }
        devices.append(device)
        if !loopback {
            listeners[id]?.service = .init(name: FoilBonjour.name(for: key), type: FoilBonjour.type, domain: "local.")
        }
        saved = true
        do {
            try await pipe.send(JSONEncoder().encode(WiFiDecision(credential: credential.code)))
        } catch { revoke(device.id) }
    }

    private nonisolated static func transcribe(_ audio: Data, model: WiFiDictationModel) async -> WiFiReply {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("foil-wifi-\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try audio.write(to: url, options: .withoutOverwriting)
            let file = try AVAudioFile(forReading: url)
            // Allow two seconds for recorder scheduling and AAC padding at the cutoff.
            guard file.length > 0, file.processingFormat.channelCount <= 2,
                  Double(file.length) / file.processingFormat.sampleRate <= AudioRecorder.defaultMaxRecordingDuration + 2 else {
                return WiFiReply(state: .unavailable)
            }
            let text = try await model.transcribe(url)
            guard text.utf8.count <= 32000 else { return WiFiReply(state: .unavailable) }
            return text.isEmpty ? WiFiReply(state: .noSpeech) : WiFiReply(state: .complete, text: text)
        } catch { return WiFiReply(state: .unavailable) }
    }

    private static func wifiAddress() -> IPv4Address? {
        guard let name = CWWiFiClient.shared().interface()?.interfaceName else { return nil }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard String(cString: item.ifa_name) == name, let socket = item.ifa_addr,
                  socket.pointee.sa_family == AF_INET else { continue }
            let addr = socket.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard let ip = IPv4Address(withUnsafeBytes(of: addr) { Data($0) }) else { continue }
            if WiFiPairing.isPrivate(ip) { return ip }
        }
        return nil
    }
}
