import Foundation
import Network

/// A Mac, iPhone, or iPad in the tailnet.
struct Device: Codable, Hashable, Identifiable {
    var ip: String
    var name: String
    /// Nil when the device is not in a folder.
    var folder: String?
    /// An SF Symbol name. Nil shows the default icon.
    var icon: String?

    var id: String { ip }
}

enum Tailnet {
    /// Tailscale gives every device an address in 100.64.0.0/10.
    static func contains(_ address: IPv4Address) -> Bool {
        let bytes = address.rawValue
        return bytes[bytes.startIndex] == 100 && bytes[bytes.startIndex + 1] & 0xC0 == 64
    }

    /// The IPv4 address behind `host`, also when a dual-stack listener reports it as IPv6.
    static func ipv4(_ host: NWEndpoint.Host?) -> String? {
        let address: IPv4Address? = switch host {
        case .ipv4(let address): address
        case .ipv6(let address): address.asIPv4
        default: nil
        }
        return address.map { $0.rawValue.map(String.init).joined(separator: ".") }
    }

    /// This device's Tailscale address, or nil when Tailscale is off. Only tunnel interfaces count,
    /// because mobile carriers use the same address range.
    static func localIP() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        for entry in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee, let address = entry.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: entry.ifa_name).hasPrefix("utun") else { continue }
            let raw = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let bytes = withUnsafeBytes(of: raw) { Data($0) }
            if let ip = IPv4Address(bytes), contains(ip) { return ipv4(.ipv4(ip)) }
        }
        return nil
    }

    /// The device name Tailscale's DNS gives for an address.
    static func name(of ip: String) async -> String? {
        await Task.detached {
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = withUnsafePointer(to: address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(address.sin_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NAMEREQD)
                }
            }
            return status == 0 ? String(cString: buffer).firstLabel : nil
        }.value
    }

    /// Looks up a MagicDNS name or checks a typed address. Nil when it is not a Tailscale device.
    static func resolve(_ host: String) async -> String? {
        await Task.detached {
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &result) == 0, let result else { return nil }
            defer { freeaddrinfo(result) }
            let raw = result.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard let ip = IPv4Address(withUnsafeBytes(of: raw) { Data($0) }), contains(ip) else { return nil }
            return ipv4(.ipv4(ip))
        }.value
    }

    /// Whether QuickShare is open and reachable on a device.
    static func ping(_ ip: String, port: UInt16 = Link.port) async -> Bool {
        await withCheckedContinuation { continuation in
            let link = Link(host: ip, port: port, queue: DispatchQueue(label: "quickshare.ping"))
            var isReady = false
            link.onOpen = { link.send(.ping) }
            link.onMessage = { kind, _ in
                isReady = kind == .ready
                link.close()
            }
            link.onClose = { continuation.resume(returning: isReady) }
            link.start()
            link.queue.asyncAfter(deadline: .now() + 4) { link.close() }
        }
    }
}

extension String {
    var firstLabel: String { split(separator: ".").first.map(String.init) ?? self }
}
