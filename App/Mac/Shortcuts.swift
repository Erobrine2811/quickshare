import Carbon.HIToolbox
import SwiftUI

struct Shortcut: Codable, Hashable {
    /// Stands for no key, when only modifiers are held.
    static let noKey = UInt32(UInt16.max)

    var keyCode: UInt32
    /// Carbon modifier flags.
    var modifiers: UInt32
    /// The key as printed on the keyboard it was recorded with.
    var key: String

    var display: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }
}

enum ShortcutAction: Hashable {
    case accept, decline, choose
    /// Draws on the shared screen while held.
    case draw
    /// Shares to the device with this address.
    case share(String)

    var id: String {
        switch self {
        case .accept: "accept"
        case .decline: "decline"
        case .choose: "choose"
        case .draw: "draw"
        case .share(let ip): "share \(ip)"
        }
    }
}

/// Keyboard shortcuts that work in every app. macOS needs no permission for these.
@MainActor @Observable
final class Shortcuts {
    /// Window managers such as Rectangle already use many keys with only Control and Option.
    private static let defaultModifiers = UInt32(controlKey | optionKey | cmdKey)

    /// Easy to hold with one hand while the other uses the mouse.
    private static let defaultDraw = Shortcut(keyCode: Shortcut.noKey, modifiers: UInt32(optionKey | cmdKey), key: "")

    private(set) var assigned: [String: Shortcut] = [
        ShortcutAction.accept.id: Shortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: Shortcuts.defaultModifiers, key: "A"),
        ShortcutAction.decline.id: Shortcut(keyCode: UInt32(kVK_ANSI_D), modifiers: Shortcuts.defaultModifiers, key: "D"),
        ShortcutAction.choose.id: Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: Shortcuts.defaultModifiers, key: "S"),
        ShortcutAction.draw.id: Shortcuts.defaultDraw,
    ]
    /// Actions whose shortcut macOS refused.
    private(set) var refused: Set<String> = []
    private(set) var recording: ShortcutAction?

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let drawing = ScreenDrawing()
    @ObservationIgnored private var active: [UInt32: (ref: EventHotKeyRef, action: ShortcutAction, shortcut: Shortcut)] = [:]
    @ObservationIgnored private var nextID: UInt32 = 0
    @ObservationIgnored private var monitor: Any?
    /// The most modifiers held so far while recording.
    @ObservationIgnored private var heldModifiers: NSEvent.ModifierFlags = []
    /// The modifiers that draw while held, and the task that waits for them.
    @ObservationIgnored private var watched: UInt32?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        if let data = model.defaults.data(forKey: "shortcuts"),
           let saved = try? JSONDecoder().decode([String: Shortcut].self, from: data) {
            assigned = saved
            // Lists saved before drawing existed don't have it. Later, a missing one means the user cleared it.
            if !model.defaults.bool(forKey: "offeredDrawing") {
                assigned[ShortcutAction.draw.id] = Self.defaultDraw
                save()
            }
        }
        model.defaults.set(true, forKey: "offeredDrawing")
        model.onAddressChange = { [weak self] old, new in
            guard let self else { return }
            assigned[ShortcutAction.share(new).id] = assigned.removeValue(forKey: ShortcutAction.share(old).id)
            save()
        }
    }

    func start() {
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let shortcuts = Unmanaged<Shortcuts>.fromOpaque(context!).takeUnretainedValue()
            let isPressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { isPressed ? shortcuts.pressed(id.id) : shortcuts.released(id.id) }
            return noErr
        }, events.count, events, Unmanaged.passRetained(self).toOpaque(), nil)
        follow()
    }

    /// Registers again whenever something `register` reads changes.
    private func follow() {
        withObservationTracking { register() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func register() {
        var actions = [ShortcutAction.choose] + model.devices.map { .share($0.ip) }
        // Other apps can use these keys while nobody is asking.
        if model.incoming?.state == .offered { actions += [.accept, .decline] }
        if model.outgoing.isLive { actions.append(.draw) } else { drawing.end() }
        // Existing shortcuts must reach the recorder.
        if recording != nil { actions = [] }
        // Leaves unchanged ones alone, so a request that arrives while drawing doesn't interrupt it.
        for (id, hotKey) in active where !actions.contains(hotKey.action) || assigned[hotKey.action.id] != hotKey.shortcut {
            UnregisterEventHotKey(hotKey.ref)
            active[id] = nil
            if hotKey.action == .draw { drawing.release() }
        }
        let draw = actions.contains(.draw) ? assigned[ShortcutAction.draw.id] : nil
        watch(draw?.keyCode == Shortcut.noKey ? draw?.modifiers : nil)
        refused = []
        for action in actions where !active.values.contains(where: { $0.action == action }) {
            guard let shortcut = assigned[action.id], shortcut.keyCode != Shortcut.noKey else { continue }
            var ref: EventHotKeyRef?
            nextID += 1
            let id = EventHotKeyID(signature: 0x51534852, id: nextID)
            RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if let ref { active[nextID] = (ref, action, shortcut) } else { refused.insert(action.id) }
        }
    }

    /// Draws while exactly these modifiers are held. macOS has no shortcuts without a key, and reading the
    /// modifiers needs no permission, unlike following the keyboard. This only runs during a share.
    private func watch(_ modifiers: UInt32?) {
        guard modifiers != watched else { return }
        watched = modifiers
        watcher?.cancel()
        watcher = nil
        drawing.release()
        guard let modifiers else { return }
        watcher = Task { [weak self] in
            var ticks = 0
            while (try? await Task.sleep(for: .milliseconds(40))) != nil {
                guard let self else { return }
                if Self.carbonModifiers(NSEvent.modifierFlags) == modifiers {
                    ticks += 1
                    // A short wait, so the menu doesn't flash during shortcuts that use the same modifiers.
                    if ticks == 5 { drawing.hold(on: model.outgoing.screen) }
                } else {
                    if ticks >= 5 { drawing.release() }
                    ticks = 0
                }
            }
        }
    }

    private func released(_ id: UInt32) {
        if active[id]?.action == .draw { drawing.release() }
    }

    private func pressed(_ id: UInt32) {
        guard let action = active[id]?.action else { return }
        switch action {
        case .draw: drawing.hold(on: model.outgoing.screen)
        case .accept: model.incoming?.accept()
        case .decline: model.incoming?.close()
        case .choose: SharePanel.toggle(model)
        case .share(let ip):
            guard let device = model.devices.first(where: { $0.ip == ip }) else { return }
            guard model.outgoing.state == .idle else { return SharePanel.show(model) }
            Task {
                if await model.check(device) {
                    model.outgoing.start(device)
                } else {
                    SharePanel.show(model, note: "Can't connect to \(device.name).")
                }
            }
        }
    }

    // MARK: Recording

    func record(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        heldModifiers = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated { event.type == .keyDown ? self?.recorded(event) : self?.recordedModifiers(event.modifierFlags) }
            return nil
        }
    }

    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    func clear(_ action: ShortcutAction) {
        assigned[action.id] = nil
        save()
    }

    private func recorded(_ event: NSEvent) {
        guard let recording else { return }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty, Int(event.keyCode) == kVK_Escape { return stopRecording() }
        // Any other key without one of these would swallow normal typing in every app.
        guard Self.isFunctionKey(event) || !flags.isDisjoint(with: [.command, .option, .control]) else { return NSSound.beep() }
        assign(Shortcut(keyCode: UInt32(event.keyCode), modifiers: Self.carbonModifiers(flags), key: Self.name(of: event)), to: recording)
    }

    /// Drawing also accepts two or more modifiers without a key, once they are let go.
    private func recordedModifiers(_ flags: NSEvent.ModifierFlags) {
        guard recording == .draw else { return }
        let flags = flags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty else { return heldModifiers.formUnion(flags) }
        let modifiers = Self.carbonModifiers(heldModifiers)
        heldModifiers = []
        // One alone would get in the way of ordinary clicks, such as Command-click.
        if modifiers.nonzeroBitCount >= 2 { assign(Shortcut(keyCode: Shortcut.noKey, modifiers: modifiers, key: ""), to: .draw) }
    }

    private static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        let modifiers = [(NSEvent.ModifierFlags.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        return UInt32(modifiers.filter { flags.contains($0.0) }.reduce(0) { $0 | $1.1 })
    }

    private func assign(_ shortcut: Shortcut, to action: ShortcutAction) {
        // One combination does one thing.
        assigned = assigned.filter { $0.value.keyCode != shortcut.keyCode || $0.value.modifiers != shortcut.modifiers }
        assigned[action.id] = shortcut
        save()
        stopRecording()
    }

    private static func isFunctionKey(_ event: NSEvent) -> Bool {
        event.specialKey.map { (0xF704...0xF726).contains($0.unicodeScalar.value) } ?? false
    }

    private static func name(of event: NSEvent) -> String {
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_Escape: "⎋",
                     kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        if let name = named[Int(event.keyCode)] { return name }
        if isFunctionKey(event), let key = event.specialKey?.unicodeScalar.value { return "F\(key - 0xF703)" }
        return event.characters(byApplyingModifiers: [])?.uppercased() ?? "Key \(event.keyCode)"
    }

    private func save() {
        model.defaults.set(try? JSONEncoder().encode(assigned), forKey: "shortcuts")
    }
}

/// Lists every shortcut with a button to change it.
struct ShortcutSettings: View {
    let model: AppModel
    let shortcuts: Shortcuts

    var body: some View {
        Form {
            Section {
                row("Choose a device to share to", .choose)
                row("Accept a request", .accept)
                row("Decline a request", .decline)
                row("Hold to draw on your shared screen", .draw)
            } footer: {
                Text("These work in every app. Accept and Decline only work while someone is asking, and drawing only while you share a whole screen. Function keys work on their own; other keys need ⌃, ⌥, or ⌘. For drawing, two of those without a key also work.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !model.devices.isEmpty {
                Section("Share to a device right away") {
                    ForEach(model.devices) { row($0.name, .share($0.ip)) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 400, minHeight: 300)
        // Also covers closing the window.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            shortcuts.stopRecording()
        }
    }

    private func row(_ title: String, _ action: ShortcutAction) -> some View {
        let shortcut = shortcuts.assigned[action.id]
        return LabeledContent {
            HStack(spacing: 6) {
                Button(shortcuts.recording == action ? "Press keys…" : shortcut?.display ?? "Set…") {
                    if shortcuts.recording == action { shortcuts.stopRecording() } else { shortcuts.record(action) }
                }
                .accessibilityLabel("Shortcut for \(title): \(shortcut?.display ?? "none")")
                if shortcut != nil {
                    Button("Clear shortcut for \(title)", systemImage: "xmark.circle.fill") { shortcuts.clear(action) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
        } label: {
            Text(title)
            if shortcuts.refused.contains(action.id) { Text("macOS didn't allow this one. Try another.") }
        }
    }
}
