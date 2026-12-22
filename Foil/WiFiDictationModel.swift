import Foundation

// Only the built-in local routes qualify. Never substitute a cloud/custom
// provider, a provider key, or a different model if this one goes away.
struct WiFiDictationModel: Sendable {
    let name: String
    let healthy: @Sendable () async -> Bool
    let transcribe: @Sendable (URL) async throws -> String

    static func managed(_ session: ManagedLocalSession, language: Language = .auto) -> Self {
        Self(name: session.model.id, healthy: { (try? await session.health()) == true }) { url in
            let service = TranscriptionService(provider: .managedLocal(session: session))
            return try await service.transcribe(audioFileURL: url, apiKey: nil, model: "whisper-1", language: language)
        }
    }

    static func external(name: String, language: Language) -> Self {
        Self(name: name, healthy: {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:8080/health")!)
            request.timeoutInterval = 3
            let response = try? await WhisperLoopbackTransport().data(for: request).1
            return (response as? HTTPURLResponse)?.statusCode == 200
        }) { url in
            let provider = TranscriptionProvider.openAICompatible(
                baseURL: URL(string: "http://127.0.0.1:8080/v1")!, model: "whisper-1",
                displayName: "Local whisper.cpp", requiresAPIKey: false, lineBreakPolicy: .joinWhisperSegments)
            let service = TranscriptionService(provider: provider, transport: WhisperLoopbackTransport())
            return try await ManagedLocalAudioConverter.withWAV(source: url) { wav in
                try await service.transcribe(audioFileURL: wav, apiKey: nil, model: "whisper-1", language: language)
            }
        }
    }
}

extension AppState {
    var wifiModel: WiFiDictationModel? {
        switch effectiveTranscriptionMode {
        case .managedLocal:
            guard let session = managedLocalRuntime.session, session.isRunning else { return nil }
            return .managed(session, language: selectedLanguage)
        case .externalLocal:
            let name = activeLocalWhisperModelID.map { LocalWhisperSetupModel.option(id: $0).displayName }
            return .external(name: name ?? "Local whisper.cpp · model unreported", language: selectedLanguage)
        case .custom, .groq, .openAI:
            return nil
        }
    }
}

final class WhisperLoopbackTransport: NSObject, URLSessionTaskDelegate, TranscriptionTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, url.scheme == "http", url.host == "127.0.0.1", url.port == 8080,
              ["/health", "/v1/audio/transcriptions"].contains(url.path) else { throw ManagedLocalError.unsafeAddress }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return try await session.data(for: request, delegate: self)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
