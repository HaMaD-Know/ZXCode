import Foundation

public enum AIServiceError: LocalizedError {
    case missingAPIKey(AIProviderKind)
    case invalidEndpoint(String)
    case httpError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "No API key configured for \(provider.rawValue). Add your key in Settings -> AI Providers."
        case .invalidEndpoint(let url):
            return "Invalid AI endpoint URL: \(url)"
        case .httpError(let code, let body):
            return "AI provider returned HTTP \(code): \(body)"
        case .invalidResponse:
            return "Unable to decode response from AI provider."
        }
    }
}

public final class AIService: @unchecked Sendable {
    private let keychain: KeychainStore
    private let session: URLSession

    public init(keychain: KeychainStore = .shared, session: URLSession = .shared) {
        self.keychain = keychain
        self.session = session
    }

    public func hasAPIKey(for provider: AIProviderKind) -> Bool {
        guard let key = keychain.getSecret(forKey: provider.keychainAccountKey) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func buildRequest(
        config: AIProviderConfig,
        messages: [AIChatMessage],
        systemPrompt: String,
        apiKey: String
    ) throws -> URLRequest {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch config.provider {
        case .openAI, .openRouter, .custom:
            guard let url = URL(string: "\(base)/chat/completions") else {
                throw AIServiceError.invalidEndpoint(base)
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            if config.provider == .openRouter {
                req.setValue("ZXCode iPadOS IDE", forHTTPHeaderField: "X-Title")
            }
            var apiMessages: [[String: String]] = [["role": "system", "content": systemPrompt]]
            for msg in messages {
                apiMessages.append(["role": msg.role.rawValue, "content": msg.text])
            }
            let payload: [String: Any] = [
                "model": config.model,
                "temperature": config.temperature,
                "messages": apiMessages
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req

        case .gemini:
            let modelPath = config.model.hasPrefix("models/") ? config.model : "models/\(config.model)"
            guard let url = URL(string: "\(base)/\(modelPath):generateContent?key=\(apiKey)") else {
                throw AIServiceError.invalidEndpoint(base)
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let contents: [[String: Any]] = messages.map { msg in
                [
                    "role": msg.role == .assistant ? "model" : "user",
                    "parts": [["text": msg.text]]
                ]
            }
            let payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": contents,
                "generationConfig": ["temperature": config.temperature]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req

        case .anthropic:
            guard let url = URL(string: "\(base)/messages") else {
                throw AIServiceError.invalidEndpoint(base)
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let apiMessages = messages.map { ["role": $0.role == .assistant ? "assistant" : "user", "content": $0.text] }
            let payload: [String: Any] = [
                "model": config.model,
                "max_tokens": 4096,
                "temperature": config.temperature,
                "system": systemPrompt,
                "messages": apiMessages
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return req
        }
    }

    public func sendChat(
        config: AIProviderConfig,
        messages: [AIChatMessage],
        systemPrompt: String
    ) async throws -> String {
        guard let apiKey = keychain.getSecret(forKey: config.provider.keychainAccountKey),
              !apiKey.isEmpty else {
            throw AIServiceError.missingAPIKey(config.provider)
        }

        let request = try buildRequest(config: config, messages: messages, systemPrompt: systemPrompt, apiKey: apiKey)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.invalidResponse
        }

        if !(200...299).contains(http.statusCode) {
            let rawBody = String(data: data, encoding: .utf8) ?? ""
            let safeBody = LogSanitizer.redact(rawBody, secrets: [apiKey])
            throw AIServiceError.httpError(http.statusCode, safeBody)
        }

        return try parseResponseText(data: data, provider: config.provider)
    }

    public func parseResponseText(data: Data, provider: AIProviderKind) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIServiceError.invalidResponse
        }
        switch provider {
        case .openAI, .openRouter, .custom:
            if let choices = json["choices"] as? [[String: Any]],
               let msg = choices.first?["message"] as? [String: Any],
               let content = msg["content"] as? String {
                return content
            }
        case .gemini:
            if let candidates = json["candidates"] as? [[String: Any]],
               let content = candidates.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]],
               let text = parts.first?["text"] as? String {
                return text
            }
        case .anthropic:
            if let content = json["content"] as? [[String: Any]],
               let text = content.first?["text"] as? String {
                return text
            }
        }
        throw AIServiceError.invalidResponse
    }
}
