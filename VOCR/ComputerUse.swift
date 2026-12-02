import Carbon
import Cocoa
import HotKey

enum ComputerUseError: Error {
    case invalidURL
    case missingBundledResource(String)
    case screenshotFailed
    case cancelled
    case paused
    case invalidResponse(String)
}

private enum ComputerUseApprovalDecision {
    case cancel
    case approveOnce
    case approveAll
}

/// The choice in the task prompt, the pause dialog or the resume dialog.
private enum ComputerUseDialogChoice {
    /// Perform or resume, with the text from the prompt (nil in the pause dialog).
    case proceed(prompt: String?, approveAll: Bool)
    case pause
    case abort
    case cancel
}

/// Tunables for ComputerUseController. Grouped so behavior knobs are discoverable in one place.
private enum ComputerUseConfig {
    /// Per-request HTTP timeout. Long-running tool-call turns can take minutes; this caps a single call.
    static let apiTimeoutSeconds: TimeInterval = 600
}

final class ComputerUseController {

    static let shared = ComputerUseController()

    private var running = false
    private var cancelled = false
    private var currentTask: URLSessionDataTask?
    private var currentWindowRect = CGRect.zero
    private var lastPrompt = ""
    private var textContext: [String] = []
    private var currentTurn = 0
    private var approveAllActionsForCurrentTask = false
    private var hasAnnouncedAIRequestForCurrentTask = false
    private var conversationMessages: [[String: Any]] = []
    private var hasLoggedConversationForCurrentTask = false
    private var hasAcceptedCriticalWarning = false
    private var currentPreset: ActivePreset?
    private var paused = false
    private var pauseRequested = false
    private var controlDialogOpen = false
    private var pendingInitialInput: String?
    /// True from sending a request (or starting the first announcement) until `turnStopped` runs on the main queue.
    private var turnActive = false
    /// A resume instruction given while the paused turn was still finishing; `turnStopped` sends it.
    private var pendingResumeInstruction: String?

    // Tracking for clipboard report
    private var actionLog: [String] = []
    private var totalInputTokens = 0
    private var totalOutputTokens = 0
    private var totalCachedTokens = 0
    private var preApprovedByModel = false

    private lazy var riskyWords: [String] =
        localizedRiskyWordsString
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }

    private var localizedRiskyWordsString: String {
        NSLocalizedString(
            "computerUse.riskyWords",
            value:
                "buy, purchase, pay, checkout, order, submit, send, post, share, upload, delete, remove, archive, sign in, login, password, credential, confirm, transfer, unsubscribe",
            comment: "Comma-separated words and phrases that trigger computer use action approval")
    }

    private init() {}

    /// The computer use shortcut: starts a task, or while one runs, pauses it and offers to pause or abort,
    /// or while paused, offers to resume or abort.
    func showPrompt() {
        if running {
            showControlDialog()
            return
        }

        guard hasAcceptedCriticalWarning || criticalWarningDialog() else {
            return
        }

        guard case .proceed(let prompt?, let approveAll) = promptDialog(value: lastPrompt) else {
            return
        }

        lastPrompt = prompt
        start(prompt: prompt, approveAll: approveAll)
    }

    private func showControlDialog() {
        guard !controlDialogOpen else { return }
        controlDialogOpen = true
        defer { controlDialogOpen = false }

        if paused {
            let defaultResumePrompt = NSLocalizedString(
                "computerUse.resumePrompt.defaultValue", value: "Resume the task.",
                comment: "Default text in the prompt dialog when resuming paused computer use")
            switch promptDialog(value: defaultResumePrompt, resuming: true) {
            case .proceed(let prompt, _):
                let instruction = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                resume(instruction: instruction.isEmpty ? nil : instruction)
            case .abort:
                abort()
            case .pause, .cancel:
                break
            }
            return
        }

        // Pause first so the model cannot act on the screen while the dialog is open.
        pause()
        switch pauseDialog() {
        case .pause:
            // The synthesizer, because VoiceOver cuts off its own speech when it reads the window behind the closed dialog.
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "computerUse.paused", value: "Computer use paused.",
                    comment: "Speech when computer use is paused"))
        case .abort:
            abort()
        case .proceed, .cancel:
            resume(instruction: nil)
        }
    }

    func abort() {
        guard running else { return }
        // Otherwise the stopping turn finishes the task through `turnStopped` or `fail`.
        let finishNow = paused && !turnActive
        cancelled = true
        paused = false
        pauseRequested = false
        currentTask?.cancel()
        Accessibility.stopSpeaking()
        // The synthesizer, because VoiceOver cuts off its own speech when it reads the window behind the closed dialog.
        Accessibility.speakWithSynthesizer(
            NSLocalizedString(
                "computerUse.stopped", value: "Computer use stopped.",
                comment: "Speech when a computer use task is stopped"))
        if finishNow {
            finish(message: nil)
        }
    }

    func toggleAssistantSpeech() {
        guard running else { return }
        Settings.readAssistantSpeech.toggle()
        Settings.save()

        if !Settings.readAssistantSpeech {
            Accessibility.stopSpeaking()
        }

        Accessibility.speak(
            Settings.readAssistantSpeech
                ? NSLocalizedString(
                    "computerUse.assistantSpeechOn", value: "Assistant speech on.",
                    comment: "Speech when assistant text messages are enabled")
                : NSLocalizedString(
                    "computerUse.assistantSpeechOff", value: "Assistant speech off.",
                    comment: "Speech when assistant text messages are disabled"))
    }

    private func pause() {
        paused = true
        pauseRequested = true
        currentTask?.cancel()
        Accessibility.stopSpeaking()
    }

    private func start(prompt: String, approveAll: Bool = false) {
        guard let preset = PresetManager.shared.activePreset() else {
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "computerUse.noPreset", value: "No active AI preset is selected.",
                    comment: "Speech when computer use has no preset"))
            return
        }

        guard Accessibility.isTrusted(ask: true) else {
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "computerUse.accessibilityRequired",
                    value: "Accessibility permission is required for computer use.",
                    comment: "Speech when accessibility permission is missing"))
            return
        }

        guard let rect = Navigation.getWindow(), rect.width > 0, rect.height > 0 else {
            if Navigation.windowSelectionCancelled { return }
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "computerUse.noWindow", value: "Could not access the frontmost window.",
                    comment: "Speech when frontmost window is unavailable"))
            return
        }

        currentWindowRect = rect
        running = true
        cancelled = false
        currentPreset = preset
        paused = false
        pauseRequested = false
        pendingResumeInstruction = nil
        pendingInitialInput = nil
        currentTurn = 1
        approveAllActionsForCurrentTask = approveAll
        hasAnnouncedAIRequestForCurrentTask = false
        conversationMessages = []
        hasLoggedConversationForCurrentTask = false
        Shortcuts.deactivateNavigationShortcuts()
        Shortcuts.activateComputerUseShortcuts()

        // Reset tracking for new session
        actionLog = []
        totalInputTokens = 0
        totalOutputTokens = 0
        totalCachedTokens = 0

        pendingInitialInput = buildInput(prompt: prompt)

        // The announcement counts as the first turn; `turnStopped` then sends the initial request.
        turnActive = true
        announceAIRequestIfNeeded(model: preset.model) { [weak self] in
            self?.endTurn(preset: preset)
        }
    }

    private func finish(message: String?) {
        let wasCancelled = cancelled
        resetTaskState()

        if wasCancelled {
            completeCancelledTask()
            return
        }

        if let message = message, !message.isEmpty {
            textContext.append("Assistant: \(message)")
            copyToClipboard(message)
            if Settings.readAssistantSpeech {
                Accessibility.speakWithSynthesizer(message)
            }
        }

        appendFinalUsage()
        copyLogToClipboard(status: message ?? "Completed")

        Accessibility.speak(
            NSLocalizedString(
                "computerUse.finished", value: "Computer use finished.",
                comment: "Speech when computer use finishes"))
        logConversationJSON(status: message ?? "Completed")
    }

    private func fail(_ error: Error) {
        let wasCancelled = cancelled || (error as NSError).code == NSURLErrorCancelled
        resetTaskState()

        if wasCancelled {
            completeCancelledTask()
            return
        }

        let message = String(
            format: NSLocalizedString(
                "computerUse.failed", value: "Computer use failed: %@",
                comment: "Speech when computer use fails"), "\(error)")
        Accessibility.speakWithSynthesizer(message)
        actionLog.append(message)

        appendFinalUsage()
        copyLogToClipboard(status: "Error: \(error)")

        alert(
            NSLocalizedString(
                "computerUse.errorTitle", value: "Computer Use Error",
                comment: "Alert title for computer use errors"), "\(error)")
        logConversationJSON(status: "Error: \(error)")
    }

    private func resetTaskState() {
        running = false
        cancelled = false
        paused = false
        pauseRequested = false
        turnActive = false
        pendingResumeInstruction = nil
        currentTask = nil
        currentPreset = nil
        pendingInitialInput = nil
        approveAllActionsForCurrentTask = false
        hasAnnouncedAIRequestForCurrentTask = false
        Shortcuts.deactivateComputerUseShortcuts()
    }

    private func completeCancelledTask() {
        let cancelMsg = NSLocalizedString(
            "computerUse.stopped", value: "Computer use stopped.",
            comment: "Speech when a computer use task is stopped")
        if actionLog.last != cancelMsg {
            actionLog.append(cancelMsg)
        }
        appendFinalUsage()
        copyLogToClipboard(status: "Cancelled")
        logConversationJSON(status: "Cancelled")
    }

    private func appendFinalUsage() {
        let total = totalInputTokens + totalOutputTokens
        let message =
            "Final Usage - Total: \(total) [input: \(totalInputTokens) (cached: \(totalCachedTokens)), output: \(totalOutputTokens)]"
        log(message)
        actionLog.append(message)
    }

    private func announceAIRequestIfNeeded(model: String, completion: (() -> Void)? = nil) {
        guard !hasAnnouncedAIRequestForCurrentTask else {
            completion?()
            return
        }

        hasAnnouncedAIRequestForCurrentTask = true
        Accessibility.speakWithSynthesizer(
            aiRequestAnnouncement(model: model),
            completion: completion)
    }

    private func aiRequestAnnouncement(model: String) -> String {
        String(
            format: NSLocalizedString(
                "dialog.asking.message", value: "Asking %@... Please wait...",
                comment: "Speech message when making a request to an AI service"),
            model)
    }

    private func buildInput(prompt: String) -> String {
        textContext = ["User: \(prompt)"]
        return prompt
    }

    private func resume(instruction: String?) {
        guard let preset = currentPreset else {
            fail(ComputerUseError.invalidResponse("No active preset for paused computer use."))
            return
        }

        if let instruction {
            textContext.append("User: \(instruction)")
        }

        paused = false
        pauseRequested = false
        // A turn that is still stopping (a tool action or a cancelled request) continues through `turnStopped`.
        if turnActive {
            pendingResumeInstruction = instruction
            return
        }
        continueTask(preset: preset, instruction: instruction)
    }

    /// Dispatches `turnStopped` to the main queue, where the dialogs change the pause state, so the two are ordered.
    private func endTurn(messages: [[String: Any]]? = nil, preset: ActivePreset) {
        DispatchQueue.main.async { [weak self] in
            self?.turnStopped(messages: messages, preset: preset)
        }
    }

    /// Ends the current turn: finishes a cancelled task, waits while paused, or sends the next request.
    private func turnStopped(messages: [[String: Any]]?, preset: ActivePreset) {
        turnActive = false
        guard running else { return }
        if cancelled {
            finish(message: nil)
            return
        }
        if let messages {
            conversationMessages = messages
        }
        guard !paused else { return }

        let instruction = pendingResumeInstruction
        pendingResumeInstruction = nil
        continueTask(preset: preset, instruction: instruction)
    }

    private func continueTask(preset: ActivePreset, instruction: String?) {
        if conversationMessages.isEmpty, let pendingInitialInput {
            var input = pendingInitialInput
            if let instruction {
                input += "\n\nAdditional instruction after pause:\n\(instruction)"
            }
            sendInitialRequest(preset: preset, input: input)
            return
        }

        sendScreenshot(messages: conversationMessages, preset: preset, instruction: instruction)
    }

    private func criticalWarningDialog() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = NSLocalizedString(
            "computerUse.criticalWarning.title", value: "USE AT YOUR OWN RISK",
            comment: "Title for computer use critical warning dialog")
        alert.informativeText = NSLocalizedString(
            "computerUse.criticalWarning.message",
            value:
                "This add-on uses an AI model to control your computer's mouse and keyboard. The author is not responsible for any irreversible actions, data loss, or other damages this add-on may perform or cause. Please use this tool responsibly and always monitor the add-on while it is running.",
            comment: "Message for computer use critical warning dialog")
        alert.addButton(
            withTitle: NSLocalizedString(
                "button.iAgree", value: "I Agree", comment: "Button title to accept a warning"))
        alert.addButton(
            withTitle: NSLocalizedString(
                "button.disagree", value: "Disagree",
                comment: "Button title to reject a warning"))

        let response = alert.runModal()
        hide()

        if response == .alertFirstButtonReturn {
            hasAcceptedCriticalWarning = true
            return true
        }

        return false
    }

    /// Pause (Return), Stop Task, or Cancel (Escape), which continues the task.
    private func pauseDialog() -> ComputerUseDialogChoice {
        let alert = controlAlert(
            defaultButton: NSLocalizedString(
                "button.pause", value: "Pause", comment: "Button title to pause computer use"),
            withAbortButton: true)
        alert.informativeText = NSLocalizedString(
            "computerUse.pauseDialog.message",
            value: "The task is paused while this dialog is open. Cancel continues it.",
            comment:
                "Message in the dialog shown when pressing the computer use shortcut during a task")

        switch showDialog(alert) {
        case .alertFirstButtonReturn: return .pause
        case .alertSecondButtonReturn: return .abort
        default: return .cancel
        }
    }

    /// The task prompt: Perform (Return) or Cancel (Escape). When resuming: Resume (Return), Stop Task, or Cancel (Escape).
    private func promptDialog(value: String, resuming: Bool = false) -> ComputerUseDialogChoice {
        let alert = controlAlert(
            defaultButton: resuming
                ? NSLocalizedString(
                    "button.resume", value: "Resume",
                    comment: "Button title to resume paused computer use")
                : NSLocalizedString(
                    "button.perform", value: "Perform", comment: "Button title to perform a task"),
            withAbortButton: resuming)

        let approveAllButton = NSButton(
            checkboxWithTitle: NSLocalizedString(
                "dialog.approveAll.checkbox", value: "Approve all",
                comment: "Checkbox label for pre-approving all computer use actions"),
            target: nil, action: nil)

        let (accessoryView, inputTextView) = DialogBuilder.textInput(
            initialText: value, extraView: approveAllButton)
        alert.accessoryView = accessoryView

        switch showDialog(alert, focusing: inputTextView) {
        case .alertFirstButtonReturn:
            return .proceed(prompt: inputTextView.string, approveAll: approveAllButton.state == .on)
        case .alertSecondButtonReturn where resuming:
            return .abort
        default:
            return .cancel
        }
    }

    private func controlAlert(defaultButton: String, withAbortButton: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString(
            "computerUse.dialog.title", value: "Computer Use",
            comment: "Title for computer use prompt dialog")
        alert.addButton(withTitle: defaultButton)
        if withAbortButton {
            alert.addButton(
                withTitle: NSLocalizedString(
                    "button.stopTask", value: "Stop Task",
                    comment: "Button title to stop and end a computer use task"))
        }
        let cancelButton = alert.addButton(
            withTitle: NSLocalizedString(
                "button.cancel", value: "Cancel", comment: "Button title to cancel an action"))
        // Set explicitly: NSAlert only maps Escape to a button titled exactly "Cancel", which translations may not be.
        cancelButton.keyEquivalent = "\u{1b}"
        return alert
    }
}

// MARK: - Chat Completions API

extension ComputerUseController {

    private struct ChatCompletionResponse: Decodable {
        let choices: [Choice]
        let usage: Usage?
    }

    private struct Usage: Decodable {
        let prompt_tokens: Int?
        let completion_tokens: Int?
        let total_tokens: Int?
        let prompt_tokens_details: TokenDetails?
        let input_tokens: Int?
        let output_tokens: Int?
        let input_tokens_details: TokenDetails?
    }

    private struct TokenDetails: Decodable {
        let cached_tokens: Int?
    }

    private struct Choice: Decodable {
        let message: AssistantMessage
    }

    private struct AssistantMessage: Decodable {
        let role: String?
        let content: String?
        let tool_calls: [ToolCall]?
    }

    private struct ToolCall: Decodable {
        let id: String
        let type: String?
        let function: ToolFunction
    }

    private struct ToolFunction: Decodable {
        let name: String
        let arguments: String
    }

    /// Responses API reply, converted to the chat-completions shape the rest of the controller uses.
    private struct ResponsesAPIResponse: Decodable {
        let output: [ResponsesAPI.OutputItem]
        let usage: Usage?

        var chatCompletionResponse: ChatCompletionResponse {
            let text = ResponsesAPI.Reply(output: output, usage: nil).text
            let toolCalls = output.compactMap { item -> ToolCall? in
                guard item.type == "function_call", let callID = item.call_id, let name = item.name
                else { return nil }
                return ToolCall(
                    id: callID, type: "function",
                    function: ToolFunction(name: name, arguments: item.arguments ?? "{}"))
            }
            let message = AssistantMessage(
                role: "assistant", content: text.isEmpty ? nil : text,
                tool_calls: toolCalls.isEmpty ? nil : toolCalls)
            return ChatCompletionResponse(choices: [Choice(message: message)], usage: usage)
        }
    }

    private struct ComputerAction: Decodable {
        let type: String
        let target: String?
        let x: Int?
        let y: Int?
        let scrollX: Int?
        let scrollY: Int?
        let button: String?
        let modifiers: [String]?
        let text: String?
        let keys: [String]?
        let path: [DragPoint]?
        let durationMS: Int?

        enum CodingKeys: String, CodingKey {
            case type
            case action
            case confirm
            case target
            case x
            case y
            case scrollX
            case scrollY
            case scroll_x
            case scroll_y
            case button
            case text
            case keys
            case modifiers
            case path
            case duration_ms
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type =
                try container.decodeIfPresent(String.self, forKey: .confirm)
                ?? container.decodeIfPresent(String.self, forKey: .action)
                ?? container.decode(String.self, forKey: .type)
            target = try container.decodeIfPresent(String.self, forKey: .target)
            x = try Self.decodeIntegerIfPresent(container, forKey: .x)
            y = try Self.decodeIntegerIfPresent(container, forKey: .y)
            scrollX =
                try Self.decodeIntegerIfPresent(container, forKey: .scroll_x)
                ?? Self.decodeIntegerIfPresent(container, forKey: .scrollX)
            scrollY =
                try Self.decodeIntegerIfPresent(container, forKey: .scroll_y)
                ?? Self.decodeIntegerIfPresent(container, forKey: .scrollY)
            button = try container.decodeIfPresent(String.self, forKey: .button)
            modifiers = try container.decodeIfPresent([String].self, forKey: .modifiers)
            text = try container.decodeIfPresent(String.self, forKey: .text)
            keys = try container.decodeIfPresent([String].self, forKey: .keys)
            path = try container.decodeIfPresent([DragPoint].self, forKey: .path)
            durationMS = try Self.decodeIntegerIfPresent(container, forKey: .duration_ms)
        }

        private static func decodeIntegerIfPresent(
            _ container: KeyedDecodingContainer<CodingKeys>,
            forKey key: CodingKeys
        ) throws -> Int? {
            if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
                return value
            }

            if let value = try? container.decodeIfPresent(Double.self, forKey: key) {
                return Int(value.rounded())
            }

            if let value = try? container.decodeIfPresent(String.self, forKey: key),
                let integer = Int(value)
            {
                return integer
            }

            return nil
        }
    }

    private struct DragPoint: Decodable {
        let x: Int
        let y: Int

        init(from decoder: Decoder) throws {
            if var container = try? decoder.unkeyedContainer() {
                x = try Self.decodeInteger(from: &container)
                y = try Self.decodeInteger(from: &container)
            } else {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                x = try Self.decodeInteger(container, forKey: .x)
                y = try Self.decodeInteger(container, forKey: .y)
            }
        }

        enum CodingKeys: String, CodingKey {
            case x
            case y
        }

        private static func decodeInteger(
            _ container: KeyedDecodingContainer<CodingKeys>,
            forKey key: CodingKeys
        ) throws -> Int {
            if let value = try? container.decode(Int.self, forKey: key) {
                return value
            }

            if let value = try? container.decode(Double.self, forKey: key) {
                return Int(value.rounded())
            }

            if let value = try? container.decode(String.self, forKey: key),
                let integer = Int(value)
            {
                return integer
            }

            throw DecodingError.typeMismatch(
                Int.self,
                DecodingError.Context(
                    codingPath: container.codingPath + [key],
                    debugDescription: "Expected integer coordinate."))
        }

        private static func decodeInteger(from container: inout UnkeyedDecodingContainer) throws
            -> Int
        {
            if let value = try? container.decode(Int.self) {
                return value
            }

            if let value = try? container.decode(Double.self) {
                return Int(value.rounded())
            }

            if let value = try? container.decode(String.self), let integer = Int(value) {
                return integer
            }

            throw DecodingError.typeMismatch(
                Int.self,
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "Expected integer coordinate."))
        }
    }

    private var systemInstruction: String? {
        guard
            let data = loadBundledData(
                name: "portable_computer_use_system_message", ext: "txt"),
            var instruction = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        let osName = "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = .current
        let dateString = formatter.string(from: Date())
        let timezoneString = TimeZone.current.abbreviation() ?? ""
        let fullDateString = "\(dateString) \(timezoneString)"

        instruction = instruction.replacingOccurrences(
            of: "{os}", with: osName, options: .caseInsensitive)
        instruction = instruction.replacingOccurrences(
            of: "{date}", with: fullDateString, options: .caseInsensitive)
        instruction = instruction.replacingOccurrences(
            of: "{risky_words}", with: localizedRiskyWordsString, options: .caseInsensitive)

        return instruction
    }

    private var computerTools: [[String: Any]]? {
        guard
            let data = loadBundledData(name: "portable_computer_use_tools", ext: "json"),
            let tools = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            return nil
        }

        return tools
    }

    private func sendInitialRequest(
        preset: ActivePreset,
        input: String
    ) {
        guard let systemInstruction else {
            fail(
                ComputerUseError.missingBundledResource("portable_computer_use_system_message.txt"))
            return
        }

        guard let screenshotMessage = makeScreenshotUserMessage(text: input) else {
            fail(ComputerUseError.screenshotFailed)
            return
        }

        let messages: [[String: Any]] = [
            ["role": "system", "content": systemInstruction],
            screenshotMessage,
        ]

        guard !paused else { return }
        sendChatRequest(messages: messages, preset: preset)
    }

    private func sendScreenshot(
        messages: [[String: Any]],
        preset: ActivePreset,
        instruction: String? = nil
    ) {
        let description = "Screenshot."
        if actionLog.last != description {
            actionLog.append(description)
        }

        guard
            let screenshotMessage = makeScreenshotUserMessage(
                text: screenshotText(for: messages, instruction: instruction))
        else {
            fail(ComputerUseError.screenshotFailed)
            return
        }

        guard !paused else { return }
        sendChatRequest(messages: messages + [screenshotMessage], preset: preset)
    }

    private func sendChatRequest(messages: [[String: Any]], preset: ActivePreset) {
        let requestMessages = sanitizedMessagesForRequest(messages)
        conversationMessages = requestMessages
        turnActive = true

        guard let computerTools else {
            fail(ComputerUseError.missingBundledResource("portable_computer_use_tools.json"))
            return
        }

        var body: [String: Any]
        switch preset.apiMode {
        case .responses:
            body = [
                "model": preset.model,
                "input": ResponsesAPI.input(requestMessages),
                "tools": ResponsesAPI.tools(computerTools),
                "tool_choice": "auto",
                "store": false,
            ]
            if let reasoningEffort = preset.reasoningEffort {
                body["reasoning"] = ["effort": reasoningEffort]
            }
        case .chatCompletions:
            body = [
                "model": preset.model,
                "messages": requestMessages,
                "tools": computerTools,
                "tool_choice": "auto",
            ]
            if let reasoningEffort = preset.reasoningEffort {
                body["reasoning_effort"] = reasoningEffort
            }
        }

        send(body: body, preset: preset) { [weak self] result in
            self?.handleResponseResult(result, preset: preset, messages: requestMessages)
        }
    }

    private func send(
        body: [String: Any],
        preset: ActivePreset,
        completion: @escaping (Result<ChatCompletionResponse, Error>) -> Void
    ) {
        guard let base = URL(string: preset.url) else {
            completion(.failure(ComputerUseError.invalidURL))
            return
        }

        var request = URLRequest(url: preset.apiMode.endpointURL(base))
        request.httpMethod = "POST"
        request.timeoutInterval = ComputerUseConfig.apiTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(preset.apiKey)", forHTTPHeaderField: "Authorization")

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        } catch {
            completion(.failure(error))
            return
        }

        announceAIRequestIfNeeded(model: preset.model)

        currentTask = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let httpResponse = response as? HTTPURLResponse else {
                completion(.failure(ComputerUseError.invalidResponse("No HTTP response.")))
                return
            }

            guard let data = data else {
                completion(.failure(ComputerUseError.invalidResponse("No response data.")))
                return
            }

            log(String(data: data, encoding: .utf8) ?? "")

            guard httpResponse.statusCode == 200 else {
                let message = String(data: data, encoding: .utf8) ?? ""
                completion(
                    .failure(
                        ComputerUseError.invalidResponse(
                            "Status code \(httpResponse.statusCode): \(message)")))
                return
            }

            do {
                let decoded =
                    preset.apiMode == .responses
                    ? try JSONDecoder().decode(ResponsesAPIResponse.self, from: data)
                        .chatCompletionResponse
                    : try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
                completion(.success(decoded))
            } catch {
                completion(.failure(error))
            }
        }

        currentTask?.resume()
    }

    private func handleResponseResult(
        _ result: Result<ChatCompletionResponse, Error>,
        preset: ActivePreset,
        messages: [[String: Any]]
    ) {
        if cancelled {
            finish(message: nil)
            return
        }

        switch result {
        case .failure(let error):
            if (error as NSError).code == NSURLErrorCancelled {
                // Pausing cancels the request.
                endTurn(preset: preset)
                return
            }
            fail(error)
        case .success(let response):
            currentTask = nil
            handle(response: response, preset: preset, messages: messages)
        }
    }

    private func handle(
        response: ChatCompletionResponse,
        preset: ActivePreset,
        messages: [[String: Any]]
    ) {
        if cancelled {
            finish(message: nil)
            return
        }

        var turnMsg = "Turn \(currentTurn)"
        currentTurn += 1

        if let usage = response.usage {
            let inputTokens = usage.prompt_tokens ?? usage.input_tokens ?? 0
            let outputTokens = usage.completion_tokens ?? usage.output_tokens ?? 0
            let totalTokens = usage.total_tokens ?? (inputTokens + outputTokens)
            let cached =
                usage.prompt_tokens_details?.cached_tokens
                ?? usage.input_tokens_details?.cached_tokens ?? 0

            totalInputTokens += inputTokens
            totalOutputTokens += outputTokens
            totalCachedTokens += cached
            turnMsg +=
                ": \(totalTokens) tokens [input: \(inputTokens) (cached: \(cached)), output: \(outputTokens)]"
        }

        log(turnMsg)
        actionLog.append(turnMsg)
        preApprovedByModel = false

        let assistantMessages = responseMessages(response)
        for message in assistantMessages {
            actionLog.append("Assistant: \(message)")
        }

        guard let assistantMessage = response.choices.first?.message else {
            finish(message: assistantMessages.last)
            return
        }

        var updatedMessages = messages
        updatedMessages.append(assistantMessagePayload(assistantMessage))
        conversationMessages = updatedMessages

        let toolCalls = assistantMessage.tool_calls ?? []
        guard !toolCalls.isEmpty else {
            if pauseRequested {
                endTurn(messages: updatedMessages, preset: preset)
                return
            }
            finish(message: assistantMessages.last)
            return
        }

        if Settings.readAssistantSpeech {
            for message in assistantMessages {
                if !Settings.readAssistantSpeech || pauseRequested || cancelled {
                    break
                }
                Accessibility.speakWithSynthesizerSynchronous(message)
            }
        }

        if pauseRequested {
            appendCancelledToolResults(for: toolCalls, to: &updatedMessages)
            endTurn(messages: updatedMessages, preset: preset)
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            do {
                for index in toolCalls.indices {
                    if self.cancelled {
                        break
                    }
                    if self.pauseRequested {
                        let remainingToolCalls = Array(toolCalls[index...])
                        self.appendCancelledToolResults(
                            for: remainingToolCalls, to: &updatedMessages)
                        break
                    }

                    let toolCall = toolCalls[index]
                    let result = try self.execute(toolCall: toolCall)
                    updatedMessages.append([
                        "role": "tool",
                        "tool_call_id": toolCall.id,
                        "content": result,
                    ])
                    self.conversationMessages = updatedMessages
                }
                self.endTurn(messages: updatedMessages, preset: preset)
            } catch {
                self.fail(error)
            }
        }
    }

    private func appendCancelledToolResults(
        for toolCalls: [ToolCall], to messages: inout [[String: Any]]
    ) {
        for toolCall in toolCalls {
            let result =
                "cancelled|computer_use_paused||Tool call was canceled because the user paused computer use."
            actionLog.append(result)
            messages.append([
                "role": "tool",
                "tool_call_id": toolCall.id,
                "content": result,
            ])
        }
    }

    private func responseMessages(_ response: ChatCompletionResponse) -> [String] {
        response.choices.compactMap { $0.message.content }.filter { !$0.isEmpty }
    }

    private func formatCompactResult(
        action: ComputerAction, status: String, valueOverride: String? = nil
    ) -> String {
        let actionType = action.type
        let target = action.target ?? ""
        var value = valueOverride ?? ""

        if valueOverride == nil {
            switch actionType {
            case "click", "double_click", "triple_click", "move":
                if let x = action.x, let y = action.y {
                    value = "\(x),\(y)"
                }
            case "scroll":
                let sx = action.scrollX ?? 0
                let sy = action.scrollY ?? 0
                value = "\(sx),\(sy)"
            case "drag":
                value = "\(action.path?.count ?? 0) points"
            case "type":
                value = action.text ?? ""
            case "keypress":
                value = (action.keys ?? []).joined(separator: "+")
            case "wait":
                value = "\(action.durationMS ?? 1000)ms"
            default:
                break
            }
        }

        return "\(status)|\(actionType)|\(value)|\(target)"
    }

    private func execute(toolCall: ToolCall) throws -> String {
        guard toolCall.function.name == "computer" else {
            throw ComputerUseError.invalidResponse("Unsupported tool: \(toolCall.function.name)")
        }

        guard let data = toolCall.function.arguments.data(using: .utf8) else {
            throw ComputerUseError.invalidResponse("Invalid tool arguments.")
        }

        let action = try JSONDecoder().decode(ComputerAction.self, from: data)

        if pauseRequested {
            return formatCompactResult(
                action: action, status: "cancelled", valueOverride: "User paused computer use")
        }

        do {
            if action.type == "confirm" {
                if approveAllActionsForCurrentTask {
                    preApprovedByModel = true
                    return formatCompactResult(
                        action: action, status: "pass",
                        valueOverride: "User approved (auto): \(action.target ?? "")")
                }

                let decision = approve(action: action.target ?? "Confirm action?")
                if decision == .approveOnce || decision == .approveAll {
                    if decision == .approveAll {
                        approveAllActionsForCurrentTask = true
                    }
                    preApprovedByModel = true
                    return formatCompactResult(
                        action: action, status: "pass",
                        valueOverride: "User approved: \(action.target ?? "")")
                } else {
                    throw ComputerUseError.cancelled
                }
            }

            try perform(action)
        } catch {
            if case .cancelled = error as? ComputerUseError {
                throw error
            }
            if case .paused = error as? ComputerUseError {
                return formatCompactResult(
                    action: action, status: "cancelled", valueOverride: "User paused computer use")
            }
            return formatCompactResult(action: action, status: "fail")
        }

        switch action.type {
        case "cursor_position":
            let position = cursorPosition()
            let value = "\(Int(position.x)),\(Int(position.y))"
            return formatCompactResult(action: action, status: "pass", valueOverride: value)
        case "screenshot":
            return formatCompactResult(
                action: action, status: "pass", valueOverride: "Fresh screenshot attached")
        default:
            return formatCompactResult(action: action, status: "pass")
        }
    }

    private func sanitizedMessagesForRequest(_ messages: [[String: Any]]) -> [[String: Any]] {
        let latestToolCallIndex = messages.indices.last { index in
            guard messages[index]["role"] as? String == "assistant" else { return false }
            return messages[index]["tool_calls"] != nil
        }

        var trimmedMessages: [[String: Any]] = []
        for index in messages.indices {
            let message = messages[index]
            let role = message["role"] as? String

            if role == "assistant", message["tool_calls"] != nil, index != latestToolCallIndex {
                if let content = message["content"] as? String, !content.isEmpty {
                    trimmedMessages.append([
                        "role": "assistant",
                        "content": content,
                    ])
                }
                continue
            }

            if role == "tool" {
                guard let latestToolCallIndex, index > latestToolCallIndex else {
                    continue
                }
            }

            trimmedMessages.append(message)
        }

        var sanitizedMessages = trimmedMessages
        var keptLatestImage = false

        for index in sanitizedMessages.indices.reversed() {
            guard let content = sanitizedMessages[index]["content"] as? [[String: Any]] else {
                continue
            }

            var sanitizedContent: [[String: Any]] = []
            var removedImage = false
            for item in content.reversed() {
                if item["type"] as? String == "image_url" {
                    if !keptLatestImage {
                        sanitizedContent.append(item)
                        keptLatestImage = true
                    } else {
                        removedImage = true
                    }
                } else {
                    sanitizedContent.append(item)
                }
            }

            let restoredContent = Array(sanitizedContent.reversed())
            if removedImage, isRefreshScreenshotMessage(restoredContent) {
                sanitizedMessages.remove(at: index)
            } else if removedImage,
                let compactedContent = compactedScreenshotContent(restoredContent)
            {
                sanitizedMessages[index]["content"] = compactedContent
            } else if removedImage, restoredContent.count == 1,
                let first = restoredContent.first,
                first["type"] as? String == "text",
                let text = first["text"] as? String
            {
                sanitizedMessages[index]["content"] = text
            } else {
                sanitizedMessages[index]["content"] = restoredContent
            }
        }

        return sanitizedMessages
    }

    private func isRefreshScreenshotMessage(_ content: [[String: Any]]) -> Bool {
        guard content.count == 1,
            let first = content.first,
            first["type"] as? String == "text",
            let text = first["text"] as? String
        else {
            return false
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("Latest screenshot.")
    }

    private func compactedScreenshotContent(_ content: [[String: Any]]) -> String? {
        guard content.count == 1,
            let textItem = content.first,
            textItem["type"] as? String == "text",
            let text = textItem["text"] as? String,
            let range = text.range(of: "\n\nLatest screenshot.")
        else {
            return nil
        }

        let prefix = String(text[..<range.lowerBound])
        guard prefix.hasPrefix("Previous tool result:") else {
            return nil
        }

        return prefix
    }

    private func screenshotText(for messages: [[String: Any]], instruction: String? = nil) -> String
    {
        let toolResults = latestToolResults(in: messages)
        let trimmedInstruction = instruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !toolResults.isEmpty else {
            guard !trimmedInstruction.isEmpty else {
                return "Latest screenshot."
            }
            return """
                User instruction:
                \(trimmedInstruction)

                Latest screenshot.
                """
        }

        guard !trimmedInstruction.isEmpty else {
            return """
                Previous tool result:
                \(toolResults.map { "- \($0)" }.joined(separator: "\n"))

                Latest screenshot.
                """
        }

        return """
            Previous tool result:
            \(toolResults.map { "- \($0)" }.joined(separator: "\n"))

            User instruction:
            \(trimmedInstruction)

            Latest screenshot.
            """
    }

    private func latestToolResults(in messages: [[String: Any]]) -> [String] {
        guard
            let latestToolCallIndex = messages.indices.last(where: { index in
                guard messages[index]["role"] as? String == "assistant" else { return false }
                return messages[index]["tool_calls"] != nil
            })
        else {
            return []
        }
        guard latestToolCallIndex + 1 < messages.endIndex else {
            return []
        }

        var results: [String] = []
        for message in messages[(latestToolCallIndex + 1)...] {
            guard message["role"] as? String == "tool" else {
                continue
            }
            if let content = message["content"] as? String, !content.isEmpty {
                results.append(content)
            }
        }

        return results
    }

    private func assistantMessagePayload(_ message: AssistantMessage) -> [String: Any] {
        var payload: [String: Any] = [
            "role": message.role ?? "assistant"
        ]

        if let content = message.content {
            payload["content"] = content
        }

        if let toolCalls = message.tool_calls {
            payload["tool_calls"] = toolCalls.map { toolCall in
                [
                    "id": toolCall.id,
                    "type": toolCall.type ?? "function",
                    "function": [
                        "name": toolCall.function.name,
                        "arguments": toolCall.function.arguments,
                    ],
                ]
            }
        }

        return payload
    }

    private func loadBundledData(name: String, ext: String) -> Data? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext),
            let data = try? Data(contentsOf: url)
        {
            return data
        }

        let localURL =
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("tools")
            .appendingPathComponent("\(name).\(ext)")
        return try? Data(contentsOf: localURL)
    }
}

// MARK: - Screenshots

extension ComputerUseController {

    private func captureCurrentScreenshot() -> CGImage? {
        if let rect = Navigation.getWindow(), rect.width > 0, rect.height > 0 {
            currentWindowRect = rect
        }
        return ScreenCapture.capture(rect: currentWindowRect)
    }

    private func makeScreenshotUserMessage(text: String) -> [String: Any]? {
        Accessibility.speakWithSynthesizerSynchronous(
            NSLocalizedString(
                "computerUse.screenshot", value: "Screenshot.",
                comment: "Speech before computer use takes a screenshot"))

        guard let originalImage = captureCurrentScreenshot() else {
            return nil
        }

        let targetWidth = Int(currentWindowRect.width)
        let targetHeight = Int(currentWindowRect.height)

        guard
            let resizedImage = ScreenCapture.resized(
                originalImage, width: targetWidth, height: targetHeight),
            let screenshotBase64 = ScreenCapture.base64(resizedImage, type: .png)
        else {
            return nil
        }

        let screenshotText = """
            \(text)

            \(latestScreenshotMetadata(targetWidth: targetWidth, targetHeight: targetHeight))

            Screenshot size: \(targetWidth)x\(targetHeight) pixels. Coordinates for the computer tool must be relative to this screenshot, with x from 0 to \(max(0, targetWidth - 1)) and y from 0 to \(max(0, targetHeight - 1)).
            """

        return [
            "role": "user",
            "content": [
                [
                    "type": "text",
                    "text": screenshotText,
                ],
                [
                    "type": "image_url",
                    "image_url": [
                        "url": "data:image/png;base64,\(screenshotBase64)"
                    ],
                ],
            ],
        ]
    }

    private func latestScreenshotMetadata(targetWidth: Int, targetHeight: Int) -> String {
        let target = frontmostWindowMetadata()

        return """
            App: \(target.appName) \(target.appVersion)
            Window title: \(target.windowTitle)
            Window size: \(targetWidth)x\(targetHeight) points
            """
    }

    private func frontmostWindowMetadata() -> (
        appName: String, appVersion: String, windowTitle: String
    ) {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return ("Unknown App", "unknown version", "Untitled")
        }

        let appName = app.localizedName ?? "Unknown App"
        let windowTitle = app.windows().first?.value(of: "AXTitle")
        let normalizedTitle =
            (windowTitle?.isEmpty == false) ? windowTitle! : "Untitled"

        return (appName, applicationVersion(for: app), normalizedTitle)
    }

    private func applicationVersion(for app: NSRunningApplication) -> String {
        guard let appURL = app.bundleURL, let bundle = Bundle(url: appURL) else {
            return "unknown version"
        }

        return bundleVersion(bundle: bundle)
    }

    private func bundleVersion(bundle: Bundle) -> String {
        if let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String,
            !shortVersion.isEmpty
        {
            return shortVersion
        }

        if let buildVersion = bundle.object(forInfoDictionaryKey: kCFBundleVersionKey as String)
            as? String,
            !buildVersion.isEmpty
        {
            return buildVersion
        }

        return "unknown version"
    }

    private func copyLogToClipboard(status: String) {
        let logLines = actionLog.joined(separator: "\n")

        let report = """
            --- VOCR Computer Use Session Report ---
            Prompt: \(lastPrompt)
            Status: \(status)

            Action Log:
            \(logLines)
            ---------------------------------------
            """

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)

        log("Computer use report copied to clipboard.")
    }

    private func logConversationJSON(status: String) {
        guard !hasLoggedConversationForCurrentTask else { return }
        hasLoggedConversationForCurrentTask = true

        let payload: [String: Any] = [
            "status": status,
            "messages": redactedImageBinary(in: conversationMessages),
        ]

        guard JSONSerialization.isValidJSONObject(payload),
            let data = try? JSONSerialization.data(
                withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
            let json = String(data: data, encoding: .utf8)
        else {
            log("Computer use conversation JSON could not be serialized.")
            return
        }

        log("Computer use conversation JSON:\n\(json)")
    }

    private func redactedImageBinary(in messages: [[String: Any]]) -> [[String: Any]] {
        messages.map { message in
            var message = message
            guard let content = message["content"] as? [[String: Any]] else {
                return message
            }

            message["content"] = content.map { item in
                var item = item
                if var imageURL = item["image_url"] as? [String: Any],
                    let url = imageURL["url"] as? String,
                    url.hasPrefix("data:image/")
                {
                    imageURL["url"] = "[image data redacted]"
                    item["image_url"] = imageURL
                }
                return item
            }
            return message
        }
    }
}

// MARK: - Action execution

extension ComputerUseController {

    private func perform(_ action: ComputerAction) throws {
        if cancelled {
            throw ComputerUseError.cancelled
        }
        if pauseRequested {
            throw ComputerUseError.paused
        }

        let logDescription = actionDescription(action, full: true)
        actionLog.append(logDescription)

        if requiresApproval(logDescription) && !approveAllActionsForCurrentTask {
            if preApprovedByModel {
                preApprovedByModel = false
            } else {
                switch approve(action: logDescription) {
                case .cancel:
                    abort()
                    throw ComputerUseError.cancelled
                case .approveOnce:
                    break
                case .approveAll:
                    approveAllActionsForCurrentTask = true
                }
            }
        }

        Accessibility.speakWithSynthesizerSynchronous(actionDescription(action, full: false))
        if pauseRequested {
            throw ComputerUseError.paused
        }
        try execute(action: action)
    }

    private func execute(action: ComputerAction) throws {
        switch action.type {
        case "click":
            guard let point = point(for: action) else { return }
            withModifiers(action.modifiers) {
                click(point: point, button: action.button, clickCount: 1)
            }
        case "double_click":
            guard let point = point(for: action) else { return }
            withModifiers(action.modifiers) {
                click(point: point, button: action.button, clickCount: 2)
            }
        case "triple_click":
            guard let point = point(for: action) else { return }
            withModifiers(action.modifiers) {
                click(point: point, button: action.button, clickCount: 3)
            }
        case "move":
            guard let point = point(for: action) else { return }
            moveMouse(to: point)
        case "scroll":
            guard let point = point(for: action) else { return }
            withModifiers(action.modifiers) {
                moveMouse(to: point)
                scroll(
                    deltaX: Double(action.scrollX ?? 0), deltaY: Double(action.scrollY ?? 0))
            }
        case "drag":
            let points = (action.path ?? []).map { globalPoint(x: $0.x, y: $0.y) }
            guard points.count >= 2 else { return }
            withModifiers(action.modifiers) {
                drag(points: points)
            }
        case "type":
            typeText(action.text ?? "")
        case "keypress":
            pressKeyCombination(action.keys ?? [])
        case "wait":
            let duration = Double(action.durationMS ?? 1000) / 1000.0
            Thread.sleep(forTimeInterval: max(0, duration))
        case "screenshot":
            break
        case "cursor_position":
            break
        default:
            throw ComputerUseError.invalidResponse("Unsupported action: \(action.type)")
        }
    }

    private func point(for action: ComputerAction) -> CGPoint? {
        guard let x = action.x, let y = action.y else { return nil }
        return globalPoint(x: x, y: y)
    }

    private func globalPoint(x: Int, y: Int) -> CGPoint {
        // Model provides x, y in pixels (relative to the screenshot)
        // Since we resized the screenshot to point dimensions, mapping is now 1:1
        let pointX = CGFloat(x)
        let pointY = CGFloat(y)
        return CGPoint(x: currentWindowRect.minX + pointX, y: currentWindowRect.minY + pointY)
    }

    private func actionDescription(_ action: ComputerAction, full: Bool = true) -> String {
        let target = action.target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetSuffix = target.isEmpty ? "" : " \(target)"

        if !full {
            switch action.type {
            case "click": return "Click\(targetSuffix)."
            case "double_click": return "Double click\(targetSuffix)."
            case "triple_click": return "Triple click\(targetSuffix)."
            case "move": return "Move\(targetSuffix)."
            case "scroll": return "Scroll\(targetSuffix)."
            case "drag": return "Drag\(targetSuffix)."
            case "type": return "Type\(targetSuffix)."
            case "keypress": return "Press\(targetSuffix)."
            case "wait": return "Wait\(targetSuffix)."
            case "screenshot": return "Screenshot\(targetSuffix)."
            case "cursor_position": return "Cursor position\(targetSuffix)."
            default: return "\(action.type.capitalized)\(targetSuffix)."
            }
        }

        let x = action.x != nil ? " at \(Int(action.x!))" : ""
        let y = action.y != nil ? ", \(Int(action.y!))" : ""
        let coords = "\(x)\(y)"

        switch action.type {
        case "click":
            return "Click\(targetSuffix)\(coords)."
        case "double_click":
            return "Double click\(targetSuffix)\(coords)."
        case "triple_click":
            return "Triple click\(targetSuffix)\(coords)."
        case "move":
            return "Move\(targetSuffix) to\(coords)."
        case "scroll":
            let sx = action.scrollX != nil ? " x:\(Int(action.scrollX!))" : ""
            let sy = action.scrollY != nil ? " y:\(Int(action.scrollY!))" : ""
            return "Scroll\(targetSuffix)\(coords)\(sx)\(sy)."
        case "drag":
            let count = action.path?.count ?? 0
            return "Drag\(targetSuffix) through \(count) points."
        case "type":
            return "Type\(targetSuffix) \"\(action.text ?? "")\"."
        case "keypress":
            return "Press\(targetSuffix) \((action.keys ?? []).joined(separator: "+"))."
        case "wait":
            return "Wait\(targetSuffix)."
        case "screenshot":
            return "Screenshot\(targetSuffix)."
        case "cursor_position":
            return "Cursor position\(targetSuffix)."
        default:
            return "Perform \(action.type)\(targetSuffix)\(coords)."
        }
    }

    private func requiresApproval(_ actionDescription: String) -> Bool {
        let lowercased = actionDescription.lowercased()
        return riskyWords.contains { lowercased.contains($0) }
    }

    private func approve(action: String) -> ComputerUseApprovalDecision {
        let semaphore = DispatchSemaphore(value: 0)
        var decision = ComputerUseApprovalDecision.cancel

        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString(
                "computerUse.approval.title", value: "Approve Computer Use Action?",
                comment: "Title for computer use approval dialog")
            alert.informativeText = action
            alert.addButton(
                withTitle: NSLocalizedString(
                    "button.approveOnce", value: "Approve Once",
                    comment: "Button title to approve one computer use action"))
            alert.addButton(
                withTitle: NSLocalizedString(
                    "button.approveAll", value: "Approve All",
                    comment: "Button title to approve all remaining computer use actions"))
            alert.addButton(
                withTitle: NSLocalizedString(
                    "button.cancel", value: "Cancel", comment: "Button title to cancel an action"))
            alert.buttons[0].keyEquivalent = "\r"
            alert.buttons[2].keyEquivalent = "\u{1b}"
            switch showDialog(alert, focusing: alert.buttons[0]) {
            case .alertFirstButtonReturn:
                decision = .approveOnce
            case .alertSecondButtonReturn:
                decision = .approveAll
            default:
                decision = .cancel
            }
            semaphore.signal()
        }

        semaphore.wait()
        Thread.sleep(forTimeInterval: 0.1)
        return decision
    }

    private func moveMouse(to point: CGPoint) {
        CGEvent(
            mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point,
            mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    private func click(point: CGPoint, button: String?, clickCount: Int) {
        let mouseButton = cgMouseButton(button)
        let downType = cgMouseDownType(button)
        let upType = cgMouseUpType(button)

        for clickIndex in 1...clickCount {
            let down = CGEvent(
                mouseEventSource: nil, mouseType: downType, mouseCursorPosition: point,
                mouseButton: mouseButton)
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            down?.post(tap: .cghidEventTap)

            let up = CGEvent(
                mouseEventSource: nil, mouseType: upType, mouseCursorPosition: point,
                mouseButton: mouseButton)
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            up?.post(tap: .cghidEventTap)
        }
    }

    private func drag(points: [CGPoint]) {
        guard let first = points.first else { return }
        moveMouse(to: first)

        CGEvent(
            mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: first,
            mouseButton: .left)?.post(tap: .cghidEventTap)

        for point in points.dropFirst() {
            CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: point,
                mouseButton: .left)?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.03)
        }

        if let last = points.last {
            CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: last,
                mouseButton: .left)?.post(tap: .cghidEventTap)
        }
    }

    private func scroll(deltaX: Double, deltaY: Double) {
        let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(-deltaY),
            wheel2: Int32(deltaX), wheel3: 0)
        event?.post(tap: .cghidEventTap)
    }

    private func typeText(_ text: String) {
        // Paste via clipboard so VoiceOver passes the input through even when it hasn't
        // entered typing mode on the field (e.g. Spotlight, which ignores CGEvent key presses
        // after a programmatic click but accepts Cmd+V).
        let pasteboard = NSPasteboard.general
        let previous = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) {
            pressKeyCombination(["cmd", "v"])
            Thread.sleep(forTimeInterval: 0.1)
            pasteboard.clearContents()
            if let previous {
                pasteboard.setString(previous, forType: .string)
            }
            return
        }

        // Fallback: character-by-character CGEvent input
        for character in text {
            var utf16 = Array(character.utf16)
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)
            down?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
            down?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.05)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
            up?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
            up?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func pressKey(named key: String) {
        let normalized = key.lowercased()

        if let modifier = modifierFlag(for: normalized) {
            guard let keyCode = modifierKeyCode(for: normalized) else { return }
            postKey(keyCode, keyDown: true, flags: modifier)
            postKey(keyCode, keyDown: false, flags: [])
            return
        }

        guard let keyCode = keyCode(for: normalized) else {
            typeText(key)
            return
        }

        postKey(keyCode, keyDown: true, flags: [])
        postKey(keyCode, keyDown: false, flags: [])
    }

    private func pressKeyCombination(_ keys: [String]) {
        guard !keys.isEmpty else { return }

        let normalizedKeys = keys.map { $0.lowercased() }
        let modifierKeys = normalizedKeys.filter { modifierFlag(for: $0) != nil }
        let nonModifierKeys = normalizedKeys.filter { modifierFlag(for: $0) == nil }

        if modifierKeys.isEmpty || nonModifierKeys.isEmpty {
            for key in keys {
                pressKey(named: key)
            }
            return
        }

        let flags = modifierKeys.compactMap { modifierFlag(for: $0) }.reduce(CGEventFlags()) {
            partialResult, flag in
            partialResult.union(flag)
        }
        let modifierKeyCodes = modifierKeys.compactMap { modifierKeyCode(for: $0) }

        for keyCode in modifierKeyCodes {
            postKey(keyCode, keyDown: true, flags: flags)
        }

        for key in nonModifierKeys {
            if let keyCode = keyCode(for: key) {
                postKey(keyCode, keyDown: true, flags: flags)
                postKey(keyCode, keyDown: false, flags: flags)
            } else {
                typeText(key)
            }
        }

        for keyCode in modifierKeyCodes.reversed() {
            postKey(keyCode, keyDown: false, flags: flags)
        }
    }

    private func withModifiers(_ keys: [String]?, action: () -> Void) {
        let modifiers = (keys ?? []).compactMap { modifierFlag(for: $0.lowercased()) }
        let flags = modifiers.reduce(CGEventFlags()) { partialResult, flag in
            partialResult.union(flag)
        }
        let keyCodes = (keys ?? []).compactMap { modifierKeyCode(for: $0.lowercased()) }

        for keyCode in keyCodes {
            postKey(keyCode, keyDown: true, flags: flags)
        }

        action()

        for keyCode in keyCodes.reversed() {
            postKey(keyCode, keyDown: false, flags: flags)
        }
    }

    private func cursorPosition() -> CGPoint {
        let global = CGEvent(source: nil)?.location ?? .zero
        return CGPoint(x: global.x - currentWindowRect.minX, y: global.y - currentWindowRect.minY)
    }

    private func postKey(_ keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }

    private func cgMouseButton(_ button: String?) -> CGMouseButton {
        switch button?.lowercased() {
        case "right":
            return .right
        case "middle":
            return .center
        default:
            return .left
        }
    }

    private func cgMouseDownType(_ button: String?) -> CGEventType {
        switch button?.lowercased() {
        case "right":
            return .rightMouseDown
        case "middle":
            return .otherMouseDown
        default:
            return .leftMouseDown
        }
    }

    private func cgMouseUpType(_ button: String?) -> CGEventType {
        switch button?.lowercased() {
        case "right":
            return .rightMouseUp
        case "middle":
            return .otherMouseUp
        default:
            return .leftMouseUp
        }
    }

    private func modifierFlag(for key: String) -> CGEventFlags? {
        switch key {
        case "cmd", "command":
            return .maskCommand
        case "ctrl", "control":
            return .maskControl
        case "shift":
            return .maskShift
        case "option":
            return .maskAlternate
        default:
            return nil
        }
    }

    private func modifierKeyCode(for key: String) -> CGKeyCode? {
        switch key {
        case "cmd", "command":
            return CGKeyCode(kVK_Command)
        case "ctrl", "control":
            return CGKeyCode(kVK_Control)
        case "shift":
            return CGKeyCode(kVK_Shift)
        case "option":
            return CGKeyCode(kVK_Option)
        default:
            return nil
        }
    }

    private func keyCode(for key: String) -> CGKeyCode? {
        let map: [String: Int] = [
            "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space,
            "escape": kVK_Escape, "esc": kVK_Escape, "backspace": kVK_Delete,
            "delete": kVK_ForwardDelete, "arrowleft": kVK_LeftArrow, "left": kVK_LeftArrow,
            "arrowright": kVK_RightArrow, "right": kVK_RightArrow, "arrowup": kVK_UpArrow,
            "up": kVK_UpArrow, "arrowdown": kVK_DownArrow, "down": kVK_DownArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1,
            "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5,
            "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        ]

        if let code = map[key] {
            return CGKeyCode(code)
        }

        if key.hasPrefix("f"), let number = Int(key.dropFirst()) {
            let functionKeys: [Int: Int] = [
                1: kVK_F1, 2: kVK_F2, 3: kVK_F3, 4: kVK_F4, 5: kVK_F5, 6: kVK_F6,
                7: kVK_F7, 8: kVK_F8, 9: kVK_F9, 10: kVK_F10, 11: kVK_F11, 12: kVK_F12,
            ]
            if let code = functionKeys[number] {
                return CGKeyCode(code)
            }
        }

        return nil
    }
}
