import ScreenCaptureKit
import SwiftUI

/// Shares this Mac's screen, a window, or an app. The system picker chooses which, so the app never
/// needs the Screen Recording permission and can only see what was picked.
@MainActor @Observable
final class MacShare: NSObject {
    enum State: Equatable {
        case idle, picking(String), asking(String), live(String)
    }

    private(set) var state = State.idle
    private(set) var note: String?
    /// The screen being shared. Nil when only a window or an app is.
    private(set) var screen: NSScreen?
    var isLive: Bool {
        if case .live = state { true } else { false }
    }

    @ObservationIgnored private var device: Device?
    @ObservationIgnored private var sender: ScreenSender?
    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var output: FrameOutput?

    func start(_ device: Device) {
        guard state == .idle else { return }
        self.device = device
        note = nil
        state = .picking(device.name)
        let picker = SCContentSharingPicker.shared
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func stop() {
        if let sender { sender.stop() } else { reset() }
    }

    private func offer(_ filter: SCContentFilter) {
        guard case .picking = state, let device else { return }
        state = .asking(device.name)
        let sender = ScreenSender(host: device.ip)
        self.sender = sender
        sender.onAccept = { Task { @MainActor in await self.capture(filter, for: sender) } }
        sender.onEnd = { end in
            Task { @MainActor in
                guard self.sender === sender else { return }
                switch end {
                case .declined: self.note = "\(device.name) declined."
                case .unreachable: self.note = "Couldn't reach \(device.name)."
                case .stopped: break
                }
                self.reset()
            }
        }
        sender.start()
    }

    private func capture(_ filter: SCContentFilter, for sender: ScreenSender) async {
        guard self.sender === sender, let device else { return }
        let configuration = SCStreamConfiguration()
        let pixels = CGSize(width: filter.contentRect.width * CGFloat(filter.pointPixelScale),
                            height: filter.contentRect.height * CGFloat(filter.pointPixelScale))
        let scale = min(1, 3840 / max(pixels.width, pixels.height, 1))
        // Video encoders need even sizes.
        configuration.width = max(2, Int(pixels.width * scale) & ~1)
        configuration.height = max(2, Int(pixels.height * scale) & ~1)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        let output = FrameOutput(sender)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
        } catch {
            note = error.localizedDescription
            sender.stop()
            return
        }
        // The share may have ended while capture was starting.
        guard self.sender === sender else {
            try? await stream.stopCapture()
            return
        }
        (self.stream, self.output) = (stream, output)
        screen = Self.screen(of: filter)
        state = .live(device.name)
    }

    private static func screen(of filter: SCContentFilter) -> NSScreen? {
        guard filter.style == .display else { return nil }
        return NSScreen.screens.first {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            if #available(macOS 15.2, *) { return filter.includedDisplays.contains { $0.displayID == id } }
            return CGDisplayBounds(id) == filter.contentRect
        } ?? .main
    }

    private func reset() {
        let stream = stream
        Task { try? await stream?.stopCapture() }
        (self.stream, output, sender, device) = (nil, nil, nil, nil)
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive = false
        screen = nil
        state = .idle
    }
}

extension MacShare: SCContentSharingPickerObserver {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in self.offer(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            if case .picking = self.state { self.reset() }
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            self.note = error.localizedDescription
            self.reset()
        }
    }
}

private final class FrameOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "quickshare.capture", qos: .userInteractive)
    private let sender: ScreenSender

    init(_ sender: ScreenSender) {
        self.sender = sender
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        // Samples without an image mean nothing changed on screen.
        if let buffer = sample.imageBuffer { sender.push(buffer) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        sender.stop()
    }
}

/// Shows who sees the screen, with a way to stop.
struct MacShareBar: View {
    let share: MacShare

    var body: some View {
        if let text {
            HStack {
                if share.isLive {
                    Image(systemName: "record.circle").foregroundStyle(.red)
                }
                Text(text).lineLimit(2)
                Spacer()
                if share.state != .idle {
                    Button(share.isLive ? "Stop Sharing" : "Cancel") { share.stop() }
                }
            }
            .padding(12)
            .background(.bar)
        }
    }

    private var text: String? {
        switch share.state {
        case .idle: share.note
        case .picking(let name): "Choose what to share to \(name)"
        case .asking(let name): "Waiting for \(name) to accept…"
        case .live(let name): "Sharing to \(name)"
        }
    }
}
