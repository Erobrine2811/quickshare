import CoreVideo
import Network
import XCTest
@testable import QuickShare

final class QuickShareTests: XCTestCase {
    func testOnlyTailscaleAddressesAreAccepted() {
        for (ip, expected) in ["100.64.0.0": true, "100.127.255.255": true, "100.63.255.255": false,
                               "100.128.0.0": false, "192.168.1.5": false, "10.64.0.1": false] {
            XCTAssertEqual(Tailnet.contains(IPv4Address(ip)!), expected, ip)
        }
    }

    func testDevicesSavedBeforeFoldersStillLoad() throws {
        let saved = Data(#"[{"ip":"100.64.0.2","name":"phone"}]"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode([Device].self, from: saved), [Device(ip: "100.64.0.2", name: "phone")])
    }

    @MainActor func testChangingAnAddressKeepsEverythingElse() async throws {
        let suite = "quickshare.tests.address"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = Shortcut(keyCode: 18, modifiers: 256, key: "1")
        defaults.set(try JSONEncoder().encode(["share 100.64.0.2": key]), forKey: "shortcuts")
        let model = AppModel(defaults: defaults)
        let shortcuts = Shortcuts(model: model)
        let phone = Device(ip: "100.64.0.2", name: "phone", folder: "Home", icon: "iphone")
        let mac = Device(ip: "100.64.0.3", name: "mac")
        model.add(phone)
        model.add(mac)

        await model.changeAddress(of: phone, to: "100.64.0.3")
        XCTAssertEqual(model.devices, [phone, mac], "Another device has that address")
        XCTAssertNotNil(model.message)
        await model.changeAddress(of: phone, to: "192.168.1.5")
        XCTAssertEqual(model.devices, [phone, mac], "Not a Tailscale address")

        await model.changeAddress(of: phone, to: "100.64.0.9")
        let moved = Device(ip: "100.64.0.9", name: "phone", folder: "Home", icon: "iphone")
        XCTAssertEqual(model.devices, [moved, mac])
        XCTAssertEqual(shortcuts.assigned.filter { $0.key.hasPrefix("share") }, ["share 100.64.0.9": key])
        // Both survive a restart.
        let restarted = AppModel(defaults: defaults)
        XCTAssertEqual(restarted.devices, [moved, mac])
        XCTAssertEqual(Shortcuts(model: restarted).assigned, shortcuts.assigned)
    }

    /// The iPhone app listens again each time it returns to the screen.
    @MainActor func testListeningAgainKeepsThePort() async throws {
        let model = AppModel()
        for _ in 1...4 {
            model.listen(at: "127.0.0.1", port: 47801)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertNil(model.message)
            let opened = expectation(description: "opened")
            let link = Link(host: "127.0.0.1", port: 47801, queue: .main)
            link.onOpen = { opened.fulfill() }
            link.start()
            await fulfillment(of: [opened], timeout: 2)
            link.close()
        }
    }

    func testDeviceKeysWorkOnEveryKeyboardLayout() {
        // The keys that type 2 and 0 on a US keyboard type ľ and é on a Slovak one.
        XCTAssertEqual(ShareChoices.index(keyCode: 19, characters: "ľ"), 1)
        XCTAssertEqual(ShareChoices.index(keyCode: 29, characters: "é"), 9)
        XCTAssertEqual(ShareChoices.index(keyCode: 0, characters: "a"), 10)
        // Slovak and US keyboards swap Y and Z, so letters go by what they type.
        XCTAssertEqual(ShareChoices.index(keyCode: 16, characters: "z"), 35)
        XCTAssertNil(ShareChoices.index(keyCode: 49, characters: " "))
    }

    func testFindsOnlyOnlineMacsAndIPhones() {
        let status = """
        {"Peer": {
          "a": {"DNSName": "phone.x.ts.net.", "HostName": "localhost", "OS": "iOS", "TailscaleIPs": ["fd7a::2", "100.64.0.2"], "Online": true},
          "b": {"DNSName": "mac.x.ts.net.", "HostName": "Mac", "OS": "macOS", "TailscaleIPs": ["100.64.0.3"], "Online": false},
          "c": {"DNSName": "server.x.ts.net.", "HostName": "server", "OS": "linux", "TailscaleIPs": ["100.64.0.4"], "Online": true}}}
        """
        XCTAssertEqual(TailscaleCLI.onlineDevices(inStatus: Data(status.utf8)),
                       [Device(ip: "100.64.0.2", name: "phone", icon: "iphone")])
        XCTAssertEqual(TailscaleCLI.onlineDevices(inStatus: Data("not json".utf8)), [])
    }

    func testMalformedVideoIsRejected() {
        let packet = VideoPacket(orientation: 6, parameterSets: [Data([1, 2, 3]), Data([4])], frame: Data([5, 6]))
        let data = packet.serialized
        XCTAssertEqual(VideoPacket(data), packet)
        // Every cut removes the frame or part of a parameter set, except the one that only shortens the frame.
        for length in 0..<(data.count - 1) { XCTAssertNil(VideoPacket(data.prefix(length)), "\(length) bytes") }
        XCTAssertNil(VideoPacket(Data([1, 1, 0xFF, 0xFF, 0xFF, 0xFF, 0])))
    }

    /// A viewer that stops acknowledging must pause the sender, and then get the newest frame rather than a backlog.
    func testSlowViewerGetsNewestFrameWithoutBacklog() throws {
        let listener = try NWListener(using: Link.parameters, on: .any)
        let listening = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { listening.fulfill() } }
        let queue = DispatchQueue(label: "viewer")
        var viewer: Link?
        var received: [VideoPacket] = []
        let offered = expectation(description: "offered")
        listener.newConnectionHandler = { connection in
            let link = Link(connection, queue: queue)
            link.maxLength = 16 << 20
            link.onMessage = { kind, body in
                if kind == .offer { link.send(.accept); offered.fulfill() }
                if kind == .video { received.append(VideoPacket(body)!) }
            }
            viewer = link
            link.start()
        }
        listener.start(queue: queue)
        wait(for: [listening], timeout: 5)

        let sender = ScreenSender(host: "127.0.0.1", port: listener.port!.rawValue)
        let accepted = expectation(description: "accepted")
        sender.onAccept = { accepted.fulfill() }
        sender.start()
        wait(for: [offered, accepted], timeout: 5)

        for index in 1...30 {
            sender.push(makeFrame(), orientation: UInt8(index))
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(queue.sync { received.map(\.orientation) }, Array(1...8))
        XCTAssertEqual(queue.sync { received.map(\.isKeyframe) }, [true] + Array(repeating: false, count: 7))
        XCTAssertNotNil(queue.sync { received[0].formatDescription })

        queue.sync { viewer?.send(.ack) }
        // Encoding can take a while on a busy Mac.
        for _ in 1...50 where queue.sync(execute: { received.count }) < 9 { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertEqual(queue.sync { received.map(\.orientation) }, Array(1...8) + [30])
        sender.stop()
        listener.cancel()
    }

    /// Declining closes the connection, which must not lose the answer.
    func testSenderLearnsItWasDeclined() throws {
        let listener = try NWListener(using: Link.parameters, on: .any)
        let listening = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { listening.fulfill() } }
        let queue = DispatchQueue(label: "viewer")
        listener.newConnectionHandler = { connection in
            let link = Link(connection, queue: queue)
            link.onMessage = { _, _ in link.close(with: .decline) }
            link.start()
        }
        listener.start(queue: queue)
        wait(for: [listening], timeout: 5)
        for _ in 1...10 {
            let ended = expectation(description: "ended")
            let sender = ScreenSender(host: "127.0.0.1", port: listener.port!.rawValue)
            sender.onEnd = { end in
                XCTAssertEqual(end, .declined)
                ended.fulfill()
            }
            sender.start()
            wait(for: [ended], timeout: 5)
        }
        listener.cancel()
    }

    private func makeFrame() -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return buffer!
    }
}
