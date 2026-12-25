import Foundation

final class BackendClient {
    private(set) var baseURL: URL
    private(set) var portString: String
    private let session: URLSession

    init(port: Int? = nil) {
        let resolvedPort = port.map(String.init)
            ?? ProcessInfo.processInfo.environment["READFLOW_PORT"]
            ?? "18765"
        self.portString = resolvedPort
        self.baseURL = URL(string: "http://127.0.0.1:\(resolvedPort)")!
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: cfg)
    }

    func updatePort(_ port: Int) {
        self.portString = String(port)
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
    }

    var settingsURL: URL {
        baseURL.appendingPathComponent("settings")
    }

    func waitForHealth(timeoutSeconds: TimeInterval = 10.0) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        let url = baseURL.appendingPathComponent("api/health")
        while Date() < deadline {
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 1.5
                let (_, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    return true
                }
            } catch {
                // Backend still starting up
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return false
    }

    func fetchVoices() async throws -> [VoiceOption] {
        let url = baseURL.appendingPathComponent("api/tts/voices")
        let (data, resp) = try await session.data(from: url)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode([VoiceOption].self, from: data)
    }

    func analyze(_ payload: AnalyzeRequestPayload) async throws -> AnalyzeResponsePayload {
        let url = baseURL.appendingPathComponent("api/layout/analyze")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(AnalyzeResponsePayload.self, from: data)
    }

    func synthesize(text: String, voice: String) async throws -> TTSResponsePayload {
        let url = baseURL.appendingPathComponent("api/tts/synthesize")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(TTSRequestPayload(text: text, voice: voice))
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(TTSResponsePayload.self, from: data)
    }

    func fetchTTSConfig() async throws -> TTSConfigStatusPayload {
        let url = baseURL.appendingPathComponent("api/tts/config")
        let (data, resp) = try await session.data(from: url)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(TTSConfigStatusPayload.self, from: data)
    }

    func saveTTSConfig(_ payload: TTSConfigUpdatePayload) async throws -> TTSConfigSaveResponsePayload {
        let url = baseURL.appendingPathComponent("api/tts/config")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(TTSConfigSaveResponsePayload.self, from: data)
    }
}
