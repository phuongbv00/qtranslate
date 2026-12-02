import AppKit
import qTranslateCore

@MainActor
final class TranslationViewModel: ObservableObject {
    @Published private(set) var sourceText: String
    @Published private(set) var translation = ""
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var providerName = ""
    /// nil = auto (primary ⇄ secondary); otherwise a language the user picked in the popup.
    @Published var targetOverride: Language? {
        didSet { if oldValue != targetOverride { start() } }
    }
    @Published private(set) var copied = false
    /// Source language detected on-device; nil = too short/ambiguous (model decides).
    @Published private(set) var detectedSource: Language?

    let settings: SettingsStore
    var onOpenSettings: (() -> Void)?
    var onClose: (() -> Void)?

    private var task: Task<Void, Never>?

    init(sourceText: String, settings: SettingsStore, errorMessage: String? = nil) {
        self.sourceText = sourceText
        self.settings = settings
        self.errorMessage = errorMessage
        self.detectedSource = LanguageDetector.detect(sourceText)
    }

    private var effectiveTarget: TranslationTarget {
        if let targetOverride { return .fixed(targetOverride) }
        return LanguageDetector.target(
            for: detectedSource,
            primary: settings.primaryLanguage,
            secondary: settings.secondaryLanguage
        )
    }

    var sourceLabel: String {
        detectedSource?.displayName ?? "Auto-detect"
    }

    var targetLabel: String {
        switch effectiveTarget {
        case .fixed(let language):
            return language.displayName
        case .auto(let primary, let secondary):
            return "\(primary.displayName) / \(secondary.displayName)"
        }
    }

    func start() {
        task?.cancel()
        guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let provider = settings.makeProvider()
        let target = effectiveTarget
        let system = PromptBuilder.systemPrompt(target: target)
        let text = sourceText
        let source = detectedSource

        providerName = provider.displayName
        translation = ""
        errorMessage = nil
        isLoading = true
        copied = false

        task = Task { [weak self] in
            do {
                var wrongLanguage: Language?
                for attempt in 0..<2 {
                    let user = PromptBuilder.userMessage(text: text, target: target, wrongLanguage: wrongLanguage)
                    self?.translation = ""
                    // Publish at most ~20×/s: fewer relayouts/resizes while streaming.
                    var buffer = ""
                    var lastFlush = Date.distantPast
                    for try await chunk in provider.stream(system: system, userText: user) {
                        guard let self, !Task.isCancelled else { return }
                        buffer += chunk
                        if Date().timeIntervalSince(lastFlush) > 0.05 {
                            self.translation = buffer
                            lastFlush = Date()
                        }
                    }
                    guard let self, !Task.isCancelled else { return }
                    self.translation = buffer

                    // Small models sometimes rewrite the text in its own language instead
                    // of translating it. Detect that and retry once with a firmer instruction.
                    guard attempt == 0, case .fixed(let wanted) = target,
                          let output = LanguageDetector.detect(self.translation),
                          output != wanted, output == source else { break }
                    wrongLanguage = output
                }
                self?.isLoading = false
            } catch is CancellationError {
                // Superseded by a newer request.
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.isLoading = false
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// Static content for `--preview-popup` (design check without an API call).
    func showPreview(translation: String, providerName: String) {
        self.translation = translation
        self.providerName = providerName
        isLoading = false
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func copyTranslation() {
        let result = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
        copied = true
    }

    var needsAPIKeyHint: Bool {
        switch settings.provider {
        case .claude: return settings.claudeAPIKey.isEmpty
        case .openAICompatible: return false
        }
    }
}
