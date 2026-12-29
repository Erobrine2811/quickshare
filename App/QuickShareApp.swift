import SwiftUI

#if os(macOS)
@main
struct QuickShareApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            delegate.devices(isCard: true).frame(width: 360, height: 400)
        } label: {
            MenuBarIcon(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Red while this Mac's screen is shared. Fades in and out while someone has to accept a share, here or on the other device.
private struct MenuBarIcon: View {
    let model: AppModel
    @State private var opacity = 1.0

    private var isAsked: Bool { model.incoming?.state == .offered }
    private var isWaiting: Bool {
        if case .asking = model.outgoing.state { true } else { isAsked }
    }

    var body: some View {
        Image(nsImage: image)
            .accessibilityLabel(label)
            .task(id: isWaiting) {
                opacity = 1
                guard isWaiting else { return }
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return opacity = 0.4 }
                let start = Date.now
                while (try? await Task.sleep(for: .milliseconds(80))) != nil {
                    opacity = 0.6 + 0.4 * cos(Date.now.timeIntervalSince(start) * 2 * .pi / 1.6)
                }
            }
    }

    /// Drawn by hand because the menu bar ignores SwiftUI colors, opacity, and animations.
    private var image: NSImage {
        let icon = NSImage(resource: .menuBar)
        let (isLive, opacity) = (model.outgoing.isLive, opacity)
        let image = NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity)
            if isLive {
                NSColor.systemRed.set()
                rect.fill(using: .sourceAtop)
            }
            return true
        }
        image.isTemplate = !isLive
        return image
    }

    private var label: String {
        if isAsked { return "QuickShare, someone wants to share their screen" }
        return switch model.outgoing.state {
        case .asking(let name): "QuickShare, waiting for \(name) to accept"
        case .live(let name): "QuickShare, sharing your screen to \(name)"
        case .idle, .picking: "QuickShare"
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private lazy var shortcuts = Shortcuts(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.keepListening()
        shortcuts.start()
        // Opening at login stays quiet in the menu bar.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !isLogin { showDevices() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showDevices()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func devices(isCard: Bool) -> DeviceList {
        DeviceList(model: model, isCard: isCard, showWindow: showDevices, showShortcuts: showShortcuts)
    }

    private func showDevices() {
        AppWindow.show("QuickShare", size: CGSize(width: 440, height: 560)) {
            devices(isCard: false).frame(minWidth: 340, minHeight: 320)
        }
    }

    private func showShortcuts() {
        AppWindow.show("QuickShare Shortcuts", size: CGSize(width: 460, height: 420)) {
            ShortcutSettings(model: model, shortcuts: shortcuts)
        }
    }
}
#else
@main
struct QuickShareApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        model.keepListening()
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack { DeviceList(model: model) }
                .fullScreenCover(item: $model.incoming) { IncomingView(share: $0) }
        }
        .onChange(of: phase, initial: true) {
            guard phase == .active else { return }
            model.listen()
            model.incoming?.resume()
        }
    }
}
#endif
