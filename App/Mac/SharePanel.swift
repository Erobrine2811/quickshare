import Carbon.HIToolbox
import SwiftUI

/// A small dialog in the middle of the screen. Each available device has a key that starts sharing to it.
@MainActor
final class SharePanel: NSObject, NSWindowDelegate {
    private static var current: SharePanel?

    private let panel: KeyPanel

    static func toggle(_ model: AppModel) {
        if let current { current.panel.close() } else { show(model) }
    }

    static func show(_ model: AppModel, note: String? = nil) {
        current?.panel.close()
        current = SharePanel(model, note: note)
    }

    private init(_ model: AppModel, note: String?) {
        // Non-activating, so the app the user wants to share stays in front.
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
                         styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        let choices = ShareChoices()
        let choose = { [weak panel] (device: Device) in
            guard model.outgoing.state == .idle else { return }
            panel?.close()
            model.outgoing.start(device)
        }
        panel.onKey = { [weak panel] event in
            if Int(event.keyCode) == kVK_Escape {
                panel?.close()
            } else if let index = ShareChoices.index(keyCode: event.keyCode, characters: event.characters(byApplyingModifiers: [])),
                      choices.order.indices.contains(index),
                      model.ready.contains(choices.order[index]),
                      let device = model.devices.first(where: { $0.ip == choices.order[index] }) {
                choose(device)
            }
        }
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let content = NSHostingController(
            rootView: ShareChooser(model: model, choices: choices, note: note, choose: choose))
        // Without this, the hidden title bar leaves empty space at the bottom.
        content.safeAreaRegions = []
        panel.contentViewController = content
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func windowDidResize(_ notification: Notification) { panel.center() }

    func windowDidResignKey(_ notification: Notification) { panel.close() }

    func windowWillClose(_ notification: Notification) {
        // AppKit still uses the panel after this returns.
        Task { if Self.current === self { Self.current = nil } }
    }
}

private final class KeyPanel: NSPanel {
    var onKey: ((NSEvent) -> Void)?

    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { onKey?(event) }
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor @Observable
final class ShareChoices {
    nonisolated static let keys = Array("1234567890abcdefghijklmnopqrstuvwxyz")

    /// Addresses in key order. A device keeps its key while the dialog is open, so keys never shift under the user's finger.
    private(set) var order: [String] = []

    func add(_ devices: [Device]) {
        order += devices.map(\.ip).filter { !order.contains($0) }
    }

    /// Number keys count by position, because layouts such as Slovak type other characters on them.
    nonisolated static func index(keyCode: UInt16, characters: String?) -> Int? {
        let row = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                   kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0]
        if let index = row.firstIndex(of: Int(keyCode)) { return index }
        guard let character = characters?.lowercased().first else { return nil }
        return keys.firstIndex(of: character)
    }
}

private struct ShareChooser: View {
    let model: AppModel
    let choices: ShareChoices
    let note: String?
    let choose: (Device) -> Void

    private var available: [(key: Character, device: Device)] {
        zip(ShareChoices.keys, choices.order).compactMap { key, ip in
            guard model.ready.contains(ip), let device = model.devices.first(where: { $0.ip == ip }) else { return nil }
            return (key, device)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Share your screen to").font(.headline)
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
            if available.isEmpty {
                Text(model.address != nil ? "No devices are available right now. Still checking…" : "Tailscale is off.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(available, id: \.device.ip) { key, device in
                        Button { choose(device) } label: {
                            HStack(spacing: 10) {
                                Text(String(key).uppercased())
                                    .font(.body.monospaced().weight(.semibold))
                                    .frame(width: 26, height: 26)
                                    .background(.quaternary, in: .rect(cornerRadius: 6))
                                Image(systemName: device.symbol).frame(width: 24).foregroundStyle(.tint)
                                Text(device.name).lineLimit(1)
                                Spacer()
                            }
                            .padding(6)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                    }
                }
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            .disabled(model.outgoing.state != .idle)
            if model.outgoing.state != .idle { MacShareBar(share: model.outgoing) }
            Text("Press a key to choose, or Esc to close")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 340)
        .onChange(of: model.ready, initial: true) {
            choices.add(model.devices.filter { model.ready.contains($0.ip) })
        }
        .task { await model.keepRefreshing() }
    }
}
