//
//  VoiceOver.swift
//  VOCR
//
//  Copyright © 2026 Chi Kim. All rights reserved.
//

import Carbon
import Cocoa

/// VoiceOver through the Apple events of its scripting dictionary, sent directly rather than through AppleScript.
/// Events go out one at a time on a serial queue, never on the main thread for speech, and each waits at most
/// `timeout` for VoiceOver's reply. Sending never shows the Automation consent dialog: the Permissions window asks for it.
enum VoiceOver {
    static let bundleID = "com.apple.VoiceOver"

    /// Without a limit, an event to a VoiceOver that is not answering waits about two minutes.
    private static let timeout: TimeInterval = 2
    private static let queue = DispatchQueue(label: "VOCR.VoiceOver", qos: .userInitiated)
    /// Waits for the reply, and fails with `errAEEventWouldRequireUserConsent` instead of asking the user.
    private static let sendOptions = NSAppleEventDescriptor.SendOptions.waitForReply.union(
        NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent)))

    static var isRunning: Bool {
        processIdentifier != nil
    }

    private static var processIdentifier: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated && $0.processIdentifier > 0 }?
            .processIdentifier
    }

    /// The running VoiceOver, addressed by process ID and looked up for each event, so a VoiceOver restart is picked up.
    /// Nil when VoiceOver is not running. Never addressed by bundle ID: appleeventsd can keep a bundle-ID entry for a
    /// VoiceOver that has quit, and then events and permission checks wait on it.
    static func target() -> NSAppleEventDescriptor? {
        processIdentifier.map { NSAppleEventDescriptor(processIdentifier: $0) }
    }

    /// Speaks text through VoiceOver (`output`), in order with earlier calls. Returns at once; calls `failure` on the
    /// main queue if VoiceOver could not speak it.
    static func speak(_ text: String, failure: @escaping () -> Void) {
        queue.async {
            guard let event = makeEvent(eventClass: "VOAS", id: "outp", doing: "speak") else {
                DispatchQueue.main.async(execute: failure)
                return
            }
            event.setParam(NSAppleEventDescriptor(string: text), forKeyword: keyDirectObject)
            if send(event, doing: "speak") != nil {
                log("Speak: \(text)")
            } else {
                DispatchQueue.main.async(execute: failure)
            }
        }
    }

    /// The screen frame of the item in the VoiceOver cursor (`bounds of vo cursor`), in global coordinates with the
    /// origin at the top left of the main display. Nil when VoiceOver does not answer. Waits for queued speech and
    /// for VoiceOver's reply, each bounded by `timeout`.
    static func cursorFrame() -> CGRect? {
        queue.sync {
            let action = "read the VoiceOver cursor bounds"
            guard let event = makeEvent(eventClass: "core", id: "getd", doing: action) else {
                return nil
            }
            event.setParam(
                property("pbnd", of: property("vocu", of: .null())), forKeyword: keyDirectObject)
            guard
                let reply = send(event, doing: action)?
                    .paramDescriptor(forKeyword: keyDirectObject)
            else { return nil }
            guard reply.descriptorType == DescType(typeQDRectangle),
                let frame = frame(quickDrawRect: reply.data)
            else {
                log("Unexpected VoiceOver cursor bounds of type \(reply.descriptorType)")
                return nil
            }
            log("VoiceOver cursor bounds: \(frame)")
            return frame
        }
    }

    /// A QuickDraw `Rect`: four Int16 in host byte order, top, left, bottom, right. Nil when the data is not 8 bytes.
    private static func frame(quickDrawRect data: Data) -> CGRect? {
        guard data.count == 8 else { return nil }
        let edges = (0..<4).map { index in
            data.withUnsafeBytes {
                CGFloat($0.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
            }
        }
        return CGRect(
            x: edges[1], y: edges[0], width: edges[3] - edges[1], height: edges[2] - edges[0])
    }

    /// Nil, with the reason logged, when VoiceOver is not running.
    private static func makeEvent(eventClass: String, id: String, doing action: String)
        -> NSAppleEventDescriptor?
    {
        guard let target = target() else {
            log(
                "Could not \(action) through VoiceOver: \(failureReason(status: Int(procNotFound)))"
            )
            return nil
        }
        return NSAppleEventDescriptor(
            eventClass: fourCharCode(eventClass), eventID: fourCharCode(id),
            targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
    }

    /// Sends an event and waits for the reply. Nil, with the reason logged, when sending fails or the reply carries an error.
    private static func send(_ event: NSAppleEventDescriptor, doing action: String)
        -> NSAppleEventDescriptor?
    {
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: sendOptions, timeout: timeout)
        } catch let error as NSError {
            log("Could not \(action) through VoiceOver: \(failureReason(status: error.code))")
            return nil
        }
        if let number = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value,
            number != noErr
        {
            log("Could not \(action) through VoiceOver: \(failureReason(status: Int(number)))")
            return nil
        }
        return reply
    }

    private static func failureReason(status: Int) -> String {
        switch status {
        case Int(procNotFound), Int(connectionInvalid):
            return "VoiceOver is not running"
        case Int(errAETimeout):
            return "VoiceOver did not answer within \(Int(timeout)) seconds"
        case Int(errAEEventNotPermitted), Int(errAEEventWouldRequireUserConsent):
            return "VOCR may not control VoiceOver (Automation permission)"
        default:
            return "Apple event error \(status)"
        }
    }

    /// An object specifier for the property `code` of `container`.
    private static func property(_ code: String, of container: NSAppleEventDescriptor)
        -> NSAppleEventDescriptor
    {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(
            NSAppleEventDescriptor(typeCode: DescType(typeProperty)),
            forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(
            NSAppleEventDescriptor(enumCode: DescType(formPropertyID)),
            forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(
            NSAppleEventDescriptor(typeCode: fourCharCode(code)),
            forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        // Coercing a record to an object specifier is how Cocoa builds specifiers; it only fails for a malformed record.
        guard let specifier = record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) else {
            preconditionFailure("Object specifier for \(code) could not be built")
        }
        return specifier
    }

    static func fourCharCode(_ code: String) -> FourCharCode {
        code.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
