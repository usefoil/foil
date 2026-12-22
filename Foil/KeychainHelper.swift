import Foundation
import LocalAuthentication
import Security
#if DEBUG
import CryptoKit
#endif

enum KeychainHelper {
    private static let defaultAccount = "groq-api-key"
    private static let defaultLocalBridgeTrustedPeerAccount = "local-bridge.trusted-peer"

    #if DEBUG
    static var storageDirectoryOverride: URL?
    static var serviceOverride: String?
    static var accountOverride: String?
    #endif

    private static var service: String {
        #if DEBUG
        serviceOverride ?? AppBrand.keychainService
        #else
        AppBrand.keychainService
        #endif
    }

    private static func account(for providerID: TranscriptionProviderID) -> String {
        #if DEBUG
        let base = accountOverride ?? defaultAccount
        #else
        let base = defaultAccount
        #endif
        switch providerID {
        case .groq:
            return base
        case .openAI:
            return "\(base).\(providerID.rawValue)"
        case .openAICompatible:
            return "\(base).\(providerID.rawValue)"
        }
    }

    private static func cleanupAccount(for providerID: TranscriptCleanupProviderID) -> String {
        #if DEBUG
        let base = accountOverride ?? defaultAccount
        #else
        let base = defaultAccount
        #endif
        return "\(base).cleanup.\(providerID.rawValue)"
    }

    private static var localBridgeTrustedPeerAccount: String {
        #if DEBUG
        if let accountOverride {
            return "\(accountOverride).\(defaultLocalBridgeTrustedPeerAccount)"
        }
        #endif
        return defaultLocalBridgeTrustedPeerAccount
    }

    private static var legacyPlaintextStorageURL: URL? {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { return nil }
        #if DEBUG
        if let storageDirectoryOverride {
            return storageDirectoryOverride.appendingPathComponent("api-key")
        }
        #endif

        let dir = appSupport.appendingPathComponent(AppBrand.applicationSupportDirectoryName, isDirectory: true)
        return dir.appendingPathComponent("api-key")
    }

    static func save(apiKey: String) throws {
        try save(apiKey: apiKey, for: .groq)
    }

    static func save(apiKey: String, for providerID: TranscriptionProviderID) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try saveToKeychain(apiKey: trimmed, for: providerID)
        if providerID == .groq, let legacyURL = legacyPlaintextStorageURL {
            try? FileManager.default.removeItem(at: legacyURL)
        }
    }

    static func readApiKey() -> String? {
        readApiKey(for: .groq)
    }

    static func readApiKey(for providerID: TranscriptionProviderID) -> String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let env = ProcessInfo.processInfo.environment
        if args.contains("--ui-testing"),
           (!args.contains("--e2e-transcribe") || env["E2E_API_KEY"]?.isEmpty == false) {
            return nil
        }
        #endif
        if let key = readFromKeychain(for: providerID) {
            if providerID == .groq, let legacyURL = legacyPlaintextStorageURL {
                try? FileManager.default.removeItem(at: legacyURL)
            }
            return key
        }
        guard providerID == .groq else { return nil }
        return migrateLegacyPlaintextFile()
    }

    static func delete() {
        delete(for: .groq)
    }

    static func delete(for providerID: TranscriptionProviderID) {
        deleteFromKeychain(for: providerID)
        if providerID == .groq, let legacyURL = legacyPlaintextStorageURL {
            try? FileManager.default.removeItem(at: legacyURL)
        }
    }

    static func saveCleanupApiKey(_ apiKey: String, for providerID: TranscriptCleanupProviderID) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try saveToKeychain(apiKey: trimmed, account: cleanupAccount(for: providerID))
    }

    static func readCleanupApiKey(for providerID: TranscriptCleanupProviderID) -> String? {
        readFromKeychain(account: cleanupAccount(for: providerID))
    }

    static func deleteCleanupApiKey(for providerID: TranscriptCleanupProviderID) {
        deleteFromKeychain(account: cleanupAccount(for: providerID))
    }

    // A locked or inaccessible trust list must never look like an empty one.
    private static let wifiAccount = "wifi-dictation.devices.v2"

    static func readWiFiDevices() throws -> Data? {
        #if DEBUG
        if let url = testStorageURL(account: wifiAccount) {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try Data(contentsOf: url)
        }
        #endif
        var query = baseQuery(account: wifiAccount)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainError.unhandledStatus(status)
        }
        return data
    }

    static func saveWiFiDevices(_ data: Data) throws {
        try saveDataToKeychain(data, account: wifiAccount)
    }

    static func saveLocalBridgeTrustedPeer(_ peer: LocalBridgeTrustedPeer) throws {
        let data = try JSONEncoder().encode(peer)
        try saveDataToKeychain(data, account: localBridgeTrustedPeerAccount)
    }

    static func readLocalBridgeTrustedPeer() -> LocalBridgeTrustedPeer? {
        guard let data = readDataFromKeychain(account: localBridgeTrustedPeerAccount) else { return nil }
        return try? JSONDecoder().decode(LocalBridgeTrustedPeer.self, from: data)
    }

    static func deleteLocalBridgeTrustedPeer() {
        deleteFromKeychain(account: localBridgeTrustedPeerAccount)
    }

    // MARK: - Keychain storage

    private static func saveToKeychain(apiKey: String, for providerID: TranscriptionProviderID = .groq) throws {
        try saveToKeychain(apiKey: apiKey, account: account(for: providerID))
    }

    private static func saveToKeychain(apiKey: String, account: String) throws {
        try saveDataToKeychain(Data(apiKey.utf8), account: account)
    }

    private static func saveDataToKeychain(_ data: Data, account: String) throws {
        #if DEBUG
        if let url = testStorageURL(account: account) {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return
        }
        #endif
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let addStatus = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        if addStatus == errSecSuccess { return }

        if addStatus == errSecDuplicateItem {
            let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw KeychainError.unhandledStatus(updateStatus)
            }
            return
        }

        throw KeychainError.unhandledStatus(addStatus)
    }

    private static func readFromKeychain(for providerID: TranscriptionProviderID = .groq) -> String? {
        readFromKeychain(account: account(for: providerID))
    }

    private static func readFromKeychain(account: String) -> String? {
        guard let data = readDataFromKeychain(account: account),
              let key = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return nil
        }
        return key
    }

    private static func readDataFromKeychain(account: String) -> Data? {
        #if DEBUG
        if let url = testStorageURL(account: account) {
            return try? Data(contentsOf: url)
        }
        #endif
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context

        let started = Date()
        let (status, result) = copyMatching(query)
        logKeychainRead(status: status, started: started)
        guard status == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return data
    }

    private static func logKeychainRead(status: OSStatus, started: Date) {
        let elapsedMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
        DiagnosticLog.write(
            "KeychainHelper: read status=\(statusName(status)) durationMs=\(elapsedMilliseconds) interactionAllowed=false"
        )
    }

    private static func statusName(_ status: OSStatus) -> String {
        switch status {
        case errSecSuccess:
            return "success"
        case errSecItemNotFound:
            return "itemNotFound"
        case errSecInteractionNotAllowed:
            return "interactionNotAllowed"
        case errSecAuthFailed:
            return "authFailed"
        case errSecUserCanceled:
            return "userCanceled"
        default:
            return "osStatus(\(status))"
        }
    }

    private static func copyMatching(_ query: [String: Any]) -> (OSStatus, AnyObject?) {
        guard Thread.isMainThread else {
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result)
        }

        final class KeychainResultBox: @unchecked Sendable {
            private let lock = NSLock()
            private var status: OSStatus = errSecInteractionNotAllowed
            private var result: AnyObject?

            func store(status: OSStatus, result: AnyObject?) {
                lock.lock()
                self.status = status
                self.result = result
                lock.unlock()
            }

            func load() -> (OSStatus, AnyObject?) {
                lock.lock()
                defer { lock.unlock() }
                return (status, result)
            }
        }

        let box = KeychainResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            box.store(status: status, result: result)
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + 1.5) == .timedOut {
            DiagnosticLog.write("KeychainHelper: timed out reading keychain on main thread")
            return (errSecInteractionNotAllowed, nil)
        }

        return box.load()
    }

    private static func deleteFromKeychain(for providerID: TranscriptionProviderID = .groq) {
        deleteFromKeychain(account: account(for: providerID))
    }

    private static func deleteFromKeychain(account: String) {
        #if DEBUG
        if let url = testStorageURL(account: account) {
            try? FileManager.default.removeItem(at: url)
            return
        }
        #endif
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    #if DEBUG
    // Explicit test-only storage; nil retains the ordinary system Keychain path.
    // Hash the full service/account tuple so neither names nor separators can escape the directory.
    private static func testStorageURL(account: String) -> URL? {
        guard let storageDirectoryOverride else { return nil }
        let identity = Data("\(service.utf8.count):\(service)\(account)".utf8)
        let name = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
        return storageDirectoryOverride.appendingPathComponent("test-keychain", isDirectory: true)
            .appendingPathComponent(name)
    }
    #endif

    private static func baseQuery(for providerID: TranscriptionProviderID = .groq) -> [String: Any] {
        baseQuery(account: account(for: providerID))
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    // MARK: - Legacy plaintext migration

    private static func migrateLegacyPlaintextFile() -> String? {
        guard let legacyURL = legacyPlaintextStorageURL,
              let data = try? Data(contentsOf: legacyURL),
              let key = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            if let legacyURL = legacyPlaintextStorageURL {
                try? FileManager.default.removeItem(at: legacyURL)
            }
            return nil
        }

        do {
            try saveToKeychain(apiKey: key, for: .groq)
            try? FileManager.default.removeItem(at: legacyURL)
            return key
        } catch {
            DiagnosticLog.write("KeychainHelper: failed to migrate legacy plaintext API key status=\(error.localizedDescription)")
            return key
        }
    }

    enum KeychainError: LocalizedError, Equatable {
        case unhandledStatus(OSStatus)

        var errorDescription: String? {
            switch self {
            case .unhandledStatus(let status):
                if let message = SecCopyErrorMessageString(status, nil) as String? {
                    return message
                }
                return "Keychain error \(status)"
            }
        }
    }
}
