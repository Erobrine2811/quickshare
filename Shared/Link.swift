import Foundation
import Network

/// One TCP connection between two devices. Each message is a kind byte, a big-endian UInt32 length, and a body.
/// Tailscale already encrypts the traffic, so the messages are plain. Closing the link ends the share.
/// Callbacks run on `queue`, which also guards all state.
final class Link: @unchecked Sendable {
    enum Kind: UInt8 {
        /// "Is QuickShare open?" and its answer.
        case ping = 1, ready
        case offer, accept, decline
        case video, ack, needKeyframe
    }

    static let port: UInt16 = 47800

    let queue: DispatchQueue
    var onOpen: (() -> Void)?
    var onMessage: ((Kind, Data) -> Void)?
    var onClose: (() -> Void)?
    /// Raised for the viewer once the user accepts, so a stranger cannot make us buffer large messages.
    var maxLength = 1 << 20

    private let connection: NWConnection
    private(set) var closed = false

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    convenience init(host: String, port: UInt16 = Link.port, queue: DispatchQueue) {
        let endpoint = NWEndpoint.hostPort(host: .init(host), port: .init(rawValue: port)!)
        self.init(NWConnection(to: endpoint, using: Link.parameters), queue: queue)
    }

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.serviceClass = .interactiveVideo
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    var remoteHost: NWEndpoint.Host? { Self.host(connection.currentPath?.remoteEndpoint ?? connection.endpoint) }

    private static func host(_ endpoint: NWEndpoint?) -> NWEndpoint.Host? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        return host
    }

    func start() {
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                self.onOpen?()
                if !self.closed { self.receive() }
            case .waiting, .failed, .cancelled:
                self.close()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ kind: Kind, _ body: Data = Data(), then done: (() -> Void)? = nil) {
        var message = Data(capacity: body.count + 5)
        message.append(kind.rawValue)
        message.append(bigEndian: UInt32(body.count))
        message.append(body)
        connection.send(content: message, completion: .contentProcessed { error in
            if error != nil { self.close() }
            done?()
        })
    }

    /// Sends a last message, then closes. Closing right after `send` can drop the message.
    func close(with kind: Kind) {
        send(kind) { self.close() }
    }

    /// Call on `queue`.
    func close() {
        guard !closed else { return }
        closed = true
        let onClose = onClose
        (onOpen, onMessage, self.onClose) = (nil, nil, nil)
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose?()
    }

    private func receive() {
        read(5) { header in
            guard let kind = Kind(rawValue: header[0]) else { return self.close() }
            let length = Int(header.dropFirst().bigEndianUInt32)
            guard length <= self.maxLength else { return self.close() }
            self.read(length) { body in
                self.onMessage?(kind, body)
                if !self.closed { self.receive() }
            }
        }
    }

    private func read(_ count: Int, then handle: @escaping (Data) -> Void) {
        guard count > 0 else { return handle(Data()) }
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
            guard !self.closed else { return }
            guard let data, data.count == count else { return self.close() }
            handle(Data(data))
        }
    }
}

extension Data {
    mutating func append(bigEndian value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    /// Reads the first four bytes.
    var bigEndianUInt32: UInt32 { prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }
}
