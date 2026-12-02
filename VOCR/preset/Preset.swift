import Foundation

enum DefaultPrompts {
    static var system: String {
        NSLocalizedString(
            "preset.default.systemPrompt",
            value: "You are a helpful assistant.",
            comment: "Default system prompt for new presets"
        )
    }

    static var user: String {
        NSLocalizedString(
            "preset.default.userPrompt",
            value: "Analyze the image in a comprehensive and detailed manner.",
            comment: "Default user prompt for new presets"
        )
    }
}

/// Predefined model provider configurations for quick preset creation.
struct ModelProvider {
    let name: String
    let apiURL: String

    static let predefinedProviders: [ModelProvider] = [
        ModelProvider(name: "Claude", apiURL: "https://api.anthropic.com/v1"),
        ModelProvider(
            name: "Gemini", apiURL: "https://generativelanguage.googleapis.com/v1beta/openai/"),
        ModelProvider(name: "Ollama", apiURL: "http://localhost:11434/v1"),
        ModelProvider(name: "Open AI", apiURL: "https://api.openai.com/v1"),
        ModelProvider(name: "Open Router", apiURL: "https://openrouter.ai/api/v1"),
    ]
}

/// Reasoning effort values offered by the preset editor's picker. Any value can be typed;
/// a nil preset value omits the parameter so the endpoint uses the model default.
enum ReasoningEffort {
    static let predefinedValues = [
        "none", "minimal", "low", "medium", "high", "xhigh", "max",
    ]
}

/// Which OpenAI-compatible endpoint a preset talks to. The preset URL stays the base URL
/// (e.g. https://api.openai.com/v1); the mode decides which path is appended.
enum APIMode: String, Codable, CaseIterable {
    case chatCompletions = "chat_completions"
    case responses

    /// Unknown stored values fall back to Chat Completions so one bad value cannot make
    /// every saved preset undecodable.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = APIMode(rawValue: raw) ?? .chatCompletions
    }

    var title: String {
        switch self {
        case .chatCompletions:
            return NSLocalizedString(
                "preset.editor.apiMode.chatCompletions", value: "Chat Completions",
                comment: "API mode option that sends requests to /chat/completions")
        case .responses:
            return NSLocalizedString(
                "preset.editor.apiMode.responses", value: "Responses",
                comment: "API mode option that sends requests to /responses")
        }
    }

    /// Endpoint for this mode. A base URL that already ends in the endpoint path is used as is.
    func endpointURL(_ base: URL) -> URL {
        let path = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch self {
        case .chatCompletions:
            if path.hasSuffix("chat/completions") {
                return base
            }
            if path.hasSuffix("chat") {
                return base.appendingPathComponent("completions")
            }
            return base.appendingPathComponent("chat").appendingPathComponent("completions")
        case .responses:
            return path.hasSuffix("responses") ? base : base.appendingPathComponent("responses")
        }
    }
}

struct ActivePreset {
    let id: UUID
    let name: String
    let url: String
    let model: String
    let systemPrompt: String
    let prompt: String
    let reasoningEffort: String?
    let apiMode: APIMode
    let apiKey: String
}

/// A saved configuration describing how to talk to a model endpoint.
///
/// NOTE: The API key is NOT stored in plaintext. It's stored in
/// `encryptedKeyCombinedBase64`, which is the AES.GCM sealed box
/// (nonce + ciphertext + tag), Base64-encoded.
struct Preset: Codable, Equatable, Identifiable {
    let id: UUID

    // Display / routing
    var name: String  // User-visible label, e.g. "OpenAI GPT-4"
    var url: String  // API endpoint / base URL
    var model: String  // Model identifier on that endpoint

    // Prompts
    var systemPrompt: String  // System / role / behavior prompt
    var prompt: String  // Default user / instruction prompt

    // Request options
    var reasoningEffort: String?  // nil => model default
    var apiMode: APIMode?  // nil => Chat Completions (presets saved before this field existed)

    // Credentials (encrypted)
    var encryptedKeyCombinedBase64: String

    init(
        id: UUID = UUID(),
        name: String,
        url: String,
        model: String,
        systemPrompt: String,
        prompt: String,
        reasoningEffort: String?,
        apiMode: APIMode?,
        encryptedKeyCombinedBase64: String
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.model = model
        self.systemPrompt = systemPrompt
        self.prompt = prompt
        self.reasoningEffort = reasoningEffort
        self.apiMode = apiMode
        self.encryptedKeyCombinedBase64 = encryptedKeyCombinedBase64
    }
}
