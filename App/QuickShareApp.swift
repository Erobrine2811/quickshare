import SwiftUI

#if os(macOS)
@main
struct QuickShareApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            delegate.devices(isCard: true).frame(width: 360, height: 400)
        } label: {
            let isLive = delegate.model.outgoing.isLive
            (isLive ? Image(systemName: "record.circle") : Image("MenuBar"))
                .accessibilityLabel(isLive ? "QuickShare, sharing your screen" : "QuickShare")
        }
        .menuBarExtraStyle(.window)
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
