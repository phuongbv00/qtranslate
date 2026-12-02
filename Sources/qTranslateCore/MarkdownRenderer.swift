import AppKit

/// Turns Markdown into an `NSAttributedString` for the popup.
///
/// Block syntax (headings, lists, quotes, code fences, rules) is handled here line by
/// line; inline syntax (bold, italic, `code`, links, strikethrough) is delegated to
/// Foundation's Markdown parser. Unfinished syntax while streaming simply renders as
/// literal text until it closes.
public struct MarkdownRenderer {
    public var fontSize: CGFloat
    public var lineSpacing: CGFloat
    public var textColor: NSColor
    public var secondaryColor: NSColor

    public init(
        fontSize: CGFloat = 15,
        lineSpacing: CGFloat = 4,
        textColor: NSColor = .labelColor,
        secondaryColor: NSColor = .secondaryLabelColor
    ) {
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.textColor = textColor
        self.secondaryColor = secondaryColor
    }

    // MARK: Blocks

    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(text: String, indent: Int)
        case numbered(marker: String, text: String, indent: Int)
        case quote(String)
        case code(String)
        case rule
    }

    static func parseBlocks(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var codeLines: [String]?

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
        }

        for rawLine in markdown.components(separatedBy: "\n") {
            let line = rawLine.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if let lines = codeLines {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    codeLines = nil
                } else {
                    flushParagraph()
                    codeLines = []
                }
                continue
            }
            if codeLines != nil {
                codeLines?.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            let indent = (line.count - line.drop(while: { $0 == " " }).count) / 2

            if let heading = headingMatch(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
            } else if trimmed.count >= 3, Set(trimmed.replacingOccurrences(of: " ", with: "")).count == 1,
                      let c = trimmed.first, "-*_".contains(c) {
                flushParagraph()
                blocks.append(.rule)
            } else if let bullet = bulletMatch(trimmed) {
                flushParagraph()
                blocks.append(.bullet(text: bullet, indent: indent))
            } else if let numbered = numberedMatch(trimmed) {
                flushParagraph()
                blocks.append(.numbered(marker: numbered.marker, text: numbered.text, indent: indent))
            } else if trimmed.hasPrefix(">") {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else {
                paragraph.append(trimmed)
            }
        }
        if let lines = codeLines { blocks.append(.code(lines.joined(separator: "\n"))) } // unclosed while streaming
        flushParagraph()
        return blocks
    }

    private static func headingMatch(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, String(line.dropFirst(hashes + 1)))
    }

    private static func bulletMatch(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numberedMatch(_ line: String) -> (marker: String, text: String)? {
        let digits = line.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let delimiter = rest.first, delimiter == "." || delimiter == ")", rest.dropFirst().first == " " else { return nil }
        return ("\(digits)\(delimiter)", String(rest.dropFirst(2)))
    }

    // MARK: Rendering

    public func render(_ markdown: String) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let blocks = Self.parseBlocks(markdown)

        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            let spacingAfter: CGFloat
            let next = isLast ? nil : blocks[index + 1]

            switch block {
            case .heading(let level, let text):
                let size = fontSize + CGFloat(max(0, 4 - level)) * 2 + (level <= 3 ? 1 : 0)
                let base = NSFont.systemFont(ofSize: size, weight: .semibold)
                spacingAfter = 6
                output.append(inline(text, base: base, color: textColor,
                                     paragraph: paragraphStyle(after: isLast ? 0 : spacingAfter)))

            case .paragraph(let text):
                spacingAfter = 10
                output.append(inline(text, base: .systemFont(ofSize: fontSize), color: textColor,
                                     paragraph: paragraphStyle(after: isLast ? 0 : spacingAfter)))

            case .bullet(let text, let indent), .numbered(_, let text, let indent):
                var marker = "•"
                if case .numbered(let m, _, _) = block { marker = m }
                let sameKind: Bool = {
                    switch (block, next) {
                    case (.bullet, .bullet?), (.numbered, .numbered?), (.bullet, .numbered?), (.numbered, .bullet?): return true
                    default: return false
                    }
                }()
                spacingAfter = sameKind ? 3 : 10
                let base = NSFont.systemFont(ofSize: fontSize)
                let lead = CGFloat(indent) * 18
                let style = paragraphStyle(after: isLast ? 0 : spacingAfter)
                style.headIndent = lead + 22
                style.firstLineHeadIndent = lead
                style.tabStops = [NSTextTab(textAlignment: .left, location: lead + 22)]
                let line = NSMutableAttributedString(string: "\(marker)\t", attributes: [
                    .font: base, .foregroundColor: secondaryColor, .paragraphStyle: style,
                ])
                line.append(inline(text, base: base, color: textColor, paragraph: style))
                output.append(line)

            case .quote(let text):
                spacingAfter = 10
                let style = paragraphStyle(after: isLast ? 0 : spacingAfter)
                style.headIndent = 14
                style.firstLineHeadIndent = 14
                output.append(inline(text, base: .systemFont(ofSize: fontSize), color: secondaryColor, paragraph: style))

            case .code(let code):
                spacingAfter = 10
                let style = paragraphStyle(after: isLast ? 0 : spacingAfter)
                style.lineSpacing = 2
                style.headIndent = 10
                style.firstLineHeadIndent = 10
                output.append(NSAttributedString(string: code.isEmpty ? " " : code, attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: fontSize - 2, weight: .regular),
                    .foregroundColor: textColor,
                    .backgroundColor: NSColor.labelColor.withAlphaComponent(0.06),
                    .paragraphStyle: style,
                ]))

            case .rule:
                spacingAfter = 10
                output.append(NSAttributedString(string: String(repeating: "─", count: 24), attributes: [
                    .font: NSFont.systemFont(ofSize: fontSize - 4),
                    .foregroundColor: NSColor.separatorColor,
                    .paragraphStyle: paragraphStyle(after: isLast ? 0 : spacingAfter),
                ]))
            }

            if !isLast { output.append(NSAttributedString(string: "\n")) }
        }
        return output
    }

    private func paragraphStyle(after: CGFloat) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = after
        return style
    }

    /// Inline Markdown (bold, italic, code, links, strikethrough) on top of `base`.
    private func inline(_ text: String, base: NSFont, color: NSColor, paragraph: NSParagraphStyle) -> NSAttributedString {
        let baseAttributes: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: color, .paragraphStyle: paragraph]
        guard let parsed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        ) else {
            return NSAttributedString(string: text, attributes: baseAttributes)
        }

        let result = NSMutableAttributedString()
        for run in parsed.runs {
            let piece = String(parsed[run.range].characters)
            var attributes = baseAttributes
            let intent = run.inlinePresentationIntent ?? []
            var font = base

            if intent.contains(.code) {
                font = .monospacedSystemFont(ofSize: base.pointSize - 1, weight: .regular)
                attributes[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.08)
            }
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
                font = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
            }
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link {
                attributes[.link] = link
            }
            attributes[.font] = font
            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }

    // MARK: Measuring

    /// Exact height of `text` laid out at `width` (same engine as the NSTextView that shows it).
    public static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let storage = NSTextStorage(attributedString: text)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }
}
