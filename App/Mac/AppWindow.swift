import SwiftUI

/// The normal app windows. QuickShare is in the Dock while one is open, and only in the menu bar otherwise.
@MainActor
final class AppWindow: NSObject, NSWindowDelegate {
    private static var open: [String: AppWindow] = [:]

    private let window: NSWindow

    static func show(_ title: String, size: CGSize, @ViewBuilder content: () -> some View) {
        let existing = open[title] ?? AppWindow(title, size: size, content: NSHostingView(rootView: content()))
        open[title] = existing
        NSApp.setActivationPolicy(.regular)
        // macOS can keep showing a blank icon it once saved for this path, even after an update.
        NSApp.applicationIconImage = NSImage(named: "AppIcon")
        existing.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private init(_ title: String, size: CGSize, content: NSView) {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.delegate = self
        window.center()
        window.setFrameAutosaveName(title)
    }

    func windowWillClose(_ notification: Notification) {
        // AppKit still uses the window after this returns.
        Task {
            Self.open[window.title] = nil
            if Self.open.isEmpty { NSApp.setActivationPolicy(.accessory) }
        }
    }
}
