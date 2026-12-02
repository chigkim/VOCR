//
//  PermissionsManager.swift
//  VOCR
//
//  Created by Claude Code on 2/11/26.
//  Copyright © 2026 Chi Kim. All rights reserved.
//

import AVFoundation
import Carbon
import Cocoa
import UserNotifications

/// Singleton manager for all app permissions.
/// Centralizes permission status checking, requesting, and onboarding state.
final class PermissionsManager {
    static let shared = PermissionsManager()

    // Set to true within a session once the user has been sent to grant screen recording.
    // CGPreflightScreenCaptureAccess() caches its result per process and won't reflect a
    // mid-session grant until the app is restarted; this flag suppresses the false-negative.
    private var screenRecordingRequested = false

    private init() {}

    // MARK: - Permission Types

    enum Permission: String, CaseIterable {
        case accessibility
        case screenRecording
        case camera
        case notifications
        case voiceOver

        var displayName: String {
            switch self {
            case .accessibility:
                return NSLocalizedString(
                    "permission.accessibility.name",
                    value: "Accessibility",
                    comment: "Name for accessibility permission")
            case .screenRecording:
                return NSLocalizedString(
                    "permission.screenrecording.name",
                    value: "Screen Recording",
                    comment: "Name for screen recording permission")
            case .camera:
                return NSLocalizedString(
                    "permission.camera.name",
                    value: "Camera",
                    comment: "Name for camera permission")
            case .notifications:
                return NSLocalizedString(
                    "permission.notifications.name",
                    value: "Notifications",
                    comment: "Name for notifications permission")
            case .voiceOver:
                return NSLocalizedString(
                    "permission.voiceover.name",
                    value: "VoiceOver",
                    comment: "Name for VoiceOver automation permission")
            }
        }

        var isRequired: Bool {
            switch self {
            case .accessibility:
                return true
            case .screenRecording:
                return true
            case .camera:
                return false
            case .notifications:
                return false
            case .voiceOver:
                return true
            }
        }
    }

    // MARK: - Permission Status

    enum PermissionStatus {
        case granted
        case denied
        case notDetermined
        case restricted
        case voiceOverOff

        var displayText: String {
            switch self {
            case .granted:
                return NSLocalizedString(
                    "permission.status.granted",
                    value: "✓ Granted",
                    comment: "Status text for granted permission")
            case .denied:
                return NSLocalizedString(
                    "permission.status.denied",
                    value: "✗ Unset",
                    comment: "Status text for denied permission")
            case .notDetermined:
                return NSLocalizedString(
                    "permission.status.notset",
                    value: "⚠️ Not Set",
                    comment: "Status text for not determined permission")
            case .restricted:
                return NSLocalizedString(
                    "permission.status.restricted",
                    value: "🚫 Restricted",
                    comment: "Status text for restricted permission")
            case .voiceOverOff:
                return NSLocalizedString(
                    "permission.status.voiceover_off",
                    value: "VoiceOver is off",
                    comment: "Status when VoiceOver is not running")
            }
        }
    }

    // MARK: - Status Checking

    func status(for permission: Permission) -> PermissionStatus {
        switch permission {
        case .accessibility:
            return accessibilityStatus()
        case .screenRecording:
            return screenRecordingStatus()
        case .camera:
            return cameraStatus()
        case .notifications:
            return notificationsStatus()
        case .voiceOver:
            return voiceOverStatus()
        }
    }

    func checkAllStatuses() -> [Permission: PermissionStatus] {
        var statuses: [Permission: PermissionStatus] = [:]
        for permission in Permission.allCases {
            statuses[permission] = status(for: permission)
        }
        return statuses
    }

    private func accessibilityStatus() -> PermissionStatus {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false]
        let isTrusted = AXIsProcessTrustedWithOptions(options as CFDictionary?)
        return isTrusted ? .granted : .denied
    }

    private func screenRecordingStatus() -> PermissionStatus {
        if CGPreflightScreenCaptureAccess() {
            return .granted
        }
        // CGPreflightScreenCaptureAccess() caches its result for the lifetime of the process.
        // If the user was sent to grant this permission in the current session, treat it as
        // granted so the warning is suppressed until restart (when the API reflects correctly).
        return screenRecordingRequested ? .granted : .denied
    }

    private func cameraStatus() -> PermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return .granted
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        @unknown default:
            return .notDetermined
        }
    }

    private func notificationsStatus() -> PermissionStatus {
        // Notifications status must be checked asynchronously, but we'll do a synchronous
        // approximation here. For proper async status, call getNotificationSettings directly.
        // This is a simplified version that returns notDetermined initially.
        // The actual status will be updated when the async method completes.
        return .notDetermined
    }

    private func voiceOverStatus() -> PermissionStatus {
        let voiceOver = Self.voiceOverAutomation(askUserIfNeeded: false)
        if voiceOver == OSStatus(procNotFound) { return .voiceOverOff }

        let systemEvents = Self.systemEventsAutomation(askUserIfNeeded: false)
        if voiceOver == OSStatus(errAEEventNotPermitted)
            || systemEvents == OSStatus(errAEEventNotPermitted)
        {
            return .denied
        }
        // System Events quits when idle, and the scripts start it again, so a stopped System Events
        // does not count as missing: its last answer is unknown until it runs.
        let systemEventsAllowed = systemEvents == noErr || systemEvents == OSStatus(procNotFound)
        return voiceOver == noErr && systemEventsAllowed ? .granted : .notDetermined
    }

    // Async method for checking notification status properly
    func checkNotificationStatus(completion: @escaping (PermissionStatus) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status: PermissionStatus
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                status = .granted
            case .denied:
                status = .denied
            case .notDetermined:
                status = .notDetermined
            case .ephemeral:
                status = .granted
            @unknown default:
                status = .notDetermined
            }

            DispatchQueue.main.async {
                completion(status)
            }
        }
    }

    // MARK: - Permission Requesting

    func requestAccessibility() {
        // Accessibility permission can only be granted in System Preferences
        openSystemPreferences(for: .accessibility)
    }

    func requestScreenRecording() {
        screenRecordingRequested = true
        // CGRequestScreenCaptureAccess() registers VOCR in System Settings > Screen Recording
        // and presents the system permission dialog, which includes an "Open System Preferences"
        // button. We don't also call openSystemPreferences() to avoid both appearing at once.
        CGRequestScreenCaptureAccess()
    }

    func requestCamera(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }

    /// Asks macOS for permission to control System Events (used by the VoiceOver cursor scripts to
    /// check that VoiceOver is running) and VoiceOver, showing a consent dialog for each one the user
    /// has not answered. A Don't Allow is reset first, because macOS only asks when there is no answer.
    /// VoiceOver must be running, or there is nothing to ask permission for.
    /// Calls `completion` on the main queue with the VoiceOver status after the user answers.
    func requestVoiceOver(completion: @escaping (PermissionStatus) -> Void) {
        guard Accessibility.isVoiceOverRunning() else {
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "message.voiceover_not_running",
                    value: "Turn on VoiceOver, then try again.",
                    comment: "Speech when asking for VoiceOver control while VoiceOver is off"))
            completion(voiceOverStatus())
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            Self.launchSystemEventsIfNeeded()
            // Clears the answers for both Automation targets when either one was denied.
            if self.voiceOverStatus() == .denied, !Self.resetPermission("AppleEvents") {
                DispatchQueue.main.async {
                    Accessibility.speakWithSynthesizer(
                        NSLocalizedString(
                            "message.automation_reset_failed",
                            value: "Could not reset Automation permissions.",
                            comment: "Speech when resetting Automation permissions fails"))
                    self.openSystemPreferences(for: .voiceOver)
                    completion(self.voiceOverStatus())
                }
                return
            }
            // Each call waits until the user answers its dialog.
            let systemEvents = Self.systemEventsAutomation(askUserIfNeeded: true)
            let voiceOver = Self.voiceOverAutomation(askUserIfNeeded: true)
            log("Automation permission: System Events \(systemEvents), VoiceOver \(voiceOver)")
            DispatchQueue.main.async {
                completion(self.voiceOverStatus())
            }
        }
    }

    private static func systemEventsAutomation(askUserIfNeeded: Bool) -> OSStatus {
        automationPermission(
            for: "com.apple.systemevents", eventClass: AEEventClass(kAECoreSuite),
            eventID: AEEventID(kAECountElements), askUserIfNeeded: askUserIfNeeded)
    }

    private static func voiceOverAutomation(askUserIfNeeded: Bool) -> OSStatus {
        automationPermission(
            for: "com.apple.VoiceOver", eventClass: fourCharCode("VOAS"),
            eventID: fourCharCode("outp"), askUserIfNeeded: askUserIfNeeded)
    }

    /// Uses a real event so macOS can show a consent dialog when requested.
    private static func automationPermission(
        for bundleID: String, eventClass: AEEventClass, eventID: AEEventID, askUserIfNeeded: Bool
    ) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        return AEDeterminePermissionToAutomateTarget(
            target.aeDesc, eventClass, eventID, askUserIfNeeded)
    }

    /// System Events starts on demand, and macOS can only ask for permission to control a running app.
    private static func launchSystemEventsIfNeeded() {
        let bundleID = "com.apple.systemevents"
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        let launched = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { log("Could not launch System Events: \(error)") }
            launched.signal()
        }
        _ = launched.wait(timeout: .now() + 5)
    }

    private static func fourCharCode(_ code: String) -> FourCharCode {
        code.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }

    func requestNotifications(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) {
            granted, error in
            if let error = error {
                log("Notification permission error: \(error)")
            }
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }

    // MARK: - Reset

    /// Clears every privacy answer macOS has for VOCR (Accessibility, Screen Recording, Camera and
    /// Automation), so macOS asks again. Notifications are not a privacy (TCC) service and keep their setting.
    /// There is no public API for this; `tccutil` resets an unsandboxed app's own entries without
    /// administrator rights. Calls `completion` on the main queue with whether the reset succeeded.
    func resetAllPermissions(completion: @escaping (Bool) -> Void) {
        guard let bundleID = Bundle.main.bundleIdentifier else {
            completion(false)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let succeeded = Self.resetPermission("All", bundleID: bundleID)
            DispatchQueue.main.async { completion(succeeded) }
        }
    }

    /// Runs `tccutil reset <service> <bundle ID>`, which takes a few milliseconds. Call it off the main queue.
    private static func resetPermission(
        _ service: String, bundleID: String? = Bundle.main.bundleIdentifier
    ) -> Bool {
        guard let bundleID else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, bundleID]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
        } catch {
            log("Could not run tccutil: \(error)")
            return false
        }
        let text = String(
            decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        log("tccutil reset \(service) exited with \(process.terminationStatus): \(text)")
        return process.terminationStatus == 0
    }

    // MARK: - System Preferences

    func openSystemPreferences(for permission: Permission) {
        let prefPane: String

        switch permission {
        case .accessibility:
            // macOS 13+ uses new Settings app
            if #available(macOS 13, *) {
                prefPane =
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            } else {
                prefPane =
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            }

        case .screenRecording:
            if #available(macOS 13, *) {
                prefPane =
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            } else {
                prefPane =
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            }

        case .camera:
            prefPane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"

        case .notifications:
            if #available(macOS 13, *) {
                prefPane = "x-apple.systempreferences:com.apple.preference.notifications"
            } else {
                prefPane = "x-apple.systempreferences:com.apple.preference.notifications"
            }

        case .voiceOver:
            prefPane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        }

        if let url = URL(string: prefPane) {
            NSWorkspace.shared.open(url)
        }
    }

}
