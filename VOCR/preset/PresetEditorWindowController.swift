import Cocoa

protocol PresetEditorWindowControllerDelegate: AnyObject {
    func presetEditorDidFinish(_ controller: PresetEditorWindowController)
    func presetEditorDidCancel(_ controller: PresetEditorWindowController)
}

/// Modal sheet for creating or editing a preset.
final class PresetEditorWindowController: NSWindowController {

    weak var delegate: PresetEditorWindowControllerDelegate?

    /// nil => new preset
    /// non-nil => editing existing preset with that UUID
    private var editingPresetID: UUID?

    /// Decrypted key of the preset being edited. Used only for fetching the
    /// model list; never shown in `apiKeyField`.
    private var savedAPIKey = ""

    // MARK: UI elements

    private let contentViewContainer = NSView()

    private let nameField = NSTextField()
    private let providerPopUpButton = NSPopUpButton(frame: .zero)
    private let urlField = NSTextField()
    private let apiModePopUpButton = NSPopUpButton(frame: .zero)
    private let apiKeyField = NSTextField()
    private let modelField = NSTextField()
    private let modelPickerPopUpButton = NSPopUpButton(frame: .zero)
    private let reasoningEffortField = NSTextField()
    private let reasoningEffortPopUpButton = NSPopUpButton(frame: .zero)

    private let systemPromptTextView = NSTextView()
    private let promptTextView = NSTextView()

    private let systemPromptScrollView = NSScrollView()
    private let promptScrollView = NSScrollView()

    private let cancelButton = NSButton(
        title: NSLocalizedString(
            "button.cancel", value: "Cancel", comment: "Cancel button in preset editor"),
        target: nil,
        action: nil
    )
    private let saveButton = NSButton(
        title: NSLocalizedString(
            "button.save", value: "Save", comment: "Save button in preset editor"),
        target: nil,
        action: nil
    )

    // MARK: - Init

    init(editPresetID: UUID?) {
        self.editingPresetID = editPresetID

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 584),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        if editPresetID == nil {
            win.title = NSLocalizedString(
                "preset.editor.title.new", value: "New Preset",
                comment: "Window title for creating a new preset")
        } else {
            win.title = NSLocalizedString(
                "preset.editor.title.edit", value: "Edit Preset",
                comment: "Window title for editing an existing preset")
        }

        super.init(window: win)

        setupUI()
        populateDefaultPromptsForNewPreset()
        populateFieldsFromExistingPreset()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not implemented")
    }

    // MARK: - UI Setup

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.translatesAutoresizingMaskIntoConstraints = false
        l.alignment = .right
        return l
    }

    private func setupScrollTextView(
        _ textView: NSTextView,
        scrollView: NSScrollView,
        minHeight: CGFloat
    ) {
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainerInset = NSSize(width: 4, height: 4)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        scrollView.heightAnchor.constraint(equalToConstant: minHeight)
            .isActive = true
    }

    private func setupUI() {
        guard let window = self.window else { return }

        window.contentView = contentViewContainer
        contentViewContainer.translatesAutoresizingMaskIntoConstraints = false

        if #available(macOS 10.12, *), let layoutGuide = window.contentLayoutGuide as? NSLayoutGuide
        {
            NSLayoutConstraint.activate([
                contentViewContainer.leadingAnchor.constraint(
                    equalTo: layoutGuide.leadingAnchor
                ),
                contentViewContainer.trailingAnchor.constraint(
                    equalTo: layoutGuide.trailingAnchor
                ),
                contentViewContainer.topAnchor.constraint(
                    equalTo: layoutGuide.topAnchor
                ),
                contentViewContainer.bottomAnchor.constraint(
                    equalTo: layoutGuide.bottomAnchor
                ),
            ])
        } else {
            guard let contentView = window.contentView else { return }
            NSLayoutConstraint.activate([
                contentViewContainer.leadingAnchor.constraint(
                    equalTo: contentView.leadingAnchor
                ),
                contentViewContainer.trailingAnchor.constraint(
                    equalTo: contentView.trailingAnchor
                ),
                contentViewContainer.topAnchor.constraint(
                    equalTo: contentView.topAnchor
                ),
                contentViewContainer.bottomAnchor.constraint(
                    equalTo: contentView.bottomAnchor
                ),
            ])
        }

        // Labels
        let nameLabel = makeLabel(
            NSLocalizedString("label.name", value: "Name:", comment: "Label for preset name field"))
        let apiKeyLabel = makeLabel(
            NSLocalizedString("label.apiKey", value: "API Key:", comment: "Label for API key field")
        )
        let systemPromptLabel = makeLabel(
            NSLocalizedString(
                "label.systemPrompt", value: "System Prompt:",
                comment: "Label for system prompt field"))
        let promptLabel = makeLabel(
            NSLocalizedString(
                "label.userPrompt", value: "User Prompt:", comment: "Label for user prompt field"))

        // Text fields
        [nameField, urlField, modelField, reasoningEffortField, apiKeyField].forEach { tf in
            tf.translatesAutoresizingMaskIntoConstraints = false
        }
        nameField.setAccessibilityLabel(
            NSLocalizedString(
                "label.name.accessibility", value: "Name",
                comment: "Accessibility label for preset name field"))
        urlField.placeholderString = NSLocalizedString(
            "placeholder.url", value: "https://", comment: "Placeholder text for provider URL field"
        )
        urlField.setAccessibilityLabel(
            NSLocalizedString(
                "label.url.accessibility", value: "Provider URL",
                comment: "Accessibility label for provider URL field"))
        apiKeyField.setAccessibilityLabel(
            NSLocalizedString(
                "label.apiKey.accessibility", value: "API Key",
                comment: "Accessibility label for API key field"))
        apiKeyField.placeholderString = NSLocalizedString(
            "placeholder.apiKey", value: "Will Not be shown After saving.",
            comment: "Placeholder text for API key field indicating it won't be shown after saving")
        modelField.setAccessibilityLabel(
            NSLocalizedString(
                "label.model.accessibility", value: "Model Name",
                comment: "Accessibility label for model name field"))
        systemPromptTextView.setAccessibilityLabel(
            NSLocalizedString(
                "label.systemPrompt.accessibility", value: "System Prompt",
                comment: "Accessibility label for system prompt field"))
        promptTextView.setAccessibilityLabel(
            NSLocalizedString(
                "label.userPrompt.accessibility", value: "User Prompt",
                comment: "Accessibility label for user prompt field"))

        // Configure provider pop up button (only for new presets)
        providerPopUpButton.translatesAutoresizingMaskIntoConstraints = false
        providerPopUpButton.title = NSLocalizedString(
            "preset.editor.provider", value: "Provider", comment: "Title for provider popup button")
        providerPopUpButton.removeAllItems()
        providerPopUpButton.addItem(
            withTitle: NSLocalizedString(
                "preset.editor.provider", value: "Provider",
                comment: "Title for provider popup button"))
        providerPopUpButton.item(at: 0)?.isHidden = true
        providerPopUpButton.addItems(withTitles: ModelProvider.predefinedProviders.map { $0.name })
        providerPopUpButton.target = self
        providerPopUpButton.action = #selector(providerDidChange)
        providerPopUpButton.menu?.delegate = self
        providerPopUpButton.selectItem(at: 0)
        providerPopUpButton.title = NSLocalizedString(
            "preset.editor.provider", value: "Provider", comment: "Title for provider popup button")

        // Configure API mode pop up button. Unlike the provider picker, it keeps the selection.
        apiModePopUpButton.translatesAutoresizingMaskIntoConstraints = false
        apiModePopUpButton.removeAllItems()
        apiModePopUpButton.addItems(withTitles: APIMode.allCases.map { $0.title })
        apiModePopUpButton.selectItem(at: 0)
        apiModePopUpButton.setAccessibilityLabel(
            NSLocalizedString(
                "label.apiMode.accessibility", value: "API",
                comment: "Accessibility label for the API mode popup button"))

        // Configure model picker pop up button
        modelPickerPopUpButton.translatesAutoresizingMaskIntoConstraints = false
        modelPickerPopUpButton.title = NSLocalizedString(
            "preset.editor.model", value: "Model", comment: "Title for model picker popup button")
        let modelMenu = NSMenu()
        modelMenu.delegate = self
        modelPickerPopUpButton.menu = modelMenu
        modelMenu.addItem(
            withTitle: NSLocalizedString(
                "preset.editor.model", value: "Model",
                comment: "Title for model picker popup button"), action: nil, keyEquivalent: "")
        modelMenu.item(at: 0)?.isHidden = true
        modelPickerPopUpButton.selectItem(at: 0)

        // Accessibility labels for popup buttons
        providerPopUpButton.setAccessibilityLabel(
            NSLocalizedString(
                "label.provider.accessibility", value: "Provider",
                comment: "Accessibility label for provider popup button"))
        modelPickerPopUpButton.setAccessibilityLabel(
            NSLocalizedString(
                "label.modelPicker.accessibility", value: "Model",
                comment: "Accessibility label for model picker popup button"))

        // Configure reasoning effort pop up button and field. An empty field omits the parameter.
        reasoningEffortPopUpButton.translatesAutoresizingMaskIntoConstraints = false
        reasoningEffortPopUpButton.removeAllItems()
        reasoningEffortPopUpButton.addItem(withTitle: reasoningEffortTitle)
        reasoningEffortPopUpButton.item(at: 0)?.isHidden = true
        for value in ReasoningEffort.predefinedValues {
            let item = NSMenuItem(
                title: value, action: #selector(reasoningEffortPicked(_:)), keyEquivalent: "")
            item.target = self
            reasoningEffortPopUpButton.menu?.addItem(item)
        }
        reasoningEffortPopUpButton.menu?.delegate = self
        reasoningEffortPopUpButton.selectItem(at: 0)
        reasoningEffortPopUpButton.setAccessibilityLabel(
            NSLocalizedString(
                "label.reasoningEffortPicker.accessibility", value: "Reasoning Effort",
                comment: "Accessibility label for reasoning effort popup button"))
        reasoningEffortField.placeholderString = NSLocalizedString(
            "placeholder.reasoningEffort", value: "Model Default",
            comment:
                "Placeholder for reasoning effort field; empty sends no reasoning effort parameter")
        reasoningEffortField.setAccessibilityLabel(
            NSLocalizedString(
                "label.reasoningEffort.accessibility", value: "Reasoning Effort Value",
                comment: "Accessibility label for reasoning effort field"))

        // Configure URL and model field delegates to detect manual changes
        urlField.delegate = self
        modelField.delegate = self

        // Scroll text views
        setupScrollTextView(
            systemPromptTextView,
            scrollView: systemPromptScrollView,
            minHeight: 100
        )
        setupScrollTextView(
            promptTextView,
            scrollView: promptScrollView,
            minHeight: 100
        )

        // Buttons
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)
        saveButton.target = self
        saveButton.action = #selector(savePressed)

        // Add subviews
        var views: [NSView] = [
            nameLabel, nameField,
        ]

        // Only add provider pop up button for new presets
        views.append(providerPopUpButton)

        views.append(contentsOf: [
            urlField, apiModePopUpButton,
            apiKeyLabel, apiKeyField,
            modelPickerPopUpButton, modelField,
            reasoningEffortPopUpButton, reasoningEffortField,
            systemPromptLabel, systemPromptScrollView,
            promptLabel, promptScrollView,
            cancelButton, saveButton,
        ])

        views.forEach { contentViewContainer.addSubview($0) }

        // Layout
        let pad: CGFloat = 8
        let labelWidth: CGFloat = 110

        var constraints: [NSLayoutConstraint] = [
            // Row: Name
            nameLabel.leadingAnchor.constraint(
                equalTo: contentViewContainer.leadingAnchor,
                constant: 20
            ),
            nameLabel.topAnchor.constraint(
                equalTo: contentViewContainer.topAnchor,
                constant: 20
            ),
            nameLabel.widthAnchor.constraint(equalToConstant: labelWidth),

            nameField.leadingAnchor.constraint(
                equalTo: nameLabel.trailingAnchor,
                constant: 8
            ),
            nameField.trailingAnchor.constraint(
                equalTo: contentViewContainer.trailingAnchor,
                constant: -20
            ),
            nameField.centerYAnchor.constraint(
                equalTo: nameLabel.centerYAnchor
            ),
        ]

        // Row: Model Provider (only for new presets)
        let urlTopAnchor: NSLayoutYAxisAnchor
        constraints.append(contentsOf: [
            providerPopUpButton.leadingAnchor.constraint(
                equalTo: nameField.leadingAnchor
            ),
            providerPopUpButton.topAnchor.constraint(
                equalTo: nameField.bottomAnchor,
                constant: pad
            ),
            providerPopUpButton.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
        ])
        urlTopAnchor = providerPopUpButton.bottomAnchor

        constraints.append(contentsOf: [
            // Row: URL
            urlField.leadingAnchor.constraint(
                equalTo: nameField.leadingAnchor
            ),
            urlField.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            urlField.topAnchor.constraint(
                equalTo: urlTopAnchor,
                constant: pad
            ),

            // Row: API Mode
            apiModePopUpButton.leadingAnchor.constraint(
                equalTo: nameField.leadingAnchor
            ),
            apiModePopUpButton.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            apiModePopUpButton.topAnchor.constraint(
                equalTo: urlField.bottomAnchor,
                constant: pad
            ),

            // Row: API Key
            apiKeyLabel.leadingAnchor.constraint(
                equalTo: nameLabel.leadingAnchor
            ),
            apiKeyLabel.topAnchor.constraint(
                equalTo: apiModePopUpButton.bottomAnchor,
                constant: pad
            ),
            apiKeyLabel.widthAnchor.constraint(equalToConstant: labelWidth),

            apiKeyField.leadingAnchor.constraint(
                equalTo: apiKeyLabel.trailingAnchor,
                constant: 8
            ),
            apiKeyField.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            apiKeyField.centerYAnchor.constraint(
                equalTo: apiKeyLabel.centerYAnchor
            ),

            // Row: Model
            modelPickerPopUpButton.leadingAnchor.constraint(
                equalTo: nameField.leadingAnchor
            ),
            modelPickerPopUpButton.topAnchor.constraint(
                equalTo: apiKeyField.bottomAnchor,
                constant: pad
            ),

            modelField.leadingAnchor.constraint(
                equalTo: modelPickerPopUpButton.trailingAnchor,
                constant: 8
            ),
            modelField.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            modelField.centerYAnchor.constraint(
                equalTo: modelPickerPopUpButton.centerYAnchor
            ),

            // Row: Reasoning Effort
            reasoningEffortPopUpButton.leadingAnchor.constraint(
                equalTo: nameField.leadingAnchor
            ),
            reasoningEffortPopUpButton.topAnchor.constraint(
                equalTo: modelPickerPopUpButton.bottomAnchor,
                constant: pad
            ),

            reasoningEffortField.leadingAnchor.constraint(
                equalTo: reasoningEffortPopUpButton.trailingAnchor,
                constant: 8
            ),
            reasoningEffortField.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            reasoningEffortField.centerYAnchor.constraint(
                equalTo: reasoningEffortPopUpButton.centerYAnchor
            ),

            // Row: System Prompt
            systemPromptLabel.leadingAnchor.constraint(
                equalTo: nameLabel.leadingAnchor
            ),
            systemPromptLabel.topAnchor.constraint(
                equalTo: reasoningEffortPopUpButton.bottomAnchor,
                constant: pad
            ),
            systemPromptLabel.widthAnchor.constraint(
                equalToConstant: labelWidth
            ),

            systemPromptScrollView.leadingAnchor.constraint(
                equalTo: systemPromptLabel.trailingAnchor,
                constant: 8
            ),
            systemPromptScrollView.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            systemPromptScrollView.topAnchor.constraint(
                equalTo: systemPromptLabel.topAnchor
            ),

            // Row: User Prompt
            promptLabel.leadingAnchor.constraint(
                equalTo: nameLabel.leadingAnchor
            ),
            promptLabel.topAnchor.constraint(
                equalTo: systemPromptScrollView.bottomAnchor,
                constant: pad
            ),
            promptLabel.widthAnchor.constraint(equalToConstant: labelWidth),

            promptScrollView.leadingAnchor.constraint(
                equalTo: promptLabel.trailingAnchor,
                constant: 8
            ),
            promptScrollView.trailingAnchor.constraint(
                equalTo: nameField.trailingAnchor
            ),
            promptScrollView.topAnchor.constraint(
                equalTo: promptLabel.topAnchor
            ),

            // Buttons
            cancelButton.leadingAnchor.constraint(
                greaterThanOrEqualTo: contentViewContainer.leadingAnchor,
                constant: 20
            ),
            cancelButton.bottomAnchor.constraint(
                equalTo: contentViewContainer.bottomAnchor,
                constant: -20
            ),

            saveButton.trailingAnchor.constraint(
                equalTo: contentViewContainer.trailingAnchor,
                constant: -20
            ),
            saveButton.bottomAnchor.constraint(
                equalTo: contentViewContainer.bottomAnchor,
                constant: -20
            ),

            cancelButton.trailingAnchor.constraint(
                equalTo: saveButton.leadingAnchor,
                constant: -12
            ),
            cancelButton.centerYAnchor.constraint(
                equalTo: saveButton.centerYAnchor
            ),
        ])

        NSLayoutConstraint.activate(constraints)
    }

    private func populateFieldsFromExistingPreset() {
        guard let editingID = editingPresetID else { return }

        guard
            let preset = PresetManager.shared.presets.first(where: {
                $0.id == editingID
            })
        else {
            return
        }

        nameField.stringValue = preset.name
        urlField.stringValue = preset.url
        modelField.stringValue = preset.model
        systemPromptTextView.string = preset.systemPrompt
        promptTextView.string = preset.prompt
        reasoningEffortField.stringValue = preset.reasoningEffort ?? ""
        let apiMode = preset.apiMode ?? .chatCompletions
        apiModePopUpButton.selectItem(at: APIMode.allCases.firstIndex(of: apiMode) ?? 0)
        apiKeyField.stringValue = ""

        do {
            savedAPIKey = try SecureCrypto.decryptAPIKey(preset.encryptedKeyCombinedBase64)
        } catch {
            log("PresetEditor: failed to decrypt key for preset \(preset.id.uuidString): \(error)")
            savedAPIKey = ""
        }

        updateProviderAccessibilityValue()
        updateModelAccessibilityValue()
    }

    private func updateProviderAccessibilityValue() {
        let currentURL = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let match = ModelProvider.predefinedProviders.first(where: { $0.apiURL == currentURL })
        providerPopUpButton.setAccessibilityValue(match?.name)
    }

    private func updateModelAccessibilityValue() {
        let currentModel = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        modelPickerPopUpButton.setAccessibilityValue(currentModel.isEmpty ? nil : currentModel)
    }

    private func populateDefaultPromptsForNewPreset() {
        guard editingPresetID == nil else { return }
        systemPromptTextView.string = DefaultPrompts.system
        promptTextView.string = DefaultPrompts.user
    }

    // MARK: - Actions

    @objc private func cancelPressed() {
        delegate?.presetEditorDidCancel(self)
    }

    @objc private func providerDidChange(_ sender: NSPopUpButton) {
        let selectedIndex = sender.indexOfSelectedItem
        let providerIndex = selectedIndex - 1
        guard providerIndex >= 0 && providerIndex < ModelProvider.predefinedProviders.count else {
            return
        }

        let selectedProvider = ModelProvider.predefinedProviders[providerIndex]

        // Populate the URL field
        urlField.stringValue = selectedProvider.apiURL
        updateProviderAccessibilityValue()

        // Reset the button's selection to the title item
        sender.selectItem(at: 0)
        sender.title = NSLocalizedString(
            "preset.editor.provider", value: "Provider", comment: "Title for provider popup button")
    }

    @objc private func savePressed() {
        let name = nameField.stringValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let url = urlField.stringValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let model = modelField.stringValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let systemPrompt = systemPromptTextView.string
        let prompt = promptTextView.string
        let reasoningEffortValue = reasoningEffortField.stringValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let reasoningEffort = reasoningEffortValue.isEmpty ? nil : reasoningEffortValue
        let apiModeIndex = apiModePopUpButton.indexOfSelectedItem
        let apiMode =
            APIMode.allCases.indices.contains(apiModeIndex)
            ? APIMode.allCases[apiModeIndex] : .chatCompletions
        let apiKeyCandidate = apiKeyField.stringValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        do {
            if let editingID = editingPresetID {
                // Update existing preset.
                // Only rotate API key if user actually typed a new one.
                let newKeyOrNil =
                    apiKeyCandidate.isEmpty ? nil : apiKeyCandidate

                try PresetManager.shared.updatePreset(
                    id: editingID,
                    name: name,
                    url: url,
                    model: model,
                    systemPrompt: systemPrompt,
                    prompt: prompt,
                    reasoningEffort: reasoningEffort,
                    apiMode: apiMode,
                    apiKeyPlaintext: newKeyOrNil
                )
            } else {
                // New preset. Require an API key.
                try PresetManager.shared.addPreset(
                    name: name,
                    url: url,
                    model: model,
                    systemPrompt: systemPrompt,
                    prompt: prompt,
                    reasoningEffort: reasoningEffort,
                    apiMode: apiMode,
                    apiKeyPlaintext: apiKeyCandidate
                )
            }

            delegate?.presetEditorDidFinish(self)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = NSLocalizedString(
                "error.preset.saveFailed", value: "Failed to save preset.",
                comment: "Error message when preset save fails")
            alert.informativeText = "\(error)"
            alert.runModal()
        }
    }

    // MARK: - Reasoning effort picker logic

    private var reasoningEffortTitle: String {
        NSLocalizedString(
            "preset.editor.reasoningEffort", value: "Reasoning Effort",
            comment: "Title for reasoning effort popup button")
    }

    private func resetReasoningEffortPopUpButton() {
        reasoningEffortPopUpButton.selectItem(at: 0)
        reasoningEffortPopUpButton.title = reasoningEffortTitle
    }

    @objc private func reasoningEffortPicked(_ sender: NSMenuItem) {
        reasoningEffortField.stringValue = sender.title
        resetReasoningEffortPopUpButton()
    }

    // MARK: - Model picker logic

    /// Build an NSMenu of models and pop it anchored to the Choose… button.
    private func showModelMenu(_ modelIDs: [String]) {
        guard let menu = modelPickerPopUpButton.menu else { return }
        menu.removeAllItems()

        modelPickerPopUpButton.title = NSLocalizedString(
            "preset.editor.model", value: "Model", comment: "Title for model picker popup button")
        menu.addItem(
            withTitle: NSLocalizedString(
                "preset.editor.model", value: "Model",
                comment: "Title for model picker popup button"), action: nil, keyEquivalent: "")
        menu.item(at: 0)?.isHidden = true

        for id in modelIDs {
            let item = NSMenuItem(
                title: id,
                action: #selector(modelPicked(_:)),
                keyEquivalent: ""
            )
            item.target = self
            menu.addItem(item)
        }

        let currentModel = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentModel.isEmpty,
            let matchingItem = menu.items.first(where: { $0.title == currentModel })
        {
            modelPickerPopUpButton.select(matchingItem)
        } else {
            modelPickerPopUpButton.selectItem(at: 0)
        }
    }

    private func showModelLoadingMenu() {
        guard let menu = modelPickerPopUpButton.menu else { return }
        menu.removeAllItems()
        modelPickerPopUpButton.title = NSLocalizedString(
            "preset.editor.model", value: "Model", comment: "Title for model picker popup button")
        menu.addItem(
            withTitle: NSLocalizedString(
                "preset.editor.model", value: "Model",
                comment: "Title for model picker popup button"), action: nil, keyEquivalent: "")
        menu.item(at: 0)?.isHidden = true
        let loadingItem = NSMenuItem(
            title: NSLocalizedString(
                "preset.editor.loading", value: "Loading…",
                comment: "Loading indicator for model list"), action: nil, keyEquivalent: "")
        loadingItem.isEnabled = false
        menu.addItem(loadingItem)
        modelPickerPopUpButton.selectItem(at: 0)
    }

    /// Called when user picks a model from the popup menu.
    @objc private func modelPicked(_ sender: NSMenuItem?) {
        guard let sender = sender else {
            return
        }
        if sender.title
            == NSLocalizedString(
                "preset.editor.model", value: "Model",
                comment: "Title for model picker popup button")
        {
            return
        }
        modelField.stringValue = sender.title
        updateModelAccessibilityValue()
        modelPickerPopUpButton.selectItem(at: 0)
        modelPickerPopUpButton.title = NSLocalizedString(
            "preset.editor.model", value: "Model", comment: "Title for model picker popup button")
    }
}

// MARK: - NSMenuDelegate
extension PresetEditorWindowController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        if menu == modelPickerPopUpButton.menu {
            showModelLoadingMenu()
            let typedKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyForModelList = typedKey.isEmpty ? savedAPIKey : typedKey
            OpenAIAPI.getModels(urlField.stringValue, keyForModelList) {
                [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let ids):
                        self?.showModelMenu(ids)
                    case .failure:
                        menu.cancelTracking()  // Dismiss the menu
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = NSLocalizedString(
                            "error.preset.fetchModelsFailed.title",
                            value: "Failed to fetch models.",
                            comment: "Error message when fetching models fails in preset editor")
                        alert.informativeText = NSLocalizedString(
                            "error.preset.fetchModelsFailed.message",
                            value:
                                "Cannot retrieve the list of models from the server. Please manually type the model name to use.",
                            comment: "Informative text for fetch models failure")
                        alert.runModal()
                    }
                }
            }
        } else if menu == providerPopUpButton.menu {
            let currentURL = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let index = ModelProvider.predefinedProviders.firstIndex(where: {
                $0.apiURL == currentURL
            }
            ) {
                providerPopUpButton.selectItem(at: index + 1)
            } else {
                providerPopUpButton.selectItem(at: 0)
            }
        } else if menu == reasoningEffortPopUpButton.menu {
            let current = reasoningEffortField.stringValue.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if let item = menu.items.dropFirst().first(where: { $0.title == current }) {
                reasoningEffortPopUpButton.select(item)
            } else {
                reasoningEffortPopUpButton.selectItem(at: 0)
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu == modelPickerPopUpButton.menu {
            modelPickerPopUpButton.selectItem(at: 0)
            modelPickerPopUpButton.title = NSLocalizedString(
                "preset.editor.model", value: "Model",
                comment: "Title for model picker popup button")
        } else if menu == providerPopUpButton.menu {
            providerPopUpButton.selectItem(at: 0)
            providerPopUpButton.title = NSLocalizedString(
                "preset.editor.provider", value: "Provider",
                comment: "Title for provider popup button")
        } else if menu == reasoningEffortPopUpButton.menu {
            resetReasoningEffortPopUpButton()
        }
    }
}

// MARK: - NSTextFieldDelegate
extension PresetEditorWindowController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField else { return }

        if textField == urlField {
            // Clear provider selection when URL is manually edited
            providerPopUpButton.selectItem(at: 0)
            providerPopUpButton.title = NSLocalizedString(
                "preset.editor.provider", value: "Provider",
                comment: "Title for provider popup button")
            updateProviderAccessibilityValue()
        } else if textField == modelField {
            updateModelAccessibilityValue()
        }
    }
}
