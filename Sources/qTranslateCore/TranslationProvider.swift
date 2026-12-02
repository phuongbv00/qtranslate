import Foundation

/// A backend that turns a system prompt + user text into a stream of text chunks.
public protocol TranslationProvider: Sendable {
    /// Human-readable label shown in the popup footer, e.g. "Claude · claude-haiku-5-5".
    var displayName: String { get }

    func stream(system: String, userText: String) -> AsyncThrowingStream<String, Error>
}

public extension TranslationProvider {
    /// Collects the whole stream into one string.
    func complete(system: String, userText: String) async throws -> String {
        var result = ""
        for try await chunk in stream(system: system, userText: userText) {
            result += chunk
        }
        return result
    }
}

public enum TranslationError: LocalizedError, Equatable {
    case missingAPIKey(provider: String)
    case invalidBaseURL(String)
    case unauthorized(String?)
    case rateLimited(retryAfter: String?)
    case overloaded(String?)
    case refusal(category: String?)
    case api(status: Int?, message: String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "No API key for \(provider). Add one in Settings."
        case .invalidBaseURL(let url):
            return "Invalid base URL: \(url)"
        case .unauthorized(let message):
            return "The API key is invalid or lacks permission." + Self.suffix(message)
        case .rateLimited(let retryAfter):
            if let retryAfter { return "Rate limited. Try again in \(retryAfter) seconds." }
            return "Rate limited. Try again in a few minutes."
        case .overloaded(let message):
            return "The server is overloaded. Please try again." + Self.suffix(message)
        case .refusal(let category):
            return "The model declined to translate this text" + (category.map { " (\($0))" } ?? "") + "."
        case .api(let status, let message):
            return (status.map { "Error \($0): " } ?? "Error: ") + message
        case .invalidResponse:
            return "Invalid response from the server."
        }
    }

    private static func suffix(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return "" }
        return "\n\(message)"
    }
}

enum JSON {
    static func object(_ string: String) -> [String: Any]? {
        guard let data = string.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Pulls `error.message` out of an error body, falling back to the raw body.
    static func errorMessage(from body: String) -> String? {
        if let obj = object(body),
           let error = obj["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(500))
    }
}

/// Reads at most `limit` characters of an error body from an async byte stream.
func readErrorBody(_ bytes: URLSession.AsyncBytes, limit: Int = 8_000) async -> String {
    var body = ""
    do {
        for try await line in bytes.lines {
            body += line
            if body.count > limit { break }
        }
    } catch {}
    return body
}
