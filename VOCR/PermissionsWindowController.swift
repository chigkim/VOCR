//
//  PermissionsWindowController.swift
//  VOCR
//
//  Created by Claude Code on 2/11/26.
//  Copyright © 2026 Chi Kim. All rights reserved.
//

import Cocoa

final class PermissionsWindowController: NSWindowController, NSWindowDelegate {

    static let shared = PermissionsWindowController()

    private let rootVC = PermissionsViewController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 600, height: 280),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = NSLocalizedString(
            "window.permissions.title",
            value: "VOCR Permissions",
            comment: "Window title for permissions window")

        super.init(window: window)

        window.delegate = self
        window.contentViewController = rootVC
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Returns focus to the previous app, unless another VOCR window is still open. Only titled windows count, so
    /// the menu bar item's borderless window does not.
    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let otherWindowIsOpen = NSApp.windows.contains {
            $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled)
        }
        guard !otherWindowIsOpen else { return }
        NSApplication.shared.hide(nil)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.center()
        window?.makeKeyAndOrderFront(sender)
    }
}
