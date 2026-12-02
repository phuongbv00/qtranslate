import Foundation

/// One Server-Sent Event: the optional `event:` name and its `data:` payload.
public struct SSEEvent: Equatable, Sendable {
    public var event: String?
    public var data: String

    public init(event: String?, data: String) {
        self.event = event
        self.data = data
    }
}

/// Line-oriented SSE parser.
///
/// `URLSession.AsyncBytes.lines` drops empty lines, so we cannot rely on the blank
/// line that normally terminates an event. Both Anthropic and OpenAI send exactly one
/// `data:` line per event, so each `data:` line is emitted as a complete event, tagged
/// with the most recent `event:` name.
public struct SSELineParser: Sendable {
    private var currentEvent: String?

    public init() {}

    public mutating func feed(_ rawLine: String) -> SSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

        if line.isEmpty {
            currentEvent = nil
            return nil
        }
        if line.hasPrefix(":") { return nil } // comment / keep-alive

        if line.hasPrefix("event:") {
            currentEvent = Self.value(of: line, prefix: "event:")
            return nil
        }
        if line.hasPrefix("data:") {
            let event = SSEEvent(event: currentEvent, data: Self.value(of: line, prefix: "data:"))
            currentEvent = nil
            return event
        }
        return nil
    }

    private static func value(of line: String, prefix: String) -> String {
        var value = line.dropFirst(prefix.count)
        if value.hasPrefix(" ") { value = value.dropFirst() }
        return String(value)
    }
}
