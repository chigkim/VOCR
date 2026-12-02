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

    // Set once this process has shown the Screen Recording prompt; later requests open System Settings.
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

    func checkSynchronousStatuses() -> [Permission: PermissionStatus] {
        [
            .accessibility: accessibilityStatus(),
            .screenRecording: screenRecordingStatus(),
            .camera: cameraStatus(),
        ]
    }

    /// Checks on a background queue, because the Automation check can wait on VoiceOver indefinitely.
    /// Calls `completion` on the main queue.
    func checkVoiceOverStatus(completion: @escaping (PermissionStatus) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let status = self.voiceOverStatus()
            DispatchQueue.main.async { completion(status) }
        }
    }

    private func accessibilityStatus() -> PermissionStatus {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false]
        let isTrusted = AXIsProcessTrustedWithOptions(options as CFDictionary?)
        return isTrusted ? .granted : .denied
    }

    private func screenRecordingStatus() -> PermissionStatus {
        // Preflight keeps its first result for the life of the process. After a grant in System Settings,
        // macOS offers to quit and reopen VOCR, and the new process reports it.
        return CGPreflightScreenCaptureAccess() ? .granted : .denied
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

    private func voiceOverStatus() -> PermissionStatus {
        switch Self.voiceOverAutomation(askUserIfNeeded: false) {
        case noErr: return .granted
        case OSStatus(procNotFound): return .voiceOverOff
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notDetermined
        }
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
        guard !screenRecordingRequested else {
            openSystemPreferences(for: .screenRecording)
            return
        }
        screenRecordingRequested = true
        // The prompt has its own Open System Settings button, so Settings is not opened at the same time.
        CGRequestScreenCaptureAccess()
    }

    func requestCamera(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                completion(granted)
            }
        }
    }

    /// Asks macOS for permission to control VoiceOver, showing the consent dialog if the user has not
    /// answered. A Don't Allow is reset first, because macOS only asks when there is no answer.
    /// VoiceOver must be running, or there is nothing to ask permission for.
    /// Calls `completion` on the main queue after the request finishes.
    func requestVoiceOver(completion: @escaping () -> Void) {
        guard VoiceOver.isRunning else {
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "message.voiceover_not_running",
                    value: "Turn on VoiceOver, then try again.",
                    comment: "Speech when asking for VoiceOver control while VoiceOver is off"))
            completion()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if self.voiceOverStatus() == .denied, !Self.resetPermission("AppleEvents") {
                DispatchQueue.main.async {
                    Accessibility.speakWithSynthesizer(
                        NSLocalizedString(
                            "message.automation_reset_failed",
                            value: "Could not reset Automation permissions.",
                            comment: "Speech when resetting Automation permissions fails"))
                    self.openSystemPreferences(for: .voiceOver)
                    completion()
                }
                return
            }
            // Waits until the user answers the dialog.
            let voiceOver = Self.voiceOverAutomation(askUserIfNeeded: true)
            log("VoiceOver Automation permission: \(voiceOver)")
            DispatchQueue.main.async {
                completion()
            }
        }
    }

    /// Checks the speech event, a real event of VoiceOver's dictionary, so macOS can show a consent dialog when asked.
    /// Can take arbitrarily long (see AppleEvents.h), so never call it on the main thread.
    private static func voiceOverAutomation(askUserIfNeeded: Bool) -> OSStatus {
        AEDeterminePermissionToAutomateTarget(
            VoiceOver.target().aeDesc, VoiceOver.fourCharCode("VOAS"),
            VoiceOver.fourCharCode("outp"),
            askUserIfNeeded)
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
