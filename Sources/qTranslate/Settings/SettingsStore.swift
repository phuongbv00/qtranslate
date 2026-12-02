import Foundation
import ServiceManagement
import qTranslateCore

enum ProviderKind: String, CaseIterable, Identifiable {
    case claude
    case openAICompatible

    var id: String { rawValue }

    var label: String {
        switch self {
        case .claude: return "Claude (Anthropic)"
        case .openAICompatible: return "OpenAI-compatible"
        }
    }
}

/// All user preferences. Plain values go to UserDefaults, API keys to the Keychain.
@MainActor
final class SettingsStore: ObservableObject {
    private let defaults = UserDefaults.standard

    private enum Key {
        static let provider = "provider"
        static let claudeModel = "claudeModel"
        static let openAIBaseURL = "openAIBaseURL"
        static let openAIModel = "openAIModel"
        static let primaryLanguage = "primaryLanguage"
        static let hotkey = "hotkey"
        static let claudeKeyAccount = "claude-api-key"
        static let openAIKeyAccount = "openai-api-key"
    }

    @Published var provider: ProviderKind { didSet { defaults.set(provider.rawValue, forKey: Key.provider) } }
    @Published var claudeModel: String { didSet { defaults.set(claudeModel, forKey: Key.claudeModel) } }
    @Published var openAIBaseURL: String { didSet { defaults.set(openAIBaseURL, forKey: Key.openAIBaseURL) } }
    @Published var openAIModel: String { didSet { defaults.set(openAIModel, forKey: Key.openAIModel) } }
    @Published var primaryLanguageID: String { didSet { defaults.set(primaryLanguageID, forKey: Key.primaryLanguage) } }

    @Published var hotkey: Hotkey {
        didSet {
            if let data = try? JSONEncoder().encode(hotkey) { defaults.set(data, forKey: Key.hotkey) }
        }
    }

    @Published var claudeAPIKey: String { didSet { KeychainStore.set(claudeAPIKey, for: Key.claudeKeyAccount) } }
    @Published var openAIAPIKey: String { didSet { KeychainStore.set(openAIAPIKey, for: Key.openAIKeyAccount) } }

    init() {
        provider = ProviderKind(rawValue: defaults.string(forKey: Key.provider) ?? "") ?? .claude
        claudeModel = defaults.string(forKey: Key.claudeModel) ?? ClaudeProvider.defaultModel
        openAIBaseURL = defaults.string(forKey: Key.openAIBaseURL) ?? OpenAICompatibleProvider.defaultBaseURL
        openAIModel = defaults.string(forKey: Key.openAIModel) ?? OpenAICompatibleProvider.defaultModel
        primaryLanguageID = defaults.string(forKey: Key.primaryLanguage) ?? Language.vietnamese.id
        if let data = defaults.data(forKey: Key.hotkey), let saved = try? JSONDecoder().decode(Hotkey.self, from: data) {
            hotkey = saved
        } else {
            hotkey = .default
        }
        claudeAPIKey = KeychainStore.get(Key.claudeKeyAccount) ?? ""
        openAIAPIKey = KeychainStore.get(Key.openAIKeyAccount) ?? ""
    }

    var primaryLanguage: Language { Language.with(id: primaryLanguageID) ?? .vietnamese }
    /// Used when the text is already in the primary language.
    var secondaryLanguage: Language { primaryLanguage == .english ? .vietnamese : .english }

    func makeProvider() -> TranslationProvider {
        switch provider {
        case .claude:
            return ClaudeProvider(apiKey: claudeAPIKey, model: claudeModel)
        case .openAICompatible:
            return OpenAICompatibleProvider(baseURL: openAIBaseURL, apiKey: openAIAPIKey, model: openAIModel)
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("qTranslate: launch at login change failed: \(error)")
            }
        }
    }
}
