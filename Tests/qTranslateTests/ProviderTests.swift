import AppKit
import XCTest
@testable import qTranslateCore

final class SSEParserTests: XCTestCase {
    func testParsesEventAndData() {
        var parser = SSELineParser()
        XCTAssertNil(parser.feed("event: content_block_delta"))
        let event = parser.feed("data: {\"x\":1}")
        XCTAssertEqual(event, SSEEvent(event: "content_block_delta", data: "{\"x\":1}"))
    }

    func testIgnoresCommentsAndStripsCR() {
        var parser = SSELineParser()
        XCTAssertNil(parser.feed(": ping"))
        XCTAssertEqual(parser.feed("data: [DONE]\r"), SSEEvent(event: nil, data: "[DONE]"))
    }
}

final class ClaudeParsingTests: XCTestCase {
    private func event(_ json: String) -> SSEEvent { SSEEvent(event: nil, data: json) }

    func testTextDelta() throws {
        let out = try ClaudeProvider.parse(event: event(
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Xin chào"}}"#
        ))
        XCTAssertEqual(out, .text("Xin chào"))
    }

    func testThinkingDeltaIgnored() throws {
        let out = try ClaudeProvider.parse(event: event(
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#
        ))
        XCTAssertEqual(out, .ignore)
    }

    func testMessageStop() throws {
        XCTAssertEqual(try ClaudeProvider.parse(event: event(#"{"type":"message_stop"}"#)), .done)
    }

    func testRefusalThrows() {
        XCTAssertThrowsError(try ClaudeProvider.parse(event: event(
            #"{"type":"message_delta","delta":{"stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber"}}}"#
        ))) { error in
            XCTAssertEqual(error as? TranslationError, .refusal(category: "cyber"))
        }
    }

    func testOverloadedErrorEvent() {
        XCTAssertThrowsError(try ClaudeProvider.parse(event: event(
            #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
        ))) { error in
            XCTAssertEqual(error as? TranslationError, .overloaded("Overloaded"))
        }
    }

    func testHTTPErrorMapping() {
        let body = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        XCTAssertEqual(ClaudeProvider.httpError(status: 401, body: body, retryAfter: nil), .unauthorized("invalid x-api-key"))
        XCTAssertEqual(ClaudeProvider.httpError(status: 429, body: "", retryAfter: "12"), .rateLimited(retryAfter: "12"))
        XCTAssertEqual(ClaudeProvider.httpError(status: 529, body: "", retryAfter: nil), .overloaded(nil))
    }
}

final class ClaudeRequestTests: XCTestCase {
    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testHaikuRequestShape() throws {
        let request = try ClaudeProvider(apiKey: " sk-test ").makeRequest(system: "SYS", userText: "hello")
        XCTAssertEqual(request.url, ClaudeProvider.endpoint)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertNil(request.value(forHTTPHeaderField: "anthropic-beta"))

        let json = try body(request)
        XCTAssertEqual(json["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual(json["system"] as? String, "SYS")
        XCTAssertEqual((json["output_config"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertNil(json["temperature"])
        XCTAssertNil(json["thinking"])
        XCTAssertNil(json["fallbacks"])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["content"] as? String, "hello")
    }

    func testSonnetAddsFallbacks() throws {
        let request = try ClaudeProvider(apiKey: "k", model: "claude-sonnet-5-5").makeRequest(system: "S", userText: "t")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "server-side-fallback-2026-07-01")
        XCTAssertEqual(try body(request)["fallbacks"] as? String, "default")
    }

    func testOlderModelSkipsEffort() throws {
        let request = try ClaudeProvider(apiKey: "k", model: "claude-haiku-4-5").makeRequest(system: "S", userText: "t")
        XCTAssertNil(try body(request)["output_config"])
    }

    func testMissingKeyThrows() {
        XCTAssertThrowsError(try ClaudeProvider(apiKey: "").makeRequest(system: "S", userText: "t")) { error in
            XCTAssertEqual(error as? TranslationError, .missingAPIKey(provider: "Claude"))
        }
    }
}

final class OpenAIParsingTests: XCTestCase {
    func testDeltaAndDone() throws {
        let chunk = SSEEvent(event: nil, data: #"{"choices":[{"index":0,"delta":{"content":"Hi"}}]}"#)
        XCTAssertEqual(try OpenAICompatibleProvider.parse(event: chunk), .text("Hi"))
        XCTAssertEqual(try OpenAICompatibleProvider.parse(event: SSEEvent(event: nil, data: "[DONE]")), .done)
    }

    func testRequestURLAndAuth() throws {
        let provider = OpenAICompatibleProvider(baseURL: "http://localhost:11434/v1/", apiKey: "", model: "llama3")
        let request = try provider.makeRequest(system: "S", userText: "t")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }
}

final class PromptBuilderTests: XCTestCase {
    func testAutoPromptMentionsBothLanguages() {
        let prompt = PromptBuilder.systemPrompt(target: .auto(primary: .vietnamese, secondary: .english))
        XCTAssertTrue(prompt.contains("translate it into Vietnamese"))
        XCTAssertTrue(prompt.contains("translate it into English instead"))
        XCTAssertTrue(prompt.contains("Output only the translation"))
    }

    func testFixedPrompt() {
        let japanese = Language.with(id: "ja")!
        let prompt = PromptBuilder.systemPrompt(target: .fixed(japanese))
        XCTAssertTrue(prompt.contains("Translate the text into Japanese."))
        XCTAssertTrue(prompt.contains("must be written in Japanese"))
    }
}

/// End-to-end stream through URLSession with a mocked transport.
final class ClaudeStreamTests: XCTestCase {
    final class MockProtocol: URLProtocol {
        nonisolated(unsafe) static var status = 200
        nonisolated(unsafe) static var body = ""

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                           headerFields: ["content-type": "text/event-stream"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockProtocol.self]
        return URLSession(configuration: config)
    }

    func testStreamsText() async throws {
        MockProtocol.status = 200
        MockProtocol.body = """
        event: message_start
        data: {"type":"message_start","message":{"id":"msg_1","type":"message"}}

        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Xin "}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"chào"}}

        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}

        event: message_stop
        data: {"type":"message_stop"}

        """
        let provider = ClaudeProvider(apiKey: "k", session: session)
        let text = try await provider.complete(system: "S", userText: "Hello")
        XCTAssertEqual(text, "Xin chào")
    }

    func testUnauthorized() async {
        MockProtocol.status = 401
        MockProtocol.body = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        let provider = ClaudeProvider(apiKey: "bad", session: session)
        do {
            _ = try await provider.complete(system: "S", userText: "Hello")
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? TranslationError, .unauthorized("invalid x-api-key"))
        }
    }
}

final class LanguageDetectorTests: XCTestCase {
    func testDetectsEnglishAndVietnamese() {
        XCTAssertEqual(LanguageDetector.detect("The quick brown fox jumps over the lazy dog near the river bank.")?.id, "en")
        XCTAssertEqual(LanguageDetector.detect("Hôm nay trời đẹp quá, chúng ta đi dạo công viên nhé.")?.id, "vi")
        XCTAssertEqual(LanguageDetector.detect("今日はとても良い天気ですね。散歩に行きましょう。")?.id, "ja")
    }

    func testNoLettersReturnsNil() {
        XCTAssertNil(LanguageDetector.detect("12345 !!!"))
    }

    func testTargetSelection() {
        XCTAssertEqual(LanguageDetector.target(for: .english, primary: .vietnamese, secondary: .english), .fixed(.vietnamese))
        XCTAssertEqual(LanguageDetector.target(for: .vietnamese, primary: .vietnamese, secondary: .english), .fixed(.english))
        XCTAssertEqual(LanguageDetector.target(for: nil, primary: .vietnamese, secondary: .english),
                       .auto(primary: .vietnamese, secondary: .english))
    }
}

final class UserMessageTests: XCTestCase {
    func testFixedTargetRestatesLanguage() {
        let message = PromptBuilder.userMessage(text: "こんにちは", target: .fixed(.vietnamese))
        XCTAssertTrue(message.hasPrefix("<text>\nこんにちは\n</text>"))
        XCTAssertTrue(message.contains("into Vietnamese"))
        XCTAssertFalse(message.contains("previous answer"))
    }

    func testRetryMentionsWrongLanguage() {
        let japanese = Language.with(id: "ja")!
        let message = PromptBuilder.userMessage(text: "x", target: .fixed(.vietnamese), wrongLanguage: japanese)
        XCTAssertTrue(message.contains("previous answer was in Japanese"))
    }
}

final class MarkdownRendererTests: XCTestCase {
    func testBlockParsing() {
        let blocks = MarkdownRenderer.parseBlocks("""
        ## Title
        Some **bold** text
        continues here

        - one
        - two
        1. first
        > quoted
        ```
        let x = 1
        ```
        ---
        """)
        XCTAssertEqual(blocks, [
            .heading(level: 2, text: "Title"),
            .paragraph("Some **bold** text\ncontinues here"),
            .bullet(text: "one", indent: 0),
            .bullet(text: "two", indent: 0),
            .numbered(marker: "1.", text: "first", indent: 0),
            .quote("quoted"),
            .code("let x = 1"),
            .rule,
        ])
    }

    func testUnclosedFenceWhileStreaming() {
        XCTAssertEqual(MarkdownRenderer.parseBlocks("```\nlet"), [.code("let")])
    }

    func testInlineStylesAndNoMarkupLeft() {
        let output = MarkdownRenderer().render("Hello **world** and `code` [link](https://example.com)")
        XCTAssertEqual(output.string, "Hello world and code link")

        let boldFont = output.attribute(.font, at: 6, effectiveRange: nil) as? NSFont
        XCTAssertTrue(boldFont?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        let codeFont = output.attribute(.font, at: 16, effectiveRange: nil) as? NSFont
        XCTAssertTrue(codeFont?.isFixedPitch == true)
        XCTAssertNotNil(output.attribute(.link, at: 21, effectiveRange: nil))
    }

    func testHeightGrowsWithText() {
        let short = MarkdownRenderer().render("One line")
        let long = MarkdownRenderer().render(String(repeating: "A long sentence that wraps. ", count: 20))
        XCTAssertGreaterThan(MarkdownRenderer.height(of: long, width: 300), MarkdownRenderer.height(of: short, width: 300))
    }
}
