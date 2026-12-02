//
//  Accessibility.swift
//  Inspector
//
//  Created by Chi Kim on 10/29/18.
//  Copyright © 2018 Chi Kim. All rights reserved.
//

import Carbon
import Cocoa

enum Accessibility {

    class SpeechDelegate: NSObject, NSSpeechSynthesizerDelegate {
        var onFinish: (() -> Void)?
        func speechSynthesizer(
            _ sender: NSSpeechSynthesizer, didFinishSpeaking finishedCharacterCount: Bool
        ) {
            onFinish?()
        }
    }

    static let speechDelegate = SpeechDelegate()
    static let speech: NSSpeechSynthesizer = {
        let synthesizer = NSSpeechSynthesizer()
        synthesizer.rate = 230
        synthesizer.delegate = speechDelegate
        return synthesizer
    }()

    static func isTrusted(ask: Bool) -> Bool {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString
        let options = [prompt: ask]
        return AXIsProcessTrustedWithOptions(options as CFDictionary?)
    }

    static func notify(_ message: String) {
        let announcement: [NSAccessibility.NotificationUserInfoKey: Any] = [
            NSAccessibility.NotificationUserInfoKey.announcement: message,
            NSAccessibility.NotificationUserInfoKey.priority:
                NSAccessibilityPriorityLevel.high.rawValue,
        ]
        let element = NSApplication.shared as Any
        NSAccessibility.post(
            element: element, notification: NSAccessibility.Notification.announcementRequested,
            userInfo: announcement)
    }

    static func speakWithSynthesizer(_ message: String, completion: (() -> Void)? = nil) {
        log("Speak with synthesizer: \(message)")
        DispatchQueue.main.async {
            guard let completion = completion else {
                speech.startSpeaking(message)
                return
            }

            speechDelegate.onFinish = {
                speechDelegate.onFinish = nil
                completion()
            }
            if !speech.startSpeaking(message) {
                speechDelegate.onFinish = nil
                completion()
            }
        }
    }

    static func speakWithSynthesizerSynchronous(_ message: String) {
        log("Speak with synthesizer synchronous: \(message)")
        if Thread.isMainThread {
            var finished = false
            speechDelegate.onFinish = {
                finished = true
            }
            guard speech.startSpeaking(message) else {
                speechDelegate.onFinish = nil
                return
            }
            while !finished && speech.isSpeaking {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            }
            speechDelegate.onFinish = nil
            return
        }

        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            speechDelegate.onFinish = {
                semaphore.signal()
            }
            if !speech.startSpeaking(message) {
                speechDelegate.onFinish = nil
                semaphore.signal()
            }
        }
        semaphore.wait()
        DispatchQueue.main.sync {
            speechDelegate.onFinish = nil
        }
    }

    static func stopSpeaking() {
        DispatchQueue.main.async {
            speech.stopSpeaking()
            speechDelegate.onFinish?()
            speechDelegate.onFinish = nil
        }
    }

    static func speak(_ message: String) {
        guard VoiceOver.isRunning else {
            speakWithSynthesizer(message)
            return
        }
        VoiceOver.speak(message) { speakWithSynthesizer(message) }
    }

}
