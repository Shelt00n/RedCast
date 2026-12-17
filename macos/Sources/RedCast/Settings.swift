import Foundation
import Combine
import Security

enum Backend: String, CaseIterable, Identifiable {
    case chatGPT, googleAI, veniceWeb, venice
    case api
    case claudeCode
    // OpenAI-compatible providers (ids match Providers.all and the Windows version)
    case openai, xai, gemini, openrouter, deepseek, mistral, groq, ollama, lmstudio

    var id: String { rawValue }
    var title: String {
        switch self {
        case .chatGPT: return "ChatGPT · вход через Codex"
        case .googleAI: return "Gemini · вход через Google Antigravity"
        case .veniceWeb: return "Venice · веб-чат без ключа (вручную)"
        case .api: return "Claude — Anthropic API, ключ (самый быстрый)"
        case .claudeCode: return "Claude — подписка Pro/Max через Claude Code"
        default: return provider?.title ?? rawValue
        }
    }
    var isLogin: Bool { self == .chatGPT || self == .googleAI }
    var provider: Provider? { Providers.find(rawValue) }

    /// Short name for the header: «Claude · подписка», «Gemini»…
    var shortTitle: String {
        switch self {
        case .chatGPT: return "ChatGPT"
        case .googleAI: return "Gemini"
        case .veniceWeb: return "Venice"
        case .api: return "Claude API"
        case .claudeCode: return "Claude · подписка"
        default: return provider?.shortName ?? rawValue
        }
    }
}

enum SpeechLanguage: String, CaseIterable, Identifiable {
    case auto, ru, uk, en
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ru: return "Русский"
        case .uk: return "Українська"
        case .en: return "English"
        case .auto: return "Авто · RU / UA / EN"
        }
    }
    /// Whisper language code; nil = detect
    var whisperCode: String? {
        switch self {
        case .ru: return "ru"
        case .uk: return "uk"
        case .en: return "en"
        case .auto: return nil
        }
    }
}

enum AnswerLanguage: String, CaseIterable, Identifiable {
    case same, ru, uk, en
    var id: String { rawValue }
    var title: String {
        switch self {
        case .same: return "На языке вопроса"
        case .ru: return "Русский"
        case .uk: return "Українська"
        case .en: return "English"
        }
    }
    var instruction: String {
        switch self {
        case .same: return "Отвечай на том же языке, на котором задан вопрос (русский → русский, украинский → украинский, английский → английский)."
        case .ru: return "Всегда отвечай на русском языке."
        case .uk: return "Завжди відповідай українською мовою."
        case .en: return "Always answer in English."
        }
    }
}

enum ListenMode: String, CaseIterable, Identifiable {
    case auto, manual
    var id: String { rawValue }
    var title: String { self == .auto ? "Авто" : "По кнопкам" }
}

struct ModelOption: Identifiable, Hashable {
    let id: String
    let title: String
}

enum Catalog {
    static let claudeModels: [ModelOption] = [
        ModelOption(id: "claude-opus-5-5", title: "Opus 5.5 — самый умный · ответ через ~2 с"),
        ModelOption(id: "claude-sonnet-5-5", title: "Sonnet 5.5 — быстрый и умный · ~1 с"),
        ModelOption(id: "claude-haiku-5-5", title: "Haiku 5.5 — самый быстрый · ~1 с"),
    ]
    static let efforts: [ModelOption] = [
        ModelOption(id: "low", title: "Быстро"),
        ModelOption(id: "medium", title: "Глубже"),
        ModelOption(id: "high", title: "Максимум"),
    ]
    static let whisperModels: [ModelOption] = [
        ModelOption(id: "large-v3-v20240930_turbo", title: "Large v3 Turbo · 1,6 ГБ"),
        ModelOption(id: "large-v3-v20240930_626MB", title: "Turbo сжатая · 0,6 ГБ (8 ГБ RAM)"),
    ]
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    // Claude
    @Published var backend: Backend {
        didSet {
            d.set(backend.rawValue, forKey: "backend")
            loadingProviderKey = true
            providerKey = backend.provider.flatMap { Keychain.load(account: Self.keyAccount($0)) } ?? ""
            loadingProviderKey = false
        }
    }

    // Other providers: key (Keychain), model and server address per provider.
    private var loadingProviderKey = false
    private static func keyAccount(_ p: Provider) -> String { "provider-key-\(p.id)" }
    /// API key of the current provider (empty for Claude backends).
    @Published var providerKey: String {
        didSet {
            guard !loadingProviderKey, let p = backend.provider else { return }
            if oldValue != providerKey { loginModels[backend.rawValue] = [] }
            Keychain.save(providerKey.trimmingCharacters(in: .whitespacesAndNewlines), account: Self.keyAccount(p))
        }
    }
    @Published var loginModels: [String:[AvailableModel]] = [:]
    var choices: [AvailableModel] { loginModels[backend.rawValue] ?? [] }
    var choice: AvailableModel? {
        choices.first { providerModel.isEmpty ? $0.primary : $0.id == providerModel }
    }
    var modelTitle: String {
        if backend.isLogin { return choice?.title ?? (providerModel.isEmpty ? "по умолчанию" : providerModel) }
        if backend == .api || backend == .claudeCode {
            return Catalog.claudeModels.first { $0.id == model }?.title.components(separatedBy:" —").first ?? model
        }
        return activeModel
    }
    var effortTitle: String { Catalog.efforts.first { $0.id == effort }?.title ?? "Быстро" }
    var effectiveEffort: String { choice?.effective(effort) ?? effort }
    @Published var providerModels: [String: String] { didSet { d.set(providerModels, forKey: "providerModels") } }
    @Published var providerURLs: [String: String] { didSet { d.set(providerURLs, forKey: "providerURLs") } }

    var providerModel: String {
        get { providerModels[backend.rawValue] ?? "" }
        set { providerModels[backend.rawValue] = newValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    var providerURL: String {
        get {
            let v = providerURLs[backend.rawValue] ?? ""
            return v.isEmpty ? (backend.provider?.baseURL ?? "") : v
        }
        set {
            providerURLs[backend.rawValue] = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            loginModels[backend.rawValue] = []
        }
    }
    /// The model for the current connection: a Claude model or the provider's model id.
    var activeModel: String {
        if backend.isLogin { return providerModel }
        if backend == .veniceWeb { return "Веб-чат" }
        return backend.provider != nil ? providerModel : model
    }
    @Published var depth = AnswerDepth(rawValue: UserDefaults.standard.string(forKey: "depth") ?? "") ?? .adaptive {
        didSet { d.set(depth.rawValue, forKey: "depth") }
    }
    @Published var apiKey: String { didSet { Keychain.save(apiKey, account: "anthropic-api-key") } }
    @Published var model: String { didSet { d.set(model, forKey: "model") } }
    @Published var effort: String { didSet { d.set(effort, forKey: "effort") } }
    @Published var fastMode: Bool { didSet { d.set(fastMode, forKey: "fastMode") } }
    @Published var claudePath: String { didSet { d.set(claudePath, forKey: "claudePath") } }

    // Speech
    @Published var speechLanguage: SpeechLanguage { didSet { d.set(speechLanguage.rawValue, forKey: "speechLanguage") } }
    @Published var whisperModel: String { didSet { d.set(whisperModel, forKey: "whisperModel") } }
    @Published var vocabulary: String { didSet { d.set(vocabulary, forKey: "vocabulary") } }
    @Published var silenceMs: Double { didSet { d.set(silenceMs, forKey: "silenceMs") } }
    @Published var captureMic: Bool { didSet { d.set(captureMic, forKey: "captureMic") } }
    /// CoreAudio UID of the chosen microphone; "" = system default.
    @Published var micDeviceUID: String { didSet { d.set(micDeviceUID, forKey: "micDeviceUID") } }
    @Published var autoAnswer: Bool { didSet { d.set(autoAnswer, forKey: "autoAnswer") } }
    @Published var listenMode: ListenMode { didSet { d.set(listenMode.rawValue, forKey: "listenMode") } }
    @Published var echoCancellation: Bool { didSet { d.set(echoCancellation, forKey: "echoCancellation") } }
    /// Give Whisper the terms as a prompt: exact spelling, ~0.4 s slower per phrase.
    @Published var preciseTerms: Bool { didSet { d.set(preciseTerms, forKey: "preciseTerms") } }

    // Profile
    @Published var answerLanguage: AnswerLanguage { didSet { d.set(answerLanguage.rawValue, forKey: "answerLanguage") } }
    @Published var resume: String { didSet { d.set(resume, forKey: "resume") } }
    @Published var jobDescription: String { didSet { d.set(jobDescription, forKey: "jobDescription") } }
    @Published var extraInstructions: String { didSet { d.set(extraInstructions, forKey: "extraInstructions") } }
    /// How Claude must format every answer; "" = built-in format.
    @Published var answerFormat: String { didSet { d.set(answerFormat, forKey: "answerFormat") } }

    // Overlay
    @Published var overlayOpacity: Double { didSet { d.set(overlayOpacity, forKey: "overlayOpacity") } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: "fontSize") } }
    @Published var hideFromScreenShare: Bool { didSet { d.set(hideFromScreenShare, forKey: "hideFromScreenShare") } }
    @Published var showInDock: Bool { didSet { d.set(showInDock, forKey: "showInDock") } }

    private init() {
        // New install: ChatGPT through Codex only if Codex is installed, otherwise the Claude API as before.
        let savedBackend = Backend(rawValue: d.string(forKey: "backend") ?? "")
            ?? (AccountClient(backend: .chatGPT).executable != nil ? .chatGPT : .api)
        backend = savedBackend
        providerKey = savedBackend.provider.flatMap { Keychain.load(account: Self.keyAccount($0)) } ?? ""
        providerModels = d.dictionary(forKey: "providerModels") as? [String: String] ?? [:]
        providerURLs = d.dictionary(forKey: "providerURLs") as? [String: String] ?? [:]
        apiKey = Keychain.load(account: "anthropic-api-key") ?? ""
        model = d.string(forKey: "model") ?? "claude-opus-5-5"
        effort = d.string(forKey: "effort") ?? "low"
        fastMode = d.object(forKey: "fastMode") as? Bool ?? false
        claudePath = d.string(forKey: "claudePath") ?? ""

        speechLanguage = SpeechLanguage(rawValue: d.string(forKey: "speechLanguage") ?? "") ?? .auto
        whisperModel = d.string(forKey: "whisperModel") ?? "large-v3-v20240930_turbo"
        vocabulary = d.string(forKey: "vocabulary") ?? "Python, C++, TCP/IP, DNS, HTTPS, SQL, Linux, Git, Docker, RSA, AES, SHA-256, TLS, API."
        silenceMs = d.object(forKey: "silenceMs") as? Double ?? 550
        captureMic = d.object(forKey: "captureMic") as? Bool ?? true
        micDeviceUID = d.string(forKey: "micDeviceUID") ?? ""
        autoAnswer = d.object(forKey: "autoAnswer") as? Bool ?? true
        listenMode = ListenMode(rawValue: d.string(forKey: "listenMode") ?? "") ?? .auto
        echoCancellation = d.object(forKey: "echoCancellation") as? Bool ?? true
        preciseTerms = d.object(forKey: "preciseTerms") as? Bool ?? false
        // 2.7: «auto» now picks only between ru / uk / en and keeps one language per phrase, so it is as
        // accurate as a fixed language and does not turn a Russian question into Ukrainian (or back).
        if d.object(forKey: "speechLanguageAuto27") == nil {
            d.set(true, forKey: "speechLanguageAuto27")
            d.set(SpeechLanguage.auto.rawValue, forKey: "speechLanguage")   // didSet does not run inside init
            speechLanguage = .auto
        }

        answerLanguage = AnswerLanguage(rawValue: d.string(forKey: "answerLanguage") ?? "") ?? .same
        resume = d.string(forKey: "resume") ?? ""
        jobDescription = d.string(forKey: "jobDescription") ?? ""
        extraInstructions = d.string(forKey: "extraInstructions") ?? ""
        answerFormat = d.string(forKey: "answerFormat") ?? ""

        overlayOpacity = d.object(forKey: "overlayOpacity") as? Double ?? 0.94
        fontSize = d.object(forKey: "fontSize") as? Double ?? 15
        hideFromScreenShare = d.object(forKey: "hideFromScreenShare") as? Bool ?? true
        showInDock = d.object(forKey: "showInDock") as? Bool ?? false
    }
}

enum Keychain {
    private static let service = "com.redcast.app"

    static func save(_ value: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
