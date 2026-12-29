import Network
import SwiftUI

@MainActor @Observable
final class AppModel {
    /// Devices the user added by Tailscale address.
    private(set) var devices: [Device] = []
    private(set) var folders: [String] = []
    /// Addresses of devices that have QuickShare open.
    private(set) var ready: Set<String> = []
    /// This device's Tailscale address, or nil when Tailscale is off.
    private(set) var address = Tailnet.localIP()
    private(set) var isRefreshing = false
    var incoming: IncomingShare?
    var message: String?

    #if os(macOS)
    let outgoing = MacShare()
    #endif

    /// Runs with the old and the new address when the user changes a device's address.
    @ObservationIgnored var onAddressChange: ((String, String) -> Void)?
    @ObservationIgnored let defaults: UserDefaults
    /// Devices that contacted this one, so they can be offered when adding.
    @ObservationIgnored private var contacts: Set<String> = []
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var listeningIP: String?
    /// Whether the user already knows the port is taken.
    @ObservationIgnored private var warnedAboutPort = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "devices"),
           let saved = try? JSONDecoder().decode([Device].self, from: data) {
            devices = saved
        }
        folders = defaults.stringArray(forKey: "folders") ?? []
        // Lists saved before folders were stored on their own only name them on the devices.
        for folder in devices.compactMap(\.folder) { addFolder(folder) }
    }

    // MARK: Devices

    /// Runs while the device list is on screen.
    func keepRefreshing() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// Opens the port again and checks every device, for when something looks stuck.
    func refreshNow() async {
        isRefreshing = true
        listen()
        await refresh()
        isRefreshing = false
    }

    /// Whether a device can be shared to right now.
    func check(_ device: Device) async -> Bool {
        let isReady = await Tailnet.ping(device.ip)
        if isReady { ready.insert(device.ip) } else { ready.remove(device.ip) }
        return isReady
    }

    private func refresh() async {
        address = Tailnet.localIP()
        guard address != nil else {
            ready = []
            return
        }
        let all = devices
        await withTaskGroup(of: (String, Bool).self) { group in
            for device in all {
                group.addTask { (device.ip, await Tailnet.ping(device.ip)) }
            }
            for await (ip, isReady) in group {
                if isReady { ready.insert(ip) } else { ready.remove(ip) }
            }
        }
    }

    /// The address of another device, or nil after telling the user what is wrong with `host`.
    private func resolve(_ host: String) async -> String? {
        guard let ip = await Tailnet.resolve(host) else {
            message = "No Tailscale device found for “\(host)”."
            return nil
        }
        guard ip != Tailnet.localIP() else {
            message = "That is this device's own address."
            return nil
        }
        return ip
    }

    func add(_ host: String) async {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ip = await resolve(host) else { return }
        let device = Device(ip: ip, name: await Tailnet.name(of: ip) ?? host)
        add(device)
        _ = await check(device)
    }

    func add(_ device: Device) {
        guard !devices.contains(where: { $0.ip == device.ip }) else { return }
        devices.append(device)
        save()
    }

    /// Devices with QuickShare open that this one can reach.
    func findDevices() async -> [Device] {
        #if os(macOS)
        var candidates = await TailscaleCLI.onlineDevices()
        #else
        var candidates: [Device] = []
        #endif
        for ip in contacts where !candidates.contains(where: { $0.ip == ip }) {
            candidates.append(Device(ip: ip, name: await Tailnet.name(of: ip) ?? ip))
        }
        var found: [Device] = []
        await withTaskGroup(of: Device?.self) { group in
            for device in candidates { group.addTask { await Tailnet.ping(device.ip) ? device : nil } }
            for await device in group { if let device { found.append(device) } }
        }
        ready.formUnion(found.map(\.ip))
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func remove(_ device: Device) {
        devices.removeAll { $0.ip == device.ip }
        save()
    }

    func rename(_ device: Device, to name: String) {
        update({ $0.ip == device.ip }) { $0.name = name }
    }

    /// Keeps the device's name, icon, folder, and shortcut.
    func changeAddress(of device: Device, to host: String) async {
        guard let ip = await resolve(host), ip != device.ip else { return }
        if let other = devices.first(where: { $0.ip == ip }) {
            message = "\(other.name) already has the address \(ip)."
            return
        }
        onAddressChange?(device.ip, ip)
        update({ $0.ip == device.ip }) {
            // A device added without a known name is named after its address.
            if $0.name == $0.ip { $0.name = ip }
            $0.ip = ip
        }
        if let changed = devices.first(where: { $0.ip == ip }) { _ = await check(changed) }
    }

    func setIcon(_ icon: String, for device: Device) {
        update({ $0.ip == device.ip }) { $0.icon = icon }
    }

    func move(_ device: Device, to folder: String?) {
        if let folder { addFolder(folder) }
        update({ $0.ip == device.ip }) { $0.folder = folder }
    }

    func addFolder(_ folder: String) {
        guard !folders.contains(folder) else { return }
        folders.append(folder)
        folders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        save()
    }

    func renameFolder(_ folder: String, to name: String) {
        folders.removeAll { $0 == folder }
        addFolder(name)
        update({ $0.folder == folder }) { $0.folder = name }
    }

    /// Keeps the devices, outside any folder.
    func removeFolder(_ folder: String) {
        folders.removeAll { $0 == folder }
        update({ $0.folder == folder }) { $0.folder = nil }
    }

    private func update(_ matches: (Device) -> Bool, _ change: (inout Device) -> Void) {
        for index in devices.indices where matches(devices[index]) { change(&devices[index]) }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(devices), forKey: "devices")
        defaults.set(folders, forKey: "folders")
    }

    func name(of ip: String) async -> String {
        if let device = devices.first(where: { $0.ip == ip }) { return device.name }
        return await Tailnet.name(of: ip) ?? ip
    }

    // MARK: Listening

    /// Listens on this device's Tailscale address only, so the port is closed on Wi-Fi and every other network.
    /// iOS closes listeners in the background, so the iPhone calls this each time it becomes active.
    func listen(at ip: String? = Tailnet.localIP(), port: UInt16 = Link.port) {
        guard let old = listener else { return startListening(at: ip, port: port) }
        // The port stays taken until the old listener has fully closed.
        old.stateUpdateHandler = { [weak self] state in
            guard case .cancelled = state else { return }
            Task { @MainActor in self?.startListening(at: ip, port: port) }
        }
        old.cancel()
    }

    /// Starts listening, and starts again when the listener fails or Tailscale gives this device another address.
    func keepListening() {
        Task {
            while true {
                let ip = Tailnet.localIP()
                let isWorking = switch listener?.state {
                case .setup, .ready: true
                default: false
                }
                if ip != listeningIP || (ip != nil && !isWorking) { listen() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func startListening(at ip: String?, port: UInt16) {
        listeningIP = ip
        listener = nil
        guard let ip else { return }
        let parameters = Link.parameters
        parameters.requiredLocalEndpoint = .hostPort(host: .init(ip), port: .init(rawValue: port)!)
        listener = try? NWListener(using: parameters)
        listener?.newConnectionHandler = { [weak self] connection in
            let link = Link(connection, queue: DispatchQueue(label: "quickshare.incoming", qos: .userInteractive))
            self?.welcome(link)
        }
        listener?.stateUpdateHandler = { [weak self] state in
            // `keepListening` tries again after any failure.
            guard case .failed(.posix(.EADDRINUSE)) = state else { return }
            Task { @MainActor in
                guard let self, !self.warnedAboutPort else { return }
                self.warnedAboutPort = true
                self.message = "QuickShare can't receive screens because port \(port) is in use. Quit other copies of QuickShare."
            }
        }
        listener?.start(queue: .main)
    }

    nonisolated private func welcome(_ link: Link) {
        var isKnown = false
        link.onOpen = {
            // Subnet routers can pass on traffic from outside the tailnet. Only talk to Tailscale devices.
            guard let ip = Tailnet.ipv4(link.remoteHost), Tailnet.contains(IPv4Address(ip)!) else { return link.close() }
            link.onMessage = { kind, _ in
                isKnown = true
                switch kind {
                case .ping:
                    link.send(.ready)
                    Task { @MainActor in self.contacts.insert(ip) }
                case .offer:
                    link.onMessage = nil
                    Task { @MainActor in await self.offer(link, from: ip) }
                default:
                    link.close()
                }
            }
        }
        link.start()
        link.queue.asyncAfter(deadline: .now() + 10) { if !isKnown { link.close() } }
    }

    private func offer(_ link: Link, from ip: String) async {
        let sender = await name(of: ip)
        // Someone who asks again replaces their earlier request, which they have given up on.
        if let incoming, incoming.ip != ip || incoming.state != .offered {
            return link.queue.async { link.close(with: .decline) }
        }
        incoming?.close()
        let share = IncomingShare(sender: sender, ip: ip, link: link) { [weak self] share in
            #if os(macOS)
            IncomingWindow.end(share)
            #endif
            if self?.incoming === share { self?.incoming = nil }
        }
        incoming = share
        #if os(macOS)
        IncomingWindow.show(share)
        #endif
    }
}
