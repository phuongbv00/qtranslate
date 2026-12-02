import Foundation
import NaturalLanguage

/// On-device source-language detection (Apple NaturalLanguage, no network).
public enum LanguageDetector {
    /// Returns the dominant language, or nil when the text is too short/ambiguous
    /// (then the model is asked to detect it itself).
    public static func detect(_ text: String, minimumConfidence: Double = 0.5) -> Language? {
        let sample = String(text.prefix(1_000))
        guard sample.rangeOfCharacter(from: .letters) != nil else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let (nlLanguage, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= minimumConfidence,
              nlLanguage != .undetermined else { return nil }
        return language(for: nlLanguage.rawValue)
    }

    static func language(for code: String) -> Language {
        if let known = Language.with(id: code) { return known }
        let english = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
        return Language(id: code, promptName: english, displayName: english)
    }

    /// Picks the target: primary, unless the text is already in primary → secondary.
    public static func target(for source: Language?, primary: Language, secondary: Language) -> TranslationTarget {
        guard let source else { return .auto(primary: primary, secondary: secondary) }
        return .fixed(source == primary ? secondary : primary)
    }
}
