import Cocoa
import Foundation

enum NetworkError: Error {
    case invalidURL
    case connectionError(Error)
    case invalidResponse
    case httpError(Int, String)
    case noData
}

enum HTTPClient {
    private static var currentTask: URLSessionDataTask?

    static func request(
        url: URL,
        method: String = "POST",
        apiKey: String? = nil,
        body: Data? = nil,
        timeout: TimeInterval = 600,
        completion: @escaping (Result<Data, NetworkError>) -> Void
    ) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body

        currentTask?.cancel()
        currentTask = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                if (error as NSError).code != NSURLErrorCancelled {
                    completion(.failure(.connectionError(error)))
                }
                return
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                completion(.failure(.invalidResponse))
                return
            }

            guard let data else {
                completion(.failure(.noData))
                return
            }

            guard httpResponse.statusCode == 200 else {
                let details = String(data: data, encoding: .utf8) ?? ""
                completion(.failure(.httpError(httpResponse.statusCode, details)))
                return
            }

            log(String(data: data, encoding: .utf8) ?? "")
            completion(.success(data))
        }
        currentTask?.resume()
    }
}

/// Converts between the chat-completions message format, which VOCR keeps internally,
/// and the Responses API request and reply formats.
enum ResponsesAPI {
    struct Usage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let total_tokens: Int?
    }

    struct OutputItem: Decodable {
        let type: String
        let content: [OutputContent]?
        let call_id: String?
        let name: String?
        let arguments: String?
    }

    struct OutputContent: Decodable {
        let type: String
        let text: String?
    }

    struct Reply: Decodable {
        let output: [OutputItem]
        let usage: Usage?

        /// Text of all assistant output messages.
        var text: String {
            output.filter { $0.type == "message" }
                .flatMap { $0.content ?? [] }
                .compactMap { $0.type == "output_text" ? $0.text : nil }
                .joined(separator: "\n")
        }
    }

    /// Converts a chat-completions conversation into Responses API input items.
    static func input(_ messages: [[String: Any]]) -> [[String: Any]] {
        messages.flatMap { message -> [[String: Any]] in
            let role = message["role"] as? String ?? "user"
            if role == "tool" {
                return [
                    [
                        "type": "function_call_output",
                        "call_id": message["tool_call_id"] as? String ?? "",
                        "output": message["content"] as? String ?? "",
                    ]
                ]
            }

            var items: [[String: Any]] = []
            if let text = message["content"] as? String, !text.isEmpty {
                items.append(["role": role, "content": text])
            } else if let content = message["content"] as? [[String: Any]] {
                items.append(["role": role, "content": content.map(contentPart)])
            }

            for toolCall in message["tool_calls"] as? [[String: Any]] ?? [] {
                let function = toolCall["function"] as? [String: Any] ?? [:]
                items.append([
                    "type": "function_call",
                    "call_id": toolCall["id"] as? String ?? "",
                    "name": function["name"] as? String ?? "",
                    "arguments": function["arguments"] as? String ?? "{}",
                ])
            }
            return items
        }
    }

    private static func contentPart(_ part: [String: Any]) -> [String: Any] {
        if part["type"] as? String == "image_url",
            let imageURL = part["image_url"] as? [String: Any],
            let url = imageURL["url"] as? String
        {
            return ["type": "input_image", "image_url": url]
        }
        return ["type": "input_text", "text": part["text"] as? String ?? ""]
    }

    /// Responses API tools are flat (no nested "function") and default to strict schemas.
    static func tools(_ tools: [[String: Any]]) -> [[String: Any]] {
        tools.map { tool in
            var converted = tool["function"] as? [String: Any] ?? tool
            converted["type"] = "function"
            if converted["strict"] == nil {
                converted["strict"] = false
            }
            return converted
        }
    }

    /// Converts a chat-completions `json_schema` (name, schema, strict) into a `text.format`.
    static func textFormat(jsonSchema: [String: Any]) -> [String: Any] {
        var format = jsonSchema
        format["type"] = "json_schema"
        return ["format": format]
    }
}

enum OpenAIAPI {

    struct ModelsResponse: Decodable {
        struct Model: Decodable {
            let id: String
        }
        let data: [Model]
    }

    struct Response: Decodable {
        struct Usage: Decodable {
            let prompt_tokens: Int
            let completion_tokens: Int
            let total_tokens: Int
        }

        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String
            }

            let message: Message
        }
        let usage: Usage
        let choices: [Choice]
    }

    static func getModels(
        _ apiURL: String, _ apiKey: String, completion: @escaping (Result<[String], Error>) -> Void
    ) {
        guard let base = URL(string: apiURL) else {
            alert(
                NSLocalizedString(
                    "error.invalid_url", value: "Invalid URL",
                    comment: "Error message for invalid URL"), apiURL)
            completion(.failure(NetworkError.invalidURL))
            return
        }

        HTTPClient.request(
            url: base.appendingPathComponent("models"),
            method: "GET",
            apiKey: apiKey,
            timeout: 60
        ) { result in
            switch result {
            case .success(let data):
                do {
                    let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
                    var ids = decoded.data.map { $0.id }
                    ids.sort()
                    completion(.success(ids))
                } catch {
                    completion(.failure(error))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    static func ask(image: CGImage, system: String, prompt: String) {
        describe(image: image, system: system, prompt: prompt, followUp: false) { description in
            NSSound(contentsOfFile: "/System/Library/Sounds/Pop.aiff", byReference: true)?.play()
            sleep(1)
            Accessibility.speak(description)
        }
    }

    static func describe(
        image: CGImage,
        system: String,
        prompt: String,
        followUp: Bool,
        completion: @escaping (String) -> Void
    ) {
        guard let preset = PresetManager.shared.activePreset() else {
            return
        }
        guard let base64Image = ScreenCapture.base64(image, type: .jpeg) else {
            completion("")
            return
        }
        if !AIConversationSession.shared.messages.isEmpty && followUp {
            let message: [String: Any] = [
                "role": "user",
                "content": [
                    [
                        "type": "text",
                        "text": prompt,
                    ]
                ],
            ]
            AIConversationSession.shared.messages.append(message)
        } else {
            let message: [String: Any] = [
                "role": "user",
                "content": [
                    [
                        "type": "text",
                        "text": prompt,
                    ],
                    [
                        "type": "image_url",
                        "image_url": [
                            "url": "data:image/jpeg;base64,\(base64Image)"
                        ],
                    ],
                ],
            ]

            AIConversationSession.shared.messages = [
                [
                    "role": "system",
                    "content": system,
                ],
                message,
            ]
        }

        let messages = AIConversationSession.shared.messages
        let wantsJSON = system.contains("JSON")
        var jsonBody: [String: Any] = ["model": preset.model]
        switch preset.apiMode {
        case .chatCompletions:
            jsonBody["messages"] = messages
            if let reasoningEffort = preset.reasoningEffort {
                jsonBody["reasoning_effort"] = reasoningEffort
            }
            if wantsJSON {
                jsonBody["response_format"] = [
                    "type": "json_schema",
                    "json_schema": Settings.exploreResponseSchema,
                ]
            }
        case .responses:
            jsonBody["input"] = ResponsesAPI.input(messages)
            jsonBody["store"] = false
            if let reasoningEffort = preset.reasoningEffort {
                jsonBody["reasoning"] = ["effort": reasoningEffort]
            }
            if wantsJSON {
                jsonBody["text"] = ResponsesAPI.textFormat(
                    jsonSchema: Settings.exploreResponseSchema)
            }
        }

        guard let jsonData = try? JSONSerialization.data(withJSONObject: jsonBody, options: [])
        else {
            completion("")
            return
        }

        guard let base = URL(string: preset.url) else {
            alert(
                NSLocalizedString(
                    "error.invalid_url", value: "Invalid URL",
                    comment: "Error message for invalid URL"), preset.url)
            completion("")
            return
        }

        Accessibility.speakWithSynthesizer(
            String(
                format: NSLocalizedString(
                    "dialog.asking.message", value: "Asking %@... Please wait...",
                    comment: "Speech message when making a request to an AI service"),
                preset.model))

        HTTPClient.request(
            url: preset.apiMode.endpointURL(base),
            apiKey: preset.apiKey,
            body: jsonData
        ) { result in
            switch result {
            case .failure(let error):
                showNetworkError(error)
                completion("")
            case .success(let data):
                handleDescriptionResponse(
                    data, modelName: preset.model, apiMode: preset.apiMode,
                    completion: completion)
            }
        }
    }

    private static func handleDescriptionResponse(
        _ data: Data,
        modelName: String,
        apiMode: APIMode,
        completion: @escaping (String) -> Void
    ) {
        log("\(modelName): \(String(data: data, encoding: .utf8) ?? "")")
        do {
            let description: String
            let tokens: (prompt: Int?, completion: Int?, total: Int?)
            switch apiMode {
            case .chatCompletions:
                let response = try JSONDecoder().decode(Response.self, from: data)
                guard let firstChoice = response.choices.first else { return }
                description = firstChoice.message.content
                tokens = (
                    response.usage.prompt_tokens, response.usage.completion_tokens,
                    response.usage.total_tokens
                )
            case .responses:
                let reply = try JSONDecoder().decode(ResponsesAPI.Reply.self, from: data)
                description = reply.text
                tokens = (
                    reply.usage?.input_tokens, reply.usage?.output_tokens,
                    reply.usage?.total_tokens
                )
            }
            var usage = "Prompt tokens: \(tokens.prompt.map(String.init) ?? "?")"
            usage += "\nCompletion tokens: \(tokens.completion.map(String.init) ?? "?")"
            usage += "\nTotal tokens: \(tokens.total.map(String.init) ?? "?")"
            copyToClipboard("\(description)\n\(usage)")
            completion(description)
        } catch {
            alert(
                NSLocalizedString(
                    "error.decoding_json", value: "Error decoding JSON",
                    comment: "Error message when JSON decoding fails"), "\(error)")
            completion(
                NSLocalizedString(
                    "error.parse_json", value: "Error: Could not parse JSON.",
                    comment: "Error message when JSON cannot be parsed"))
        }
    }

    private static func showNetworkError(_ error: NetworkError) {
        switch error {
        case .connectionError(let underlying):
            alert(
                NSLocalizedString(
                    "error.connection.title", value: "Connection error",
                    comment: "Alert title for connection errors"),
                underlying.localizedDescription)
        case .invalidResponse:
            alert(
                NSLocalizedString(
                    "error.response.invalid.title", value: "Invalid response from server",
                    comment: "Alert title for invalid server response"),
                NSLocalizedString(
                    "error.response.invalid.message", value: "No valid HTTP response object",
                    comment: "Alert message when no valid HTTP response is received"))
        case .httpError(let statusCode, let details):
            alert(
                NSLocalizedString(
                    "error.http.title", value: "HTTP Error", comment: "Alert title for HTTP errors"),
                String(
                    format: NSLocalizedString(
                        "error.http.message", value: "Status code %d: %@",
                        comment: "Alert message for HTTP error with status code and details"),
                    statusCode, details))
        case .noData:
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "error.nodata.message", value: "No data received from server.",
                    comment: "Speech message when no data is received from server"))
        case .invalidURL:
            alert(
                NSLocalizedString(
                    "error.invalid_url", value: "Invalid URL",
                    comment: "Error message for invalid URL"), "")
        }
    }
}

final class AIConversationSession {
    static let shared = AIConversationSession()

    var messages: [[String: Any]] = []

    private init() {}
}
