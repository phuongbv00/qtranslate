import Foundation

/// Claude via the Messages API (raw HTTP + SSE streaming; Swift has no official SDK).
public struct ClaudeProvider: TranslationProvider {
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2026-10-21"
    public static let defaultModel = "claude-haiku-5-5"
    public static let fallbackBeta = "server-side-fallback-2026-07-01"

    public static let presetModels: [(id: String, label: String)] = [
        ("claude-haiku-5-5", "Claude Haiku 5.5 — fast, cheap"),
        ("claude-sonnet-5-5", "Claude Sonnet 5.5 — balanced"),
        ("claude-opus-5-5", "Claude Opus 5.5 — most capable"),
    ]

    /// Models that accept server-side refusal fallbacks (`fallbacks: "default"`).
    static let fallbackModels: Set<String> = [
        "claude-sonnet-5-5", "claude-opus-5-5", "claude-opus-5", "claude-fable-5-2", "claude-fable-5-1",
    ]

    /// Model families that accept `output_config.effort`.
    static let effortModelPrefixes = [
        "claude-haiku-5", "claude-sonnet-5", "claude-opus-5", "claude-fable", "claude-mythos",
        "claude-opus-4-5", "claude-opus-4-6", "claude-opus-4-7", "claude-opus-4-8", "claude-sonnet-4-6",
    ]

    public let apiKey: String
    public let model: String
    public let maxTokens: Int
    let session: URLSession

    public init(apiKey: String, model: String = ClaudeProvider.defaultModel, maxTokens: Int = 4096, session: URLSession = .shared) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = trimmedModel.isEmpty ? Self.defaultModel : trimmedModel
        self.maxTokens = maxTokens
        self.session = session
    }

    public var displayName: String { "Claude · \(model)" }

    public func makeRequest(system: String, userText: String) throws -> URLRequest {
        guard !apiKey.isEmpty else { throw TranslationError.missingAPIKey(provider: "Claude") }

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "system": system,
            "messages": [["role": "user", "content": userText]],
        ]
        // Translation is a simple task: low effort keeps it fast and cheap.
        if Self.effortModelPrefixes.contains(where: { model.hasPrefix($0) }) {
            body["output_config"] = ["effort": "low"]
        }
        if Self.fallbackModels.contains(model) {
            body["fallbacks"] = "default"
            request.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func stream(system: String, userText: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try makeRequest(system: system, userText: userText)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw TranslationError.invalidResponse }

                    guard (200..<300).contains(http.statusCode) else {
                        let body = await readErrorBody(bytes)
                        throw Self.httpError(
                            status: http.statusCode,
                            body: body,
                            retryAfter: http.value(forHTTPHeaderField: "retry-after")
                        )
                    }

                    var parser = SSELineParser()
                    for try await line in bytes.lines {
                        guard let event = parser.feed(line) else { continue }
                        switch try Self.parse(event: event) {
                        case .text(let text): continuation.yield(text)
                        case .done: continuation.finish(); return
                        case .ignore: continue
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Parsing (static for testability)

    public enum StreamOutput: Equatable {
        case text(String)
        case done
        case ignore
    }

    public static func parse(event: SSEEvent) throws -> StreamOutput {
        guard let obj = JSON.object(event.data) else { return .ignore }
        let type = obj["type"] as? String ?? event.event

        switch type {
        case "content_block_delta":
            // Only visible text; thinking / signature deltas are skipped.
            if let delta = obj["delta"] as? [String: Any],
               delta["type"] as? String == "text_delta",
               let text = delta["text"] as? String {
                return .text(text)
            }
            return .ignore

        case "message_delta":
            if let delta = obj["delta"] as? [String: Any],
               delta["stop_reason"] as? String == "refusal" {
                let details = delta["stop_details"] as? [String: Any]
                throw TranslationError.refusal(category: details?["category"] as? String)
            }
            return .ignore

        case "message_stop":
            return .done

        case "error":
            let error = obj["error"] as? [String: Any]
            let errorType = error?["type"] as? String
            let message = error?["message"] as? String ?? "Unknown error"
            if errorType == "overloaded_error" { throw TranslationError.overloaded(message) }
            if errorType == "rate_limit_error" { throw TranslationError.rateLimited(retryAfter: nil) }
            throw TranslationError.api(status: nil, message: message)

        default:
            return .ignore
        }
    }

    public static func httpError(status: Int, body: String, retryAfter: String?) -> TranslationError {
        let message = JSON.errorMessage(from: body)
        switch status {
        case 401, 403: return .unauthorized(message)
        case 429: return .rateLimited(retryAfter: retryAfter)
        case 529, 500...599: return .overloaded(message)
        default: return .api(status: status, message: message ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
    }
}
