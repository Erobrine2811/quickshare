import SwiftUI

/// Adds a device by address or name, or from the ones found with QuickShare open.
struct AddDevice: View {
    let model: AppModel
    let close: () -> Void
    @State private var host = ""
    /// Nil until the user looks for devices.
    @State private var found: [Device]?
    @State private var isSearching = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Tailscale address or name", text: $host)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .focused($isTyping)
                    .onSubmit(add)
                Button("Add", action: add)
                    .buttonStyle(.borderedProminent)
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Button { Task { await search() } } label: {
                HStack {
                    if isSearching { ProgressView().controlSize(.small) } else { Image(systemName: "dot.radiowaves.left.and.right") }
                    Text(isSearching ? "Looking for devices…" : "Find Available Devices")
                }
            }
            .buttonStyle(.bordered)
            .disabled(isSearching)
            if let found {
                let new = found.filter { device in !model.devices.contains { $0.ip == device.ip } }
                if new.isEmpty {
                    Text(Self.nothingFound).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(new) { device in
                    HStack(spacing: 10) {
                        Image(systemName: device.symbol).frame(width: 24).foregroundStyle(.tint)
                        VStack(alignment: .leading) {
                            Text(device.name).lineLimit(1)
                            Text(device.ip).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Add") { model.add(device) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Add \(device.name)")
                    }
                }
            }
        }
        .onAppear { isTyping = true }
    }

    #if os(macOS)
    private static let nothingFound = "No new devices found. QuickShare has to be open on the other device."
    #else
    private static let nothingFound = "No new devices found. iOS hides Tailscale's device list from apps, so this finds only devices that have added this iPhone and have QuickShare open."
    #endif

    private func add() {
        let host = host
        close()
        Task { await model.add(host) }
    }

    private func search() async {
        isSearching = true
        found = await model.findDevices()
        isSearching = false
    }
}
