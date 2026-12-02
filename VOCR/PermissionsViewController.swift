//
//  PermissionsViewController.swift
//  VOCR
//
//  Created by Claude Code on 2/11/26.
//  Copyright © 2026 Chi Kim. All rights reserved.
//

import Cocoa

final class PermissionsViewController: NSViewController {

    // UI Components
    private let headerLabel = NSTextField()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let resetButton = NSButton()

    // Data
    // Screen Recording first, because VOCR must restart before it takes effect.
    private var permissions: [PermissionsManager.Permission] = [
        .screenRecording,
        .accessibility,
        .voiceOver,
        .camera,
        .notifications,
    ]
    private var statuses: [PermissionsManager.Permission: PermissionsManager.PermissionStatus] = [:]
    private var asyncStatusRequest = 0
    /// Rows whose request is waiting for the user or for macOS. Only those rows are disabled.
    private var pendingPermissions: Set<PermissionsManager.Permission> = [] {
        didSet { updateActionButtons() }
    }
    /// Reset All Permissions is running; every button is disabled.
    private var isResetting = false {
        didSet {
            resetButton.isEnabled = !isResetting
            updateActionButtons()
        }
    }
    private var runningApplicationsObservation: NSKeyValueObservation?
    private var voiceOverWasRunning = VoiceOver.isRunning
    /// Checks Accessibility every 2 seconds while the window is visible and Accessibility is not granted, because macOS
    /// has no documented notice of the change and the user grants it in System Settings, outside VOCR.
    private var accessibilityTimer: Timer?

    // Column IDs
    private enum ColumnID {
        static let permission = NSUserInterfaceItemIdentifier("PermissionColumn")
        static let reason = NSUserInterfaceItemIdentifier("ReasonColumn")
        static let action = NSUserInterfaceItemIdentifier("ActionColumn")
    }

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 280))
        setupUI()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        tableView.frame = scrollView.contentView.bounds
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        self.view.window?.makeFirstResponder(tableView)
        stopObserving()
        refreshStatuses()
        updateAccessibilityPolling()
        if tableView.selectedRow < 0 && !permissions.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil)
        // VoiceOver can start or quit while VOCR stays active, which sends no activation notification.
        voiceOverWasRunning = VoiceOver.isRunning
        runningApplicationsObservation = NSWorkspace.shared.observe(\.runningApplications) {
            [weak self] _, _ in
            DispatchQueue.main.async { self?.voiceOverRunningMayHaveChanged() }
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        stopObserving()
    }

    private func stopObserving() {
        NotificationCenter.default.removeObserver(
            self, name: NSApplication.didBecomeActiveNotification, object: nil)
        runningApplicationsObservation = nil
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
    }

    private func updateAccessibilityPolling() {
        let shouldPoll = view.window?.isVisible == true && statuses[.accessibility] != .granted
        guard shouldPoll else {
            accessibilityTimer?.invalidate()
            accessibilityTimer = nil
            return
        }
        guard accessibilityTimer == nil else { return }
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) {
            [weak self] _ in
            self?.setStatus(PermissionsManager.shared.accessibilityStatus(), for: .accessibility)
        }
    }

    private func voiceOverRunningMayHaveChanged() {
        let isRunning = VoiceOver.isRunning
        guard isRunning != voiceOverWasRunning else { return }
        voiceOverWasRunning = isRunning
        refreshStatuses()
    }

    @objc private func appDidBecomeActive() {
        refreshStatuses()
    }

    private func setupUI() {
        headerLabel.isEditable = false
        headerLabel.isSelectable = true
        headerLabel.isBordered = false
        headerLabel.drawsBackground = false
        headerLabel.font = .systemFont(ofSize: 13)
        headerLabel.textColor = .labelColor
        headerLabel.maximumNumberOfLines = 0
        headerLabel.stringValue = NSLocalizedString(
            "permissions.window.instructions",
            value: "Please grant the following permissions for VOCR to work properly.",
            comment: "Instruction text at the top of the permissions window")
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerLabel)

        // Configure table columns
        let permissionColumn = NSTableColumn(identifier: ColumnID.permission)
        permissionColumn.title = NSLocalizedString(
            "column.permission", value: "Permission",
            comment: "Table column header for permission name")
        permissionColumn.width = 150
        tableView.addTableColumn(permissionColumn)

        let reasonColumn = NSTableColumn(identifier: ColumnID.reason)
        reasonColumn.title = NSLocalizedString(
            "column.reason", value: "Reason", comment: "Table column header for permission reason")
        reasonColumn.width = 220
        tableView.addTableColumn(reasonColumn)

        let actionColumn = NSTableColumn(identifier: ColumnID.action)
        actionColumn.title = NSLocalizedString(
            "column.action", value: "Action", comment: "Table column header for permission action")
        actionColumn.width = 150
        tableView.addTableColumn(actionColumn)

        tableView.delegate = self
        tableView.dataSource = self
        tableView.frame = NSRect(x: 0, y: 0, width: 560, height: 150)
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsEmptySelection = false
        tableView.allowsMultipleSelection = false
        tableView.selectionHighlightStyle = .regular

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        view.addSubview(scrollView)

        resetButton.title = NSLocalizedString(
            "button.resetAllPermissions", value: "Reset All Permissions…",
            comment: "Button in the permissions window to clear every permission macOS has for VOCR"
        )
        resetButton.bezelStyle = .rounded
        resetButton.target = self
        resetButton.action = #selector(resetAllPermissions(_:))
        resetButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(resetButton)

        // Layout constraints
        NSLayoutConstraint.activate([
            // Instruction text at top
            headerLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            headerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            headerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            // Table view below instruction text
            scrollView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            scrollView.heightAnchor.constraint(equalToConstant: 150),

            // Reset button below the table
            resetButton.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 12),
            resetButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            resetButton.bottomAnchor.constraint(
                lessThanOrEqualTo: view.bottomAnchor, constant: -20),
        ])
    }

    private func refreshStatuses() {
        let manager = PermissionsManager.shared
        for (permission, status) in manager.checkSynchronousStatuses() {
            setStatus(status, for: permission)
        }

        asyncStatusRequest += 1
        let request = asyncStatusRequest
        manager.checkNotificationStatus { [weak self] status in
            guard let self, self.asyncStatusRequest == request else { return }
            self.setStatus(status, for: .notifications)
        }
        manager.checkVoiceOverStatus { [weak self] status in
            guard let self, self.asyncStatusRequest == request else { return }
            self.setStatus(status, for: .voiceOver)
        }
    }

    private func setStatus(
        _ status: PermissionsManager.PermissionStatus, for permission: PermissionsManager.Permission
    ) {
        let previous = statuses[permission]
        guard previous != status else { return }
        statuses[permission] = status
        updateActionButton(for: permission)
        if permission == .accessibility {
            updateAccessibilityPolling()
        }
        // The first status replaces "Checking…" and is not spoken. Later changes are spoken with the synthesizer:
        // VoiceOver ignores accessibility announcements from a background app, such as VOCR while the user is in
        // System Settings, and speech through VoiceOver needs the VoiceOver permission this window may be asking for.
        if previous != nil, view.window?.isVisible == true {
            Accessibility.speakWithSynthesizer("\(title(for: permission)), \(status.displayText)")
        }
    }

    private func updateActionButtons() {
        for permission in permissions {
            updateActionButton(for: permission)
        }
    }

    private func updateActionButton(for permission: PermissionsManager.Permission) {
        let column = tableView.column(withIdentifier: ColumnID.action)
        if let row = permissions.firstIndex(of: permission),
            let button = tableView.view(atColumn: column, row: row, makeIfNecessary: false)
                as? NSButton
        {
            configureActionButton(button, for: permission)
        }
    }

    private func configureActionButton(
        _ button: NSButton, for permission: PermissionsManager.Permission
    ) {
        let status = statuses[permission]
        let title = actionButtonTitle(for: permission)
        if button.title != title {
            button.title = title
        }
        button.isEnabled =
            !isResetting && !pendingPermissions.contains(permission) && status != nil
            && status != .granted && status != .restricted && status != .voiceOverOff
    }

    private func title(for permission: PermissionsManager.Permission) -> String {
        switch permission {
        case .camera:
            return NSLocalizedString(
                "permission.camera.optional_name",
                value: "Camera (Optional)",
                comment: "Name for optional camera permission")
        case .notifications:
            return NSLocalizedString(
                "permission.notifications.optional_name",
                value: "Notification (Optional)",
                comment: "Name for optional notification permission")
        default:
            return permission.displayName
        }
    }

    private func reason(for permission: PermissionsManager.Permission) -> String {
        switch permission {
        case .accessibility:
            return NSLocalizedString(
                "permission.accessibility.reason",
                value: "Capture global shortcuts",
                comment: "Short reason for accessibility permission")
        case .voiceOver:
            return NSLocalizedString(
                "permission.voiceover.reason",
                value: "Read announcements with VoiceOver",
                comment: "Short reason for VoiceOver permission")
        case .screenRecording:
            return NSLocalizedString(
                "permission.screenrecording.reason",
                value: "Capture screenshots for OCR",
                comment: "Short reason for screen recording permission")
        case .camera:
            return NSLocalizedString(
                "permission.camera.reason",
                value: "Describe images from camera",
                comment: "Short reason for camera permission")
        case .notifications:
            return NSLocalizedString(
                "permission.notifications.reason",
                value: "Notify for updates",
                comment: "Short reason for notifications permission")
        }
    }

    private func actionButtonTitle(for permission: PermissionsManager.Permission) -> String {
        guard let status = statuses[permission] else {
            return NSLocalizedString(
                "permission.status.checking",
                value: "Checking…",
                comment: "Status while permission is being checked")
        }

        switch (permission, status) {
        case (_, .restricted):
            return status.displayText

        case (.accessibility, .granted):
            return NSLocalizedString(
                "button.permission.granted", value: "✓ Granted",
                comment: "Button text when permission is granted")
        case (.accessibility, _):
            return NSLocalizedString(
                "button.permission.opensystemprefs", value: "Open System Settings",
                comment: "Button text to open system settings")

        case (.screenRecording, .granted):
            return NSLocalizedString(
                "button.permission.granted", value: "✓ Granted",
                comment: "Button text when permission is granted")
        case (.screenRecording, _):
            return NSLocalizedString(
                "button.permission.opensystemprefs", value: "Open System Settings",
                comment: "Button text to open system settings")

        case (.camera, .granted):
            return NSLocalizedString(
                "button.permission.granted", value: "✓ Granted",
                comment: "Button text when permission is granted")
        case (.camera, .notDetermined):
            return NSLocalizedString(
                "button.permission.enable", value: "Enable",
                comment: "Button text to enable permission")
        case (.camera, _):
            return NSLocalizedString(
                "button.permission.opensystemprefs", value: "Open System Settings",
                comment: "Button text to open system settings")

        case (.notifications, .granted):
            return NSLocalizedString(
                "button.permission.granted", value: "✓ Granted",
                comment: "Button text when permission is granted")
        case (.notifications, .notDetermined):
            return NSLocalizedString(
                "button.permission.enable", value: "Enable",
                comment: "Button text to enable permission")
        case (.notifications, _):
            return NSLocalizedString(
                "button.permission.opensystemprefs", value: "Open System Settings",
                comment: "Button text to open system settings")

        case (.voiceOver, .granted):
            return NSLocalizedString(
                "button.permission.granted", value: "✓ Granted",
                comment: "Button text when permission is granted")
        case (.voiceOver, .voiceOverOff):
            return status.displayText
        case (.voiceOver, _):
            return NSLocalizedString(
                "button.permission.enable", value: "Enable",
                comment: "Button text to enable permission")
        }
    }

    /// Clears every permission macOS has for VOCR, then relaunches: a running process keeps its
    /// Accessibility trust until it quits. The new copy opens this window, because required permissions are missing.
    @objc private func resetAllPermissions(_ sender: NSButton) {
        guard !isResetting else { return }
        let alert = NSAlert()
        alert.messageText = NSLocalizedString(
            "dialog.resetPermissions.title", value: "Reset all permissions for VOCR?",
            comment: "Title for the dialog that confirms resetting all permissions")
        alert.informativeText = NSLocalizedString(
            "dialog.resetPermissions.message",
            value:
                "VOCR will relaunch, and you will need to grant Accessibility, Screen Recording, VoiceOver control and Camera again. Notifications are not reset.",
            comment: "Explains what resetting all permissions does")
        alert.alertStyle = .warning
        alert.addButton(
            withTitle: NSLocalizedString(
                "button.resetAndRelaunch", value: "Reset and Relaunch",
                comment: "Button to reset settings and restart application"))
        alert.addButton(
            withTitle: NSLocalizedString(
                "button.cancel", value: "Cancel", comment: "Button to cancel an action"))
        alert.buttons.first?.hasDestructiveAction = true
        alert.buttons.first?.keyEquivalent = "\r"
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        isResetting = true
        PermissionsManager.shared.resetAllPermissions { [weak self] succeeded in
            // The synthesizer, because speech through VoiceOver needs the Automation permission that was just cleared.
            guard succeeded else {
                Accessibility.speakWithSynthesizer(
                    NSLocalizedString(
                        "message.permissions_reset_failed",
                        value: "Could not reset the permissions.",
                        comment: "Speech when resetting all permissions fails"))
                self?.finishReset()
                return
            }

            // Speech and the timeout both complete on the main queue.
            var didRelaunch = false
            let relaunchOnce = { [weak self] in
                guard !didRelaunch else { return }
                didRelaunch = true
                self?.relaunchAfterPermissionChange()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: relaunchOnce)
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "message.permissions_reset", value: "Permissions reset. Relaunching VOCR.",
                    comment: "Speech after all permissions are reset, before VOCR relaunches"),
                completion: relaunchOnce)
        }
    }

    private func relaunchAfterPermissionChange() {
        relaunch { [weak self] in
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "message.permissions_relaunch_failed",
                    value: "Could not relaunch VOCR. Quit and reopen VOCR to confirm permissions.",
                    comment: "Speech when VOCR cannot relaunch after a permission change"))
            self?.finishReset()
        }
    }

    private func finishReset() {
        refreshStatuses()
        isResetting = false
    }

    private func finishRequest(for permission: PermissionsManager.Permission) {
        refreshStatuses()
        pendingPermissions.remove(permission)
    }

    @objc private func handleActionButton(_ sender: NSButton) {
        let row = tableView.row(for: sender)
        guard row >= 0 && row < permissions.count else { return }

        let permission = permissions[row]
        guard !isResetting, !pendingPermissions.contains(permission), sender.isEnabled,
            let status = statuses[permission]
        else {
            return
        }

        switch permission {
        case .accessibility:
            PermissionsManager.shared.requestAccessibility()
            // Give user time to grant permission, then refresh
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.refreshStatuses()
            }

        case .screenRecording:
            PermissionsManager.shared.requestScreenRecording()

        case .camera:
            if status == .notDetermined {
                pendingPermissions.insert(.camera)
                PermissionsManager.shared.requestCamera { [weak self] _ in
                    self?.finishRequest(for: .camera)
                }
            } else {
                PermissionsManager.shared.openSystemPreferences(for: .camera)
            }

        case .notifications:
            if status == .notDetermined {
                pendingPermissions.insert(.notifications)
                PermissionsManager.shared.requestNotifications { [weak self] _ in
                    self?.finishRequest(for: .notifications)
                }
            } else {
                PermissionsManager.shared.openSystemPreferences(for: .notifications)
            }

        case .voiceOver:
            pendingPermissions.insert(.voiceOver)
            PermissionsManager.shared.requestVoiceOver { [weak self] in
                self?.finishRequest(for: .voiceOver)
            }
        }
    }
}

// MARK: - NSTableViewDataSource & NSTableViewDelegate

extension PermissionsViewController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        return permissions.count
    }

    func tableView(
        _ tableView: NSTableView,
        viewFor tableColumn: NSTableColumn?,
        row: Int
    ) -> NSView? {
        guard let columnID = tableColumn?.identifier else { return nil }
        guard row >= 0 && row < permissions.count else { return nil }

        let permission = permissions[row]

        switch columnID {
        case ColumnID.permission:
            let cellView = NSTextField()
            cellView.isEditable = false
            cellView.isSelectable = false
            cellView.isBordered = false
            cellView.drawsBackground = false
            cellView.stringValue = title(for: permission)
            return cellView

        case ColumnID.reason:
            let cellView = NSTextField()
            cellView.isEditable = false
            cellView.isSelectable = false
            cellView.isBordered = false
            cellView.drawsBackground = false
            cellView.stringValue = reason(for: permission)
            return cellView

        case ColumnID.action:
            let button = NSButton(
                title: "", target: self, action: #selector(handleActionButton(_:)))
            button.bezelStyle = .rounded
            configureActionButton(button, for: permission)
            return button

        default:
            return nil
        }
    }
}
