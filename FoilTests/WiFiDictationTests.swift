import AVFAudio
import Foundation
import Network
import XCTest
@testable import Foil

@MainActor
final class WiFiDictationTests: XCTestCase {
    func testPairingRequiresPrivateAddressAndFullKey() throws {
        let key = Data(repeating: 1, count: 32)
        let pair = try WiFiPairing(address: "192.168.1.10", port: 45678, key: key)
        XCTAssertEqual(try WiFiPairing(code: pair.code), pair)
        for host in ["example.org", "127.0.0.1", "0.0.0.0", "172.32.0.1", "8.8.8.8"] {
            XCTAssertThrowsError(try WiFiPairing(address: host, port: 45678, key: key))
        }
        XCTAssertThrowsError(try WiFiPairing(address: "10.1.2.3", port: 0, key: key))
        XCTAssertThrowsError(try WiFiPairing(address: "10.1.2.3", port: 1234, key: Data()))
    }

    func testServerRefusesMissingManagedModel() {
        let server = WiFiDictationServer()
        server.start { nil }
        XCTAssertFalse(server.isRunning)
        XCTAssertNil(server.invitation)
    }

    func testAuthenticatedRoundTripAndWrongKeyRejection() async throws {
        let key = Data(repeating: 31, count: 32)
        let listener = try NWListener(using: WiFiPipe.parameters(key: key, interface: .loopback))
        defer { listener.cancel() }
        let ready = expectation(description: "Listener ready")
        listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            Task { @MainActor in
                let pipe = WiFiPipe(connection)
                defer { pipe.close() }
                do {
                    try await pipe.open(timeout: 3)
                    let data = try await pipe.receive(limit: 1024)
                    try await pipe.send(data)
                } catch { }
            }
        }
        listener.start(queue: .main)
        await fulfillment(of: [ready], timeout: 4)
        let port = try XCTUnwrap(listener.port)
        func client(_ secret: Data) -> WiFiPipe {
            WiFiPipe(NWConnection(host: .ipv4(.loopback), port: port,
                using: WiFiPipe.parameters(key: secret, interface: .loopback)))
        }
        let invalid = client(Data(repeating: 22, count: 32))
        defer { invalid.close() }
        do {
            try await invalid.open(timeout: 3)
            XCTFail("Incorrect key authenticated")
        } catch {}
        let correct = client(key)
        defer { correct.close() }
        try await correct.open(timeout: 3)
        let payload = Data("fixture".utf8)
        try await correct.send(payload)
        let response = try await correct.receive(limit: 1024)
        XCTAssertEqual(response, payload)

        let oversized = client(key)
        defer { oversized.close() }
        try await oversized.open(timeout: 3)
        try await oversized.send(Data(repeating: 1, count: 1025))
        do {
            _ = try await oversized.receive(limit: 2048)
            XCTFail("Server echoed an oversized request")
        } catch {}
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw WiFiWireError.unavailable
    }

    private func startPair(_ server: WiFiDictationServer, name: String) async throws -> (UUID, Task<WiFiPairing, Error>) {
        server.invite()
        try await waitUntil { server.invitation != nil }
        let invitation = try XCTUnwrap(server.invitation)
        let join = WiFiJoin(name: name)
        let result = Task { try await WiFiPipe.join(invitation, request: join, loopback: true) }
        try await waitUntil { server.pending != nil }
        let pending = try XCTUnwrap(server.pending)
        XCTAssertNil(server.invitation)
        XCTAssertEqual(pending.request, join)
        return (pending.id, result)
    }

    func testInvitationScopeExpiryAndDenial() async throws {
        let store = MemoryDeviceStore()
        let server = WiFiDictationServer(store: store, loopback: true)
        defer { server.stop() }
        server.start { Self.fakeModel }
        server.invite(lifetime: 0.5)
        try await waitUntil { server.invitation != nil }
        let invitation = try XCTUnwrap(server.invitation)
        XCTAssertThrowsError(try WiFiPairing(code: invitation.code))
        XCTAssertThrowsError(try WiFiInvitation(code: invitation.endpoint.code))
        XCTAssertEqual(try WiFiInvitation(code: invitation.code), invitation)
        do {
            _ = try await WiFiPipe.request(Data("audio".utf8), pairing: invitation.endpoint, loopback: true)
            XCTFail("Invitation accepted audio")
        } catch {}
        try await waitUntil { server.inviteID == nil }
        XCTAssertNil(server.pending)
        let (id, response) = try await startPair(server, name: "Test iPhone")
        server.decide(UUID(), allow: true)
        XCTAssertTrue(store.saved.isEmpty)
        server.decide(id, allow: false)
        do {
            _ = try await response.value
            XCTFail("Denied phone received a credential")
        } catch WiFiWireError.denied {}
        XCTAssertTrue(store.saved.isEmpty)
        XCTAssertTrue(server.devices.isEmpty)
        XCTAssertEqual(server.completed, 0)
    }

    func testCanceledRequestAndStaleApprovalNeverAuthorize() async throws {
        let store = MemoryDeviceStore()
        let server = WiFiDictationServer(store: store, loopback: true)
        defer { server.stop() }
        server.start { Self.fakeModel }
        let (id, reply) = try await startPair(server, name: "Phone")
        reply.cancel()
        try await waitUntil { server.pending == nil && server.inviteID == nil }
        server.decide(id, allow: true)
        XCTAssertTrue(store.saved.isEmpty)
        let (next, pending) = try await startPair(server, name: "Different phone")
        server.stop()
        server.decide(next, allow: true)
        do {
            _ = try await pending.value
            XCTFail("Granted a credential after stop")
        } catch {}
        XCTAssertTrue(store.saved.isEmpty)
    }

    func testIndependentRevocationAndRememberedDevices() async throws {
        let store = MemoryDeviceStore()
        let server = WiFiDictationServer(store: store, loopback: true)
        defer { server.stop() }
        var active: WiFiDictationModel? = Self.fakeModel
        server.start { active }
        let (firstID, firstReply) = try await startPair(server, name: "First")
        server.decide(firstID, allow: true)
        let first = try await firstReply.value
        let (secondID, secondReply) = try await startPair(server, name: "Second")
        server.decide(secondID, allow: true)
        let second = try await secondReply.value
        XCTAssertNotEqual(first.key, second.key)
        XCTAssertEqual(store.saved.count, 2)
        let before = try await WiFiPipe.request(Data(), pairing: first, loopback: true)
        XCTAssertEqual(before.state, .ready)
        XCTAssertEqual(before.modelName, "Fixture")
        XCTAssertNil(before.text)
        active = nil
        let missing = try await WiFiPipe.request(Data(), pairing: second, loopback: true)
        XCTAssertEqual(missing.state, .unavailable)
        XCTAssertNil(missing.modelName)
        XCTAssertNil(missing.computerName)
        active = Self.fakeModel
        server.revoke(firstID)
        XCTAssertEqual(store.saved.map(\.id), [secondID])
        do {
            _ = try await WiFiPipe.request(Data(), pairing: first, loopback: true)
            XCTFail("Revoked phone still connected")
        } catch {}
        let remaining = try await WiFiPipe.request(Data(), pairing: second, loopback: true)
        XCTAssertEqual(remaining.state, .ready)
        server.stop()
        XCTAssertFalse(server.isRunning)
        let restored = WiFiDictationServer(store: store, loopback: true)
        defer { restored.stop() }
        XCTAssertFalse(restored.isRunning)
        restored.start { Self.fakeModel }
        try await waitUntil { restored.readyDevices.contains(secondID) }
        let after = try await WiFiPipe.request(Data(), pairing: second, loopback: true)
        XCTAssertEqual(after.state, .ready)
        store.failWrites = true
        restored.revoke(secondID)
        XCTAssertFalse(restored.isRunning)
        XCTAssertTrue(restored.readyDevices.isEmpty)
        XCTAssertTrue(restored.status.contains("Retry"))
        XCTAssertFalse(restored.canEnableResume)
        restored.setResumeOnLaunch(true) { Self.fakeModel }
        XCTAssertFalse(restored.resumeOnLaunch)
        XCTAssertFalse(restored.sharingRequested)
        restored.start { Self.fakeModel }
        XCTAssertFalse(restored.isRunning)
        store.failWrites = false
        restored.revoke(secondID)
        XCTAssertTrue(store.saved.isEmpty)
    }

    func testResumeRequiresApprovalAndClearsAfterLastRevocation() async throws {
        let suite = "Foil.WiFiQA." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(true, forKey: WiFiDictationServer.resumeKey)
        let server = WiFiDictationServer(store: MemoryDeviceStore(), loopback: true, preferences: preferences)
        defer { server.stop() }
        server.restoreIfEnabled { Self.fakeModel }
        XCTAssertFalse(server.sharingRequested)
        XCTAssertFalse(server.canEnableResume)
        XCTAssertFalse(preferences.bool(forKey: WiFiDictationServer.resumeKey))
        server.start { Self.fakeModel }
        let (id, result) = try await startPair(server, name: "New approval")
        server.decide(id, allow: true)
        _ = try await result.value
        XCTAssertTrue(server.canEnableResume)
        server.setResumeOnLaunch(true) { Self.fakeModel }
        XCTAssertTrue(preferences.bool(forKey: WiFiDictationServer.resumeKey))
        server.revoke(id)
        XCTAssertTrue(server.readyDevices.isEmpty)
        XCTAssertFalse(server.canEnableResume)
        XCTAssertFalse(preferences.bool(forKey: WiFiDictationServer.resumeKey))
    }

    func testResumeFromOffWithApprovedPhoneWhileOffline() async throws {
        let suite = "Foil.WiFiQA." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = MemoryDeviceStore()
        var address = IPv4Address("192.168.1.2")
        var active: WiFiDictationModel? = Self.fakeModel
        let server = WiFiDictationServer(store: store, loopback: true, preferences: preferences,
                                         networkAddress: { address })
        defer { server.stop() }
        server.start { active }
        let (id, result) = try await startPair(server, name: "Approved")
        server.decide(id, allow: true)
        let saved = try await result.value
        server.disableSharing()
        address = nil
        active = nil
        XCTAssertTrue(server.canEnableResume)
        server.setResumeOnLaunch(true) { active }
        XCTAssertTrue(preferences.bool(forKey: WiFiDictationServer.resumeKey))
        XCTAssertTrue(server.sharingRequested)
        XCTAssertFalse(server.isRunning)
        address = IPv4Address("192.168.1.3")
        active = Self.fakeModel
        server.reconcile()
        try await waitUntil { server.readyDevices.contains(id) }
        server.setResumeOnLaunch(false) { active }
        XCTAssertFalse(preferences.bool(forKey: WiFiDictationServer.resumeKey))
        let reply = try await WiFiPipe.request(Data(), pairing: saved, loopback: true)
        XCTAssertEqual(reply.state, .ready)
        XCTAssertNil(server.inviteID)
    }

    func testOptInRestoresOnlyAfterModelAndNetworkReturnAndOffPersists() async throws {
        let suite = "Foil.WiFiQA." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = MemoryDeviceStore()
        let initial = WiFiDictationServer(store: store, loopback: true, preferences: preferences)
        initial.restoreIfEnabled { Self.fakeModel }
        XCTAssertFalse(initial.sharingRequested)
        initial.start { Self.fakeModel }
        initial.setResumeOnLaunch(true) { Self.fakeModel }
        XCTAssertFalse(initial.resumeOnLaunch)
        let (id, result) = try await startPair(initial, name: "Reconnect")
        initial.decide(id, allow: true)
        let saved = try await result.value
        initial.setResumeOnLaunch(true) { Self.fakeModel }
        initial.stop()

        var address: IPv4Address?
        var active: WiFiDictationModel?
        let restored = WiFiDictationServer(store: store, loopback: true, preferences: preferences,
                                           networkAddress: { address })
        defer { restored.stop() }
        restored.restoreIfEnabled { active }
        XCTAssertTrue(restored.sharingRequested)
        XCTAssertFalse(restored.isRunning)
        address = IPv4Address("192.168.1.2")
        restored.reconcile()
        XCTAssertFalse(restored.isRunning)
        active = Self.fakeModel
        restored.reconcile()
        try await waitUntil { restored.readyDevices.contains(id) }
        XCTAssertNil(restored.inviteID)
        let reply = try await WiFiPipe.request(Data(), pairing: saved, loopback: true)
        XCTAssertEqual(reply.state, .ready)

        restored.invite()
        try await waitUntil { restored.invitation != nil }
        address = nil
        restored.reconcile()
        XCTAssertNil(restored.invitation)
        XCTAssertTrue(restored.readyDevices.isEmpty)
        address = IPv4Address("192.168.1.3")
        restored.reconcile()
        try await waitUntil { restored.readyDevices.contains(id) }
        XCTAssertNil(restored.inviteID)
        restored.reconcile(afterWake: true)
        try await waitUntil { restored.readyDevices.contains(id) }
        let afterWake = try await WiFiPipe.request(Data(), pairing: saved, loopback: true)
        XCTAssertEqual(afterWake.state, .ready)

        restored.reconcile(afterWake: true)
        restored.disableSharing()
        await Task.yield()
        restored.reconcile()
        XCTAssertFalse(restored.isRunning)
        XCTAssertFalse(restored.resumeOnLaunch)
        XCTAssertEqual(store.saved.map(\.id), [id])
        let off = WiFiDictationServer(store: store, loopback: true, preferences: preferences)
        off.restoreIfEnabled { Self.fakeModel }
        XCTAssertFalse(off.sharingRequested)
    }

    func testDiscoveryIdentifiersArePerApprovalAndCancellationStopsFallback() async throws {
        let key = Data(repeating: 12, count: 32)
        let name = FoilBonjour.name(for: key)
        XCTAssertEqual(name, FoilBonjour.name(for: key))
        XCTAssertNotEqual(name, FoilBonjour.name(for: Data(repeating: 13, count: 32)))
        let direct = NWEndpoint.hostPort(host: "192.168.1.2", port: 50000)
        let bonjour = NWEndpoint.service(name: name, type: FoilBonjour.type, domain: "local.", interface: nil)
        var tried: [NWEndpoint] = []
        let selected = try await WiFiPipe.firstAvailable([direct, bonjour]) { endpoint in
            tried.append(endpoint)
            if endpoint == direct { throw WiFiWireError.unavailable }
            return endpoint
        }
        XCTAssertEqual(selected, bonjour)
        XCTAssertEqual(tried, [direct, bonjour])
        tried.removeAll()
        do {
            try await WiFiPipe.firstAvailable([direct, bonjour]) { endpoint -> Void in
                tried.append(endpoint)
                throw CancellationError()
            }
            XCTFail("Ignored cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(tried, [direct])
    }

    func testLocalTransportRefusesNonLoopbackURLBeforeSending() async {
        do {
            _ = try await WhisperLoopbackTransport().data(for: URLRequest(url: URL(string: "https://example.invalid/health")!))
            XCTFail("Accepted nonlocal destination")
        } catch { XCTAssertEqual(error as? ManagedLocalError, .unsafeAddress) }
    }

    func testTwoSameNamePhonesIdentifyRenameAndSendLegacyAndTaggedAudio() async throws {
        let store = MemoryDeviceStore()
        let server = WiFiDictationServer(store: store, loopback: true)
        defer { server.stop() }
        server.start { Self.fakeModel }
        let (a, first) = try await startPair(server, name: "iPhone")
        server.decide(a, allow: true)
        let older = try await first.value
        let (b, second) = try await startPair(server, name: "iPhone")
        server.decide(b, allow: true)
        let newer = try await second.value
        XCTAssertEqual(store.saved.map(\.name), ["iPhone", "iPhone 2"])
        // Simulate two existing approvals from before duplicate prevention.
        server.stop()
        store.saved[1].name = "iPhone"
        server.start { Self.fakeModel }
        try await waitUntil { server.readyDevices.isSuperset(of: [a, b]) }
        for device in server.devices {
            XCTAssertEqual(device.label(among: server.devices), "iPhone · \(device.tag)")
        }
        let original = store.saved
        for name in [" IPHONE ", " ", "bad\nname", String(repeating: "a", count: 41)] {
            XCTAssertThrowsError(try server.rename(b, to: name))
        }
        store.failWrites = true
        XCTAssertThrowsError(try server.rename(b, to: "Preview"))
        XCTAssertEqual(server.devices, original)
        store.failWrites = false
        try server.rename(b, to: " Preview ")
        var expected = original
        expected[1].name = "Preview"
        XCTAssertEqual(store.saved, expected)
        XCTAssertEqual(server.devices, expected)
        XCTAssertEqual(server.devices.map { $0.label(among: server.devices) }, ["iPhone", "Preview"])
        let identity = try await WiFiPipe.request(WiFiActivityFrame.identify, pairing: newer, loopback: true)
        XCTAssertEqual(identity.phoneName, "Preview")
        XCTAssertEqual(identity.phoneTag, expected[1].tag)
        XCTAssertEqual(identity.activityVersion, 1)
        _ = try await WiFiPipe.request(Data(), pairing: newer, loopback: true)
        XCTAssertEqual(server.activity.entries.map(\.event), [.identified])
        XCTAssertEqual(try XCTUnwrap(identity.identificationRequest), server.activity.entries.first?.request)
        XCTAssertEqual(server.completed, 0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        buffer.frameLength = 1600
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        let audio = try Data(contentsOf: url)
        let request = UUID()
        let tagged = try WiFiActivityFrame.tag(audio, request: request)
        let result = try await WiFiPipe.request(tagged, pairing: newer, loopback: true)
        XCTAssertEqual(result.text, "Test")
        let legacy = try await WiFiPipe.request(audio, pairing: older, loopback: true)
        XCTAssertEqual(legacy.text, "Test")
        try await waitUntil { server.completed == 2 }
        XCTAssertEqual(server.activity.entries.map(\.phone), [a, b, b])
        XCTAssertEqual(server.activity.entries[1].request, request)
        XCTAssertNotEqual(server.activity.entries[0].request, request)
        XCTAssertNotNil(server.activity.lastSuccess(b))
        server.revoke(b)
        XCTAssertNil(server.activity.lastSuccess(b))
        XCTAssertEqual(server.activity.entries.map(\.phone), [a])
    }

    func testTenMinuteClipAcceptedAndOverLimitRejected() async throws {
        let server = WiFiDictationServer(store: MemoryDeviceStore(), loopback: true)
        defer { server.stop() }
        server.start { Self.fakeModel }
        let (id, approval) = try await startPair(server, name: "Long clip")
        server.decide(id, allow: true)
        let phone = try await approval.value

        func clip(seconds: Int) throws -> Data {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData![0].update(repeating: 0, count: 16000)
            do {
                let file = try AVAudioFile(forWriting: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 40000
                ])
                for _ in 0..<seconds { try file.write(from: buffer) }
            }
            let bytes = try Data(contentsOf: url)
            XCTAssertLessThanOrEqual(bytes.count, WiFiPipe.maxAudio)
            return bytes
        }

        let tagged = try WiFiActivityFrame.tag(clip(seconds: 600), request: UUID())
        let accepted = try await WiFiPipe.request(tagged, pairing: phone, loopback: true)
        XCTAssertEqual(accepted.text, "Test")
        let refused = try await WiFiPipe.request(clip(seconds: 604), pairing: phone, loopback: true)
        XCTAssertEqual(refused.state, .unavailable)
        XCTAssertEqual(server.completed, 1)
    }

    func testActivityPersistenceRotationAndLimits() throws {
        let suite = "Foil.Activity." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let history = DictationActivity(preferences: preferences)
        let id = UUID()
        history.record(.returned, phone: id)
        for _ in 0..<100 { history.record(.transcribed) }
        let loaded = DictationActivity(preferences: preferences)
        XCTAssertEqual(loaded.entries.count, 100)
        XCTAssertTrue(loaded.entries.allSatisfy { $0.phone == nil })
        XCTAssertNotNil(loaded.lastSuccess(id))
        loaded.clear()
        XCTAssertNil(preferences.data(forKey: DictationActivity.key))
        XCTAssertThrowsError(try WiFiActivityFrame.decode(WiFiActivityFrame.prefix))
        XCTAssertThrowsError(try WiFiActivityFrame.decode(Data(count: WiFiPipe.maxAudio + 1)))
        XCTAssertThrowsError(try WiFiActivityFrame.tag(Data(), request: id))
    }

    private static var fakeModel: WiFiDictationModel {
        WiFiDictationModel(name: "Fixture", healthy: { true }, transcribe: { _ in "Test" })
    }

    private func installedTestModel() throws -> ManagedLocalModel {
        let model = try ManagedLocalModelCatalog.bundled().model("base.en")
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.neonwatty.Foil/ManagedModels")
        let url = root.appendingPathComponent("\(ManagedLocalModelCatalog.revision)-\(model.sha256)-\(model.id).bin")
        return try ManagedLocalModel.verify(url: url, id: model.id, size: model.bytes, sha256: model.sha256)
    }

    // A local-only opt-in regression check. Input is the synthetic blue train
    // fixture, never a real microphone, user recording, network or cloud service.
    func testInstalledWhisperAfterApprovalAndModelChange() async throws {
        guard let path = ProcessInfo.processInfo.environment["FOIL_WIFI_QA_CLIP"] else {
            throw XCTSkip("Provide the synthetic blue train M4A to test the installed model.")
        }
        let clip = try Data(contentsOf: URL(fileURLWithPath: path))
        let runtime = ManagedLocalRuntime()
        defer { runtime.stop() }
        let session = try await runtime.start(model: installedTestModel())
        let server = WiFiDictationServer(store: MemoryDeviceStore(), loopback: true)
        defer { server.stop() }
        var active = Self.fakeModel
        server.start { active }
        let (id, response) = try await startPair(server, name: "Fixture")
        server.decide(id, allow: true)
        let pairing = try await response.value
        let first = try await WiFiPipe.request(clip, pairing: pairing, loopback: true)
        XCTAssertEqual(first.text, "Test")
        active = .managed(session)
        let next = try await WiFiPipe.request(clip, pairing: pairing, loopback: true)
        XCTAssertEqual(next.state, .complete)
        XCTAssertTrue(next.text?.lowercased().contains("blue train arrives at") == true)
        try await waitUntil { server.completed == 2 }
        XCTAssertNotNil(server.lastTranscription)
        XCTAssertNotNil(server.lastSeen[id])
    }

    // Explicit opt-in only. Use a fresh private directory outside the checkout
    // to hand the short-lived pairing code to a physical device test.
    func testPhysicalWiFiSession() async throws {
        guard let path = ProcessInfo.processInfo.environment["FOIL_WIFI_QA_DIRECTORY"] else {
            throw XCTSkip("Physical iPhone test requires an explicit private directory.")
        }
        let directory = URL(fileURLWithPath: path)
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.posixPermissions] as? Int == 0o700, attributes[.ownerAccountID] as? UInt32 == getuid() else {
            return XCTFail("Expected a private directory")
        }
        let verified = try installedTestModel()
        let runtime = ManagedLocalRuntime()
        defer { runtime.stop() }
        _ = try await runtime.start(model: verified)
        let server = WiFiDictationServer(store: MemoryDeviceStore())
        let code = directory.appendingPathComponent("pairing")
        defer { server.stop(); try? FileManager.default.removeItem(at: code) }
        server.start { runtime.session.map { WiFiDictationModel.managed($0) } }
        server.invite()
        for _ in 0..<200 where server.invitation == nil && server.isRunning {
            try await Task.sleep(for: .milliseconds(100))
        }
        let pairing = try XCTUnwrap(server.invitation, server.status)
        try Data(pairing.code.utf8).write(to: code, options: .withoutOverwriting)
        var last = ""
        for _ in 0..<1800 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("stop").path) { break }
            if let pending = server.pending {
                let approval = directory.appendingPathComponent("allow-" + String(pending.request.number))
                if FileManager.default.fileExists(atPath: approval.path) { server.decide(pending.id, allow: true) }
            }
            let summary = "\(server.completed) \(server.status) " + (server.pending.map { String($0.request.number) } ?? "")
            if summary != last {
                try Data(summary.utf8).write(to: directory.appendingPathComponent("status"), options: .atomic)
                last = summary
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertGreaterThan(server.completed, 0)
    }
}

private final class MemoryDeviceStore: WiFiDeviceStoring {
    var saved: [WiFiDevice] = []
    var failWrites = false
    func load() throws -> [WiFiDevice] { saved }
    func save(_ devices: [WiFiDevice]) throws {
        if failWrites { throw WiFiWireError.unavailable }
        saved = devices
    }
}
