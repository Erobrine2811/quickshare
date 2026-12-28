import Foundation

/// Reads the tailnet from the Tailscale app on this Mac. Used only when the user looks for devices to add.
enum TailscaleCLI {
    private static let paths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
    ]

    /// Macs, iPhones, and iPads that are online. Empty when Tailscale's command line tool can't be reached.
    static func onlineDevices() async -> [Device] {
        await Task.detached {
            guard let path = paths.first(where: FileManager.default.isExecutableFile) else { return [] }
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = ["status", "--json"]
            // Without this, the binary inside Tailscale.app opens the app instead of acting as the command line tool.
            process.environment = ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI": "1"]) { $1 }
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return onlineDevices(inStatus: data)
        }.value
    }

    static func onlineDevices(inStatus data: Data) -> [Device] {
        struct Status: Decodable {
            struct Node: Decodable {
                var DNSName: String
                var HostName: String
                var OS: String
                var TailscaleIPs: [String]?
                var Online: Bool?
            }
            var Peer: [String: Node]?
        }
        let peers = (try? JSONDecoder().decode(Status.self, from: data))?.Peer ?? [:]
        return peers.values.compactMap { node in
            guard ["macOS", "iOS"].contains(node.OS), node.Online == true,
                  let ip = node.TailscaleIPs?.first(where: { !$0.contains(":") }) else { return nil }
            return Device(ip: ip, name: node.DNSName.isEmpty ? node.HostName : node.DNSName.firstLabel,
                          icon: node.OS == "iOS" ? "iphone" : "laptopcomputer")
        }
    }
}
