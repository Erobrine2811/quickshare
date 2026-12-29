#if os(macOS)
import ServiceManagement
#endif
import SwiftUI

extension Device {
    var symbol: String { icon ?? "display" }
}

struct DeviceList: View {
    @Bindable var model: AppModel
    #if os(macOS)
    /// Whether this is the menu bar card rather than the app window.
    let isCard: Bool
    let showWindow: () -> Void
    let showShortcuts: () -> Void
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @FocusState private var isTyping: Bool
    #else
    @State private var target: Device?
    #endif
    @State private var isAdding = false
    @State private var prompt = Prompt.newFolder(nil)
    @State private var isPrompting = false
    @State private var text = ""
    @State private var collapsed: Set<String> = []
    @State private var hasCopied = false
    /// The folder a dragged device is over.
    @State private var dropFolder: String?

    private static let icons: [(symbol: String, name: String)] = [
        ("display", "Display"), ("laptopcomputer", "Laptop"), ("desktopcomputer", "Desktop"), ("macmini", "Mac mini"),
        ("macstudio", "Mac Studio"), ("macpro.gen3", "Mac Pro"),
        ("iphone", "iPhone"), ("ipad", "iPad"), ("tv", "TV"), ("person", "Person"), ("person.2", "People"),
        ("house", "Home"), ("building.2", "Office"), ("briefcase", "Work"), ("graduationcap", "School"),
        ("gamecontroller", "Games"), ("star", "Star"), ("heart", "Heart"), ("bolt", "Bolt"), ("moon", "Moon"),
    ]

    /// What the text field is asking for.
    private enum Prompt: Equatable {
        case rename(Device), changeAddress(Device), newFolder(Device?), renameFolder(String)

        var title: String {
            switch self {
            case .rename: "Rename Device"
            case .changeAddress: "Change Address"
            case .newFolder: "New Folder"
            case .renameFolder: "Rename Folder"
            }
        }

        var field: String {
            if case .changeAddress = self { "Tailscale address or name" } else { "Name" }
        }
    }

    #if os(macOS)
    private static let menuSize: CGFloat = 28
    private static let corner: CGFloat = 10
    private static let groupColor = Color.primary.opacity(0.06)

    /// Alerts would close the menu bar card, so questions and errors appear inside the view.
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if isAdding {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Add Device").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("Done") { isAdding = false }.keyboardShortcut(.cancelAction)
                    }
                    AddDevice(model: model) { isAdding = false }
                }
                .padding(12)
                Divider()
            }
            if isPrompting {
                VStack(alignment: .leading, spacing: 8) {
                    Text(prompt.title).font(.subheadline.weight(.semibold))
                    HStack {
                        TextField(prompt.field, text: $text)
                            .textFieldStyle(.roundedBorder)
                            .focused($isTyping)
                        Button("Cancel", role: .cancel) { isPrompting = false }
                            .keyboardShortcut(.cancelAction)
                        Button("Save") { submit() }
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(12)
                .onAppear { isTyping = true }
                Divider()
            }
            if let message = model.message {
                HStack {
                    Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("OK") { model.message = nil }
                }
                .padding(12)
                Divider()
            }
            list.contextMenu { addActions }
            MacShareBar(share: model.outgoing)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if isCard { Text("QuickShare").font(.headline) }
                addressButton.font(isCard ? .caption : .callout)
            }
            Spacer()
            refreshButton.keyboardShortcut("r")
            Menu("Add", systemImage: "plus") { addActions }
                .menuIndicator(.hidden)
                .fixedSize()
            if isCard {
                Button("Open Window", systemImage: "macwindow") { showWindow() }
                    .help("Open QuickShare in a normal window")
            }
            Menu("Settings", systemImage: "gearshape") {
                Button("Keyboard Shortcuts…") { showShortcuts() }
                Toggle("Open at Login", isOn: Binding { opensAtLogin } set: { setOpensAtLogin($0) })
                Divider()
                Button("Quit QuickShare") { NSApp.terminate(nil) }
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .padding(12)
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            model.message = error.localizedDescription
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
    #else
    /// Apple's minimum size for something to tap.
    private static let menuSize: CGFloat = 44
    private static let corner: CGFloat = 22
    private static let groupColor = Color(.secondarySystemGroupedBackground)

    var body: some View {
        list
            .refreshable { await model.refreshNow() }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("QuickShare")
            .toolbar {
                refreshButton
                Menu("Add", systemImage: "plus") { addActions }
            }
            .alert(prompt.title, isPresented: $isPrompting) {
                TextField(prompt.field, text: $text)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(prompt.field == "Name" ? .words : .never)
                Button("Save") { submit() }
                Button("Cancel", role: .cancel) {}
            }
            .alert(model.message ?? "", isPresented: Binding { model.message != nil } set: { if !$0 { model.message = nil } }) {}
            .sheet(item: $target) { BroadcastSheet(device: $0) }
            .sheet(isPresented: $isAdding) {
                NavigationStack {
                    ScrollView {
                        AddDevice(model: model) { isAdding = false }.padding(20)
                    }
                    .navigationTitle("Add Device")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { isAdding = false } }
                }
                .presentationDetents([.medium, .large])
            }
    }
    #endif

    /// Shows this device's address, which other people need to add it.
    @ViewBuilder private var addressButton: some View {
        if let address = model.address {
            Button {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address, forType: .string)
                #else
                UIPasteboard.general.string = address
                #endif
                hasCopied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    hasCopied = false
                }
            } label: {
                HStack(spacing: 5) {
                    Text("My address: \(address)").monospacedDigit()
                    Image(systemName: hasCopied ? "checkmark" : "doc.on.doc")
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasCopied ? "Address copied" : "Copy my address, \(address)")
        }
    }

    private var refreshButton: some View {
        Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refreshNow() } }
            .disabled(model.isRefreshing)
            .help("Check all devices and reconnect")
    }

    // MARK: Devices and folders

    /// Plain stacks rather than a List: List kept old row heights when folders changed, which left gaps.
    private var list: some View {
        ScrollView {
            VStack(spacing: 12) {
                #if os(iOS)
                addressButton
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                #endif
                ForEach(model.folders, id: \.self) { group($0) }
                let loose = model.devices.filter { $0.folder == nil }
                if !loose.isEmpty {
                    VStack(spacing: 0) { rows(loose) }
                        .background(Self.groupColor, in: .rect(cornerRadius: Self.corner))
                }
            }
            .padding(12)
        }
        .contentShape(.rect)
        // Anywhere outside a folder takes the device out of its folder.
        .dropDestination(for: String.self) { ips, _ in drop(ips, in: nil) }
        .overlay { emptyState }
        .task { await model.keepRefreshing() }
    }

    private func group(_ folder: String) -> some View {
        let isExpanded = !collapsed.contains(folder)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    if isExpanded { collapsed.insert(folder) } else { collapsed.remove(folder) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Image(systemName: "folder").foregroundStyle(.tint)
                        Text(folder).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: Self.menuSize)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                moreMenu("Edit folder \(folder)") { folderActions(folder) }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 3)
            .contextMenu { folderActions(folder) }
            if isExpanded {
                let devices = model.devices.filter { $0.folder == folder }
                if !devices.isEmpty { Divider() }
                rows(devices)
            }
        }
        .background(Self.groupColor, in: .rect(cornerRadius: Self.corner))
        .overlay {
            if dropFolder == folder {
                RoundedRectangle(cornerRadius: Self.corner).strokeBorder(.tint, lineWidth: 2)
            }
        }
        .dropDestination(for: String.self) { ips, _ in
            drop(ips, in: folder)
        } isTargeted: { isTargeted in
            if isTargeted { dropFolder = folder } else if dropFolder == folder { dropFolder = nil }
        }
    }

    private func drop(_ ips: [String], in folder: String?) -> Bool {
        let dropped = model.devices.filter { ips.contains($0.ip) }
        for device in dropped { model.move(device, to: folder) }
        return !dropped.isEmpty
    }

    private func rows(_ devices: [Device]) -> some View {
        ForEach(devices) { device in
            row(device)
            if device.ip != devices.last?.ip { Divider().padding(.leading, 56) }
        }
    }

    private func row(_ device: Device) -> some View {
        let isReady = model.ready.contains(device.ip)
        return HStack(spacing: 12) {
            Image(systemName: device.symbol)
                .font(.title2)
                .frame(width: 32)
                .foregroundStyle(isReady ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).lineLimit(1)
                Text(isReady ? "Ready" : "Can't connect")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Share") { share(to: device) }
                .buttonStyle(.bordered)
                .disabled(!canShare(isReady))
                .accessibilityLabel("Share screen to \(device.name)")
            moreMenu("Edit \(device.name)") { actions(device) }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .contentShape(.rect)
        .draggable(device.ip)
        .contextMenu { actions(device) }
    }

    private func moreMenu(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) {
            Image(systemName: "ellipsis")
                .frame(width: Self.menuSize, height: Self.menuSize)
                .contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityLabel(title)
    }

    // MARK: Actions

    @ViewBuilder private var addActions: some View {
        Button("Add Device…", systemImage: "display") { isAdding = true }
        Button("New Folder…", systemImage: "folder.badge.plus") { ask(.newFolder(nil)) }
    }

    @ViewBuilder private func folderActions(_ folder: String) -> some View {
        Button("Rename Folder…") { ask(.renameFolder(folder), text: folder) }
        Button("Delete Folder", role: .destructive) { model.removeFolder(folder) }
    }

    @ViewBuilder private func actions(_ device: Device) -> some View {
        Button("Rename…") { ask(.rename(device), text: device.name) }
        Button("Change Address…") { ask(.changeAddress(device), text: device.ip) }
        Picker("Change Icon", selection: Binding { device.symbol } set: { model.setIcon($0, for: device) }) {
            ForEach(Self.icons, id: \.symbol) { Label($0.name, systemImage: $0.symbol).labelStyle(.titleAndIcon) }
        }
        .pickerStyle(.menu)
        Menu("Move to Folder") {
            ForEach(model.folders.filter { $0 != device.folder }, id: \.self) { folder in
                Button(folder) { model.move(device, to: folder) }
            }
            Button("New Folder…") { ask(.newFolder(device)) }
        }
        if device.folder != nil {
            Button("Remove from Folder") { model.move(device, to: nil) }
        }
        Divider()
        Button("Remove", role: .destructive) { model.remove(device) }
    }

    private func ask(_ prompt: Prompt, text: String = "") {
        self.prompt = prompt
        self.text = text
        isPrompting = true
    }

    private func submit() {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isPrompting = false
        switch prompt {
        case .rename(let device): model.rename(device, to: text)
        case .changeAddress(let device): Task { await model.changeAddress(of: device, to: text) }
        case .newFolder(let device?): model.move(device, to: text)
        case .newFolder(nil): model.addFolder(text)
        case .renameFolder(let folder): model.renameFolder(folder, to: text)
        }
    }

    private func canShare(_ isReady: Bool) -> Bool {
        #if os(macOS)
        isReady && model.outgoing.state == .idle
        #else
        isReady
        #endif
    }

    private func share(to device: Device) {
        #if os(macOS)
        model.outgoing.start(device)
        #else
        target = device
        #endif
    }

    @ViewBuilder private var emptyState: some View {
        if model.address == nil {
            ContentUnavailableView("Tailscale is off", systemImage: "network.slash",
                                   description: Text("Turn on Tailscale to share screens."))
                .background()
        } else if model.devices.isEmpty && model.folders.isEmpty {
            ContentUnavailableView {
                Label("No devices yet", systemImage: "laptopcomputer.and.iphone")
            } description: {
                Text("Add a Mac or iPhone by its Tailscale address, such as 100.64.0.1.")
            } actions: {
                Button("Add Device") { isAdding = true }.buttonStyle(.borderedProminent)
            }
        }
    }
}
