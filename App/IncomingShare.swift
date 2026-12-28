import AVFoundation
import SwiftUI

/// A screen another device offers, and its video once accepted.
@MainActor @Observable
final class IncomingShare: Identifiable {
    enum State { case offered, waiting, live }

    let sender: String
    let ip: String
    private(set) var state = State.offered
    /// Upright size in pixels.
    private(set) var size = CGSize(width: 16, height: 10)
    private(set) var orientation: UInt8 = 1
    @ObservationIgnored let layer = AVSampleBufferDisplayLayer()

    @ObservationIgnored private let link: Link
    @ObservationIgnored private var onEnd: ((IncomingShare) -> Void)?

    init(sender: String, ip: String, link: Link, onEnd: @escaping (IncomingShare) -> Void) {
        self.sender = sender
        self.ip = ip
        self.link = link
        self.onEnd = onEnd
        layer.videoGravity = .resizeAspect
        link.queue.async {
            let end = { [weak self] in _ = Task { @MainActor in self?.ended() } }
            // The sender may already have given up while we looked up its name.
            if link.closed { end() } else { link.onClose = end }
        }
    }

    func accept() {
        guard state == .offered else { return }
        state = .waiting
        let renderer = layer.sampleBufferRenderer
        link.queue.async { [link] in
            var format: CMFormatDescription?
            var shown: (CMVideoDimensions, UInt8)?
            link.maxLength = 16 << 20
            link.onMessage = { [weak self] kind, body in
                guard kind == .video else { return }
                link.send(.ack)
                guard let packet = VideoPacket(body) else { return link.close() }
                if let new = packet.formatDescription { format = new }
                // After an error, or after iOS suspends the app, decoding needs a keyframe to start again.
                if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                    renderer.flush()
                    format = packet.formatDescription
                    if format == nil { link.send(.needKeyframe) }
                }
                guard let format, let sample = packet.sampleBuffer(format: format) else { return }
                renderer.enqueue(sample)

                let dimensions = format.dimensions
                if shown?.0.width != dimensions.width || shown?.0.height != dimensions.height || shown?.1 != packet.orientation {
                    shown = (dimensions, packet.orientation)
                    Task { @MainActor in self?.show(dimensions, orientation: packet.orientation) }
                }
            }
            link.send(.accept)
        }
    }

    func close() {
        let wasOffered = state == .offered
        link.queue.async { [link] in
            if wasOffered { link.close(with: .decline) } else { link.close() }
        }
    }

    /// The sender only sends changes, so ask for a full frame when the app returns to the foreground.
    func resume() {
        guard state == .live else { return }
        link.queue.async { [link] in link.send(.needKeyframe) }
    }

    private func show(_ dimensions: CMVideoDimensions, orientation: UInt8) {
        let isSideways = orientation >= 5
        self.orientation = orientation
        size = CGSize(width: Int(isSideways ? dimensions.height : dimensions.width),
                      height: Int(isSideways ? dimensions.width : dimensions.height))
        state = .live
    }

    private func ended() {
        onEnd?(self)
        onEnd = nil
    }
}
