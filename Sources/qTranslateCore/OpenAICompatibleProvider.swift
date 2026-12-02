import Foundation

/// Any OpenAI-compatible `/chat/completions` endpoint (OpenAI, OpenRouter, Ollama, LM Studio…).
public struct OpenAICompatibleProvider: TranslationProvider {
    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-4o-mini"

    public let baseURL: String
    public let apiKey: String
    public let model: String
    let session: URLSession

    public init(baseURL: String, apiKey: String, model: String, session: URLSession = .shared) {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = trimmedBase.isEmpty ? Self.defaultBaseURL : trimmedBase
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = trimmedModel.isEmpty ? Self.defaultModel : trimmedModel
        self.session = session
    }

    public var displayName: String { "OpenAI-compatible · \(model)" }

    public func makeRequest(system: String, userText: String) throws -> URLRequest {
        var base = baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions"), url.scheme?.hasPrefix("http") == true else {
            throw TranslationError.invalidBaseURL(baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Local servers like Ollama need no key.
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "stream": true,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": userText],
            ],
        ]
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
                        throw ClaudeProvider.httpError(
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

    public static func parse(event: SSEEvent) throws -> ClaudeProvider.StreamOutput {
        if event.data == "[DONE]" { return .done }
        guard let obj = JSON.object(event.data) else { return .ignore }

        if let error = obj["error"] as? [String: Any] {
            throw TranslationError.api(status: nil, message: error["message"] as? String ?? "Unknown error")
        }
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { return .ignore }
        if let delta = first["delta"] as? [String: Any], let content = delta["content"] as? String, !content.isEmpty {
            return .text(content)
        }
        return .ignore
    }
}
