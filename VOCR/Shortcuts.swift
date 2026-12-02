//
//  Shortcuts.swift
//  VOCR
//
//  Created by Chi Kim on 1/12/24.
//  Copyright © 2024 Chi Kim. All rights reserved.
//

import Carbon.HIToolbox
import Cocoa
import HotKey

struct Shortcut: Codable {
    // "name" stores the stable shortcut id (e.g., "shortcut.settings"), not the localized label.
    var name: String
    var key: UInt32
    var modifiers: UInt32
    var keyName: String
}

enum Shortcuts {

    static var handlers: [String: () -> Void] = [:]
    static var hotkeys: [HotKey] = []
    static var shortcuts: [Shortcut] = []
    static var navigationActive = false
    static var computerUseActive = false

    enum Scope {
        case global
        case navigation
        case computerUse
    }

    struct Definition {
        let id: String
        let defaultName: String
        let scope: Scope
        let comment: String
    }

    static let definitions: [Definition] = [
        Definition(
            id: "shortcut.settings", defaultName: "Settings", scope: .global,
            comment: "Shortcut name for opening settings menu"),
        Definition(
            id: "shortcut.ocr_window", defaultName: "OCR Window", scope: .global,
            comment: "Shortcut name for OCR window capture"),
        Definition(
            id: "shortcut.ocr_vocursor", defaultName: "OCR VOCursor", scope: .global,
            comment: "Shortcut name for OCR at VoiceOver cursor"),
        Definition(
            id: "shortcut.capture_camera", defaultName: "Capture Camera", scope: .global,
            comment: "Shortcut name for capturing from camera"),
        Definition(
            id: "shortcut.realtime_ocr", defaultName: "Realtime OCR", scope: .global,
            comment: "Shortcut name for starting/stopping realtime OCR"),
        Definition(
            id: "shortcut.computer_use", defaultName: "Computer Use", scope: .global,
            comment: "Shortcut name for starting computer use"),
        Definition(
            id: "shortcut.ask", defaultName: "Ask", scope: .global,
            comment: "Shortcut name for asking questions"),
        Definition(
            id: "shortcut.explore", defaultName: "Explore", scope: .global,
            comment: "Shortcut name for exploring content"),
        Definition(
            id: "shortcut.toggle_assistant_speech", defaultName: "Toggle Assistant Speech",
            scope: .computerUse,
            comment: "Shortcut name for toggling spoken assistant messages during computer use"),
        Definition(
            id: "shortcut.toggle_computer_use_pause",
            defaultName: "Pause or Resume Computer Use", scope: .computerUse,
            comment: "Shortcut name for pausing or resuming computer use"),
        Definition(
            id: "shortcut.right", defaultName: "Right", scope: .navigation,
            comment: "Shortcut name for moving right in navigation"),
        Definition(
            id: "shortcut.left", defaultName: "Left", scope: .navigation,
            comment: "Shortcut name for moving left in navigation"),
        Definition(
            id: "shortcut.down", defaultName: "Down", scope: .navigation,
            comment: "Shortcut name for moving down in navigation"),
        Definition(
            id: "shortcut.up", defaultName: "Up", scope: .navigation,
            comment: "Shortcut name for moving up in navigation"),
        Definition(
            id: "shortcut.beginning", defaultName: "Beginning", scope: .navigation,
            comment: "Shortcut name for jumping to beginning"),
        Definition(
            id: "shortcut.end", defaultName: "End", scope: .navigation,
            comment: "Shortcut name for jumping to end"),
        Definition(
            id: "shortcut.top", defaultName: "Top", scope: .navigation,
            comment: "Shortcut name for jumping to top"),
        Definition(
            id: "shortcut.bottom", defaultName: "Bottom", scope: .navigation,
            comment: "Shortcut name for jumping to bottom"),
        Definition(
            id: "shortcut.next_character", defaultName: "Next Character", scope: .navigation,
            comment: "Shortcut name for moving to next character"),
        Definition(
            id: "shortcut.previous_character", defaultName: "Previous Character",
            scope: .navigation, comment: "Shortcut name for moving to previous character"),
        Definition(
            id: "shortcut.report_location", defaultName: "Report Location", scope: .navigation,
            comment: "Shortcut name for reporting current location"),
        Definition(
            id: "shortcut.identify_object", defaultName: "Identify Object", scope: .navigation,
            comment: "Shortcut name for identifying object"),
        Definition(
            id: "shortcut.find_text", defaultName: "Find Text", scope: .navigation,
            comment: "Shortcut name for finding text"),
        Definition(
            id: "shortcut.find_next", defaultName: "Find Next", scope: .navigation,
            comment: "Shortcut name for finding next occurrence"),
        Definition(
            id: "shortcut.find_previous", defaultName: "Find Previous", scope: .navigation,
            comment: "Shortcut name for finding previous occurrence"),
        Definition(
            id: "shortcut.exit_navigation", defaultName: "Exit Navigation", scope: .navigation,
            comment: "Shortcut name for exiting navigation mode"),
        Definition(
            id: "shortcut.view_qrcodes", defaultName: "View Barcodes", scope: .navigation,
            comment: "Shortcut name for viewing detected barcodes"),
    ]

    static let globalShortcuts = definitions.filter { $0.scope == .global }.map { $0.id }
    static let navigationShortcuts = definitions.filter { $0.scope == .navigation }.map { $0.id }
    static let computerUseShortcuts = definitions.filter { $0.scope == .computerUse }.map { $0.id }
    static let allShortcuts = globalShortcuts + navigationShortcuts + computerUseShortcuts

    static func SetupShortcuts() {
        handlers["shortcut.settings"] = settingsHandler
        handlers["shortcut.view_qrcodes"] = BarcodeDialogController.shared.show
        handlers["shortcut.ocr_window"] = {
            Navigation.mode = .WINDOW
            Navigation.startOCR()
        }
        handlers["shortcut.ocr_vocursor"] = {
            if !Accessibility.isVoiceOverRunning() {
                return
            }
            Navigation.mode = .VOCURSOR
            Navigation.startOCR()
        }
        handlers["shortcut.capture_camera"] = {
            MacCamera.shared.requestAccessThenTakePicture()
        }
        handlers["shortcut.realtime_ocr"] = realTimeHandler
        handlers["shortcut.computer_use"] = ComputerUseController.shared.showPrompt
        handlers["shortcut.toggle_assistant_speech"] =
            ComputerUseController.shared.toggleAssistantSpeech
        handlers["shortcut.toggle_computer_use_pause"] = ComputerUseController.shared.togglePause
        handlers["shortcut.explore"] = Navigation.explore
        handlers["shortcut.ask"] = {
            ask()
        }
        handlers["shortcut.report_location"] = Navigation.location
        handlers["shortcut.identify_object"] = Navigation.identifyObject
        handlers["shortcut.right"] = Navigation.right
        handlers["shortcut.left"] = Navigation.left
        handlers["shortcut.up"] = Navigation.up
        handlers["shortcut.down"] = Navigation.down
        handlers["shortcut.top"] = Navigation.top
        handlers["shortcut.bottom"] = Navigation.bottom
        handlers["shortcut.beginning"] = Navigation.beginning
        handlers["shortcut.end"] = Navigation.end
        handlers["shortcut.next_character"] = Navigation.nextCharacter
        handlers["shortcut.previous_character"] = Navigation.previousCharacter
        handlers["shortcut.find_text"] = OCRTextSearch.shared.showSearchDialog
        handlers["shortcut.find_next"] = {
            OCRTextSearch.shared.search(fromBeginning: false, backward: false)
        }
        handlers["shortcut.find_previous"] = {
            OCRTextSearch.shared.search(fromBeginning: false, backward: true)
        }
        handlers["shortcut.exit_navigation"] = {
            Accessibility.speak(
                NSLocalizedString(
                    "navigation.exit", value: "Exit VOCR navigation.",
                    comment: "Message announced when exiting navigation mode"))
            deactivateNavigationShortcuts()
        }

        loadShortcuts()
    }

    static func localizedName(for id: String) -> String {
        if let def = definitions.first(where: { $0.id == id }) {
            return NSLocalizedString(def.id, value: def.defaultName, comment: def.comment)
        }
        return id
    }

    private static func nameToIDMap() -> [String: String] {
        var map: [String: String] = [:]
        var bundles: [Bundle] = [Bundle.main]

        for localization in Bundle.main.localizations {
            if let path = Bundle.main.path(forResource: localization, ofType: "lproj"),
                let bundle = Bundle(path: path)
            {
                bundles.append(bundle)
            }
        }

        for def in definitions {
            map[def.id] = def.id
            map[def.defaultName] = def.id
            for bundle in bundles {
                let localized = bundle.localizedString(
                    forKey: def.id, value: def.defaultName, table: nil)
                map[localized] = def.id
            }
        }
        return map
    }

    private static func normalize(_ shortcut: Shortcut, nameMap: [String: String]) -> Shortcut {
        var updated = shortcut
        if let mapped = nameMap[shortcut.name] {
            updated.name = mapped
        }
        return updated
    }

    static func getDefaults() -> Data? {
        var data: Data?
        let bundle = Bundle.main
        if let bundlePath = bundle.path(forResource: "Shortcuts", ofType: "json") {
            data = try? Data(contentsOf: URL(fileURLWithPath: bundlePath))
        }
        return data
    }

    static func loadDefaults() {
        if let data = getDefaults() {
            UserDefaults.standard.removeObject(forKey: "userShortcuts")
            UserDefaults.standard.set(data, forKey: "userShortcuts")
        }
    }

    static func merge() -> [Shortcut]? {
        if let defaultData = getDefaults(),
            let defaultShortcuts = try? JSONDecoder().decode([Shortcut].self, from: defaultData),
            let userData = UserDefaults.standard.data(forKey: "userShortcuts"),
            var userShortcuts = try? JSONDecoder().decode([Shortcut].self, from: userData)
        {
            let nameMap = nameToIDMap()
            let normalizedDefaults = defaultShortcuts.map { normalize($0, nameMap: nameMap) }
            userShortcuts = userShortcuts.map { normalize($0, nameMap: nameMap) }

            for shortcut in normalizedDefaults {
                if !userShortcuts.contains(where: { $0.name == shortcut.name }) {
                    userShortcuts.append(shortcut)
                }
            }

            if let mergedData = try? JSONEncoder().encode(userShortcuts) {
                UserDefaults.standard.set(mergedData, forKey: "userShortcuts")
            }
            return userShortcuts
        }
        return nil
    }

    static func keyName(for id: String) -> String? {
        return shortcuts.first { $0.name == id }?.keyName
    }

    static func spokenKeyName(for id: String) -> String? {
        guard let keyName = keyName(for: id) else {
            return nil
        }
        return spokenKeyName(keyName)
    }

    private static func spokenKeyName(_ keyName: String) -> String {
        var parts: [String] = []
        for character in keyName {
            switch character {
            case "⌘":
                parts.append("Command")
            case "⌃":
                parts.append("Control")
            case "⌥":
                parts.append("Option")
            case "⇧":
                parts.append("Shift")
            case "\u{F700}":
                parts.append("Up Arrow")
            case "\u{F701}":
                parts.append("Down Arrow")
            case "\u{F702}":
                parts.append("Left Arrow")
            case "\u{F703}":
                parts.append("Right Arrow")
            case "\u{F729}":
                parts.append("Home")
            case "\u{F72B}":
                parts.append("End")
            case "\u{F72C}":
                parts.append("Page Up")
            case "\u{F72D}":
                parts.append("Page Down")
            case "\u{1B}":
                parts.append("Escape")
            case "\t":
                parts.append("Tab")
            case "\r":
                parts.append("Return")
            case " ":
                parts.append("Space")
            default:
                parts.append(String(character).uppercased())
            }
        }
        return parts.joined(separator: " ")
    }

    static func loadShortcuts() {
        if UserDefaults.standard.data(forKey: "userShortcuts") == nil {
            loadDefaults()
        }

        if let mergedShortcuts = merge() {
            let nameMap = nameToIDMap()
            shortcuts = mergedShortcuts.map { normalize($0, nameMap: nameMap) }
            if let normalizedData = try? JSONEncoder().encode(shortcuts) {
                UserDefaults.standard.set(normalizedData, forKey: "userShortcuts")
            }
            for shortcut in shortcuts {
                log("\(shortcut.name), \(shortcut.keyName), \(shortcut.modifiers), \(shortcut.key)")
            }
            registerAll()
        }
    }

    static func registerAll() {
        hotkeys.removeAll()
        register(names: globalShortcuts)
        if navigationActive {
            registerNavigationShortcuts()
        }
        if computerUseActive {
            register(names: computerUseShortcuts)
        }

    }

    static func register(names: [String]) {
        for shortcut in shortcuts {
            if names.contains(shortcut.name) {
                let hotkey = HotKey(
                    carbonKeyCode: shortcut.key, carbonModifiers: shortcut.modifiers)
                hotkey.keyDownHandler = handlers[shortcut.name]
                hotkeys.append(hotkey)
            }
        }
    }

    static func deregister(names: [String]) {
        for shortcut in shortcuts {
            if names.contains(shortcut.name) {
                let kc = KeyCombo(carbonKeyCode: shortcut.key, carbonModifiers: shortcut.modifiers)
                hotkeys.removeAll { ($0.keyCombo == kc) }
            }
        }
    }

    static func deactivateNavigationShortcuts() {
        navigationActive = false
        NavigationKeyTap.stop()
        deregister(names: navigationShortcuts)
    }

    static func activateNavigationShortcuts() {
        navigationActive = true
        registerNavigationShortcuts()
    }

    /// Uses the event tap so other apps do not also get the keys; Carbon hotkeys are only the fallback,
    /// because Carbon delivers a hotkey to every app that registered the same key.
    private static func registerNavigationShortcuts() {
        deregister(names: navigationShortcuts)
        if !NavigationKeyTap.start() {
            register(names: navigationShortcuts)
        }
    }

    /// The navigation shortcut for a key event, comparing only Command, Shift, Option and Control.
    fileprivate static func navigationShortcutName(keyCode: Int64, flags: CGEventFlags) -> String? {
        var modifiers: UInt32 = 0
        if flags.contains(.maskCommand) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.maskShift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.maskAlternate) { modifiers |= UInt32(optionKey) }
        if flags.contains(.maskControl) { modifiers |= UInt32(controlKey) }
        return shortcuts.first {
            Int64($0.key) == keyCode && $0.modifiers == modifiers
                && navigationShortcuts.contains($0.name)
        }?.name
    }

    static func deactivateComputerUseShortcuts() {
        computerUseActive = false
        deregister(names: computerUseShortcuts)
    }

    static func activateComputerUseShortcuts() {
        deregister(names: computerUseShortcuts)
        computerUseActive = true
        register(names: computerUseShortcuts)
    }

    static func settingsHandler() {
        let mouseLocation = NSEvent.mouseLocation
        let rect = CGRect(x: mouseLocation.x, y: mouseLocation.y, width: 1, height: 1)
        let menu = StatusMenuController.makeShortcutPopupMenu()
        menu.popUp(positioning: nil, at: rect.origin, in: nil)
    }
    static func realTimeHandler() {
        if RealTime.run {
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "message.realtime_ocr_stopping", value: "Stopping RealTime OCR.",
                    comment: "Message announced when stopping realtime OCR"))
            RealTime.run = false
        } else {
            Accessibility.speakWithSynthesizer(
                NSLocalizedString(
                    "message.realtime_ocr_started", value: "RealTime OCR started.",
                    comment: "Message announced when starting realtime OCR"))
            RealTime.run = true
            RealTime.continuousOCR()
        }

    }
}

/// While navigation is on, an active event tap runs the navigation shortcuts and deletes their key events,
/// so hotkeys that other apps registered for the same keys do not fire as well.
/// Creating the tap needs Accessibility permission. During Secure Input the tap gets no keys.
private enum NavigationKeyTap {
    private static var tap: CFMachPort?
    private static var source: CFRunLoopSource?
    /// Key codes whose key down was deleted, so the matching key up is deleted too.
    private static var swallowedKeyCodes: Set<Int64> = []

    /// Returns false when the tap cannot be created.
    static func start() -> Bool {
        if tap != nil { return true }
        let mask =
            CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, _ in
                    NavigationKeyTap.handle(type: type, event: event)
                },
                userInfo: nil)
        else {
            log("Navigation key tap could not be created; using hotkeys instead.")
            return false
        }
        // The main run loop calls the callback on the main thread, where the shortcut state lives.
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    static func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        swallowedKeyCodes.removeAll()
    }

    private static func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        case .keyUp:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            return swallowedKeyCodes.remove(keyCode) == nil ? pass : nil
        case .keyDown:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            guard
                let name = Shortcuts.navigationShortcutName(keyCode: keyCode, flags: event.flags)
            else { return pass }
            swallowedKeyCodes.insert(keyCode)
            // Carbon hotkeys do not repeat, so held keys run the shortcut once here too.
            // The handler runs later so a slow handler cannot make macOS disable the tap.
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                let handler = Shortcuts.handlers[name]
            {
                DispatchQueue.main.async(execute: handler)
            }
            return nil
        default:
            return pass
        }
    }
}
