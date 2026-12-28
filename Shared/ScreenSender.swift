import CoreMedia
import VideoToolbox

/// Offers this screen to one device, then encodes and sends frames once it accepts.
/// The Mac app and the iPhone broadcast extension both feed it.
///
/// It keeps only the newest captured frame and stops encoding while `window` frames are unacknowledged,
/// so a slow network lowers the frame rate instead of adding delay.
final class ScreenSender {
    enum End { case declined, unreachable, stopped }

    var onAccept: (() -> Void)?
    var onEnd: ((End) -> Void)?

    private static let window = 8
    private static let bitrates = 1_000_000.0...25_000_000.0

    private let queue = DispatchQueue(label: "quickshare.sender", qos: .userInteractive)
    private let link: Link
    private var end = End.unreachable
    private var live = false

    private var latest: (buffer: CVPixelBuffer, orientation: UInt8)?
    private var latestIsUnsent = false
    private var needsKeyframe = true
    private var unacknowledged = 0
    private var replaced = 0

    private var encoder: VTCompressionSession?
    private var encoderSize = CMVideoDimensions()
    private var bitrate = 12_000_000.0
    private var rateTimer: DispatchSourceTimer?

    init(host: String, port: UInt16 = Link.port) {
        link = Link(host: host, port: port, queue: queue)
    }

    func start() {
        link.onOpen = { [link] in link.send(.offer) }
        link.onMessage = { [weak self] kind, _ in self?.receive(kind) }
        // Holds the sender until the link closes.
        link.onClose = { self.finish() }
        link.start()
    }

    func stop() {
        queue.async { self.link.close() }
    }

    func push(_ buffer: CVPixelBuffer, orientation: UInt8 = 1) {
        queue.async {
            guard self.live else { return }
            if self.latestIsUnsent { self.replaced += 1 }
            self.latest = (buffer, orientation)
            self.latestIsUnsent = true
            self.encodeLatest()
        }
    }

    private func receive(_ kind: Link.Kind) {
        switch kind {
        case .accept where !live:
            live = true
            end = .stopped
            startAdaptingBitrate()
            onAccept?()
        case .decline:
            end = .declined
            link.close()
        case .ack:
            unacknowledged = max(0, unacknowledged - 1)
            encodeLatest()
        case .needKeyframe:
            // The screen may be still, so send the last frame again.
            needsKeyframe = true
            latestIsUnsent = latest != nil
            encodeLatest()
        default:
            break
        }
    }

    private func finish() {
        live = false
        latest = nil
        rateTimer?.cancel()
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
        onEnd?(end)
        (onAccept, onEnd) = (nil, nil)
    }

    private func encodeLatest() {
        guard live, latestIsUnsent, unacknowledged < Self.window, let latest else { return }
        let size = CMVideoDimensions(width: Int32(CVPixelBufferGetWidth(latest.buffer)),
                                     height: Int32(CVPixelBufferGetHeight(latest.buffer)))
        if encoder == nil || size.width != encoderSize.width || size.height != encoderSize.height {
            makeEncoder(size)
        }
        guard let encoder else { return link.close() }

        latestIsUnsent = false
        unacknowledged += 1
        let options = needsKeyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        needsKeyframe = false
        let status = VTCompressionSessionEncodeFrame(
            encoder, imageBuffer: latest.buffer, presentationTimeStamp: CMClock.hostTimeClock.time,
            duration: .invalid, frameProperties: options, infoFlagsOut: nil
        ) { [weak self] _, _, sample in
            let packet = sample.flatMap { VideoPacket($0, orientation: latest.orientation) }
            self?.queue.async { self?.send(packet) }
        }
        if status != noErr { send(nil) }
    }

    private func send(_ packet: VideoPacket?) {
        guard live else { return }
        guard let packet else {
            // The encoder lost this frame, so no acknowledgement will come and later frames cannot build on it.
            unacknowledged = max(0, unacknowledged - 1)
            needsKeyframe = true
            return
        }
        link.send(.video, packet.serialized)
    }

    private func makeEncoder(_ size: CMVideoDimensions) {
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
        var session: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: size.width, height: size.height, codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard let session else { return }
        VTSessionSetProperties(session, propertyDictionary: [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
            kVTCompressionPropertyKey_AverageBitRate: bitrate,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 3600,
        ] as CFDictionary)
        encoder = session
        encoderSize = size
        needsKeyframe = true
    }

    /// Lowers quality when frames had to be skipped in the last second, and raises it slowly otherwise.
    private func startAdaptingBitrate() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let wanted = bitrate * (replaced > 5 ? 0.7 : 1.1)
            replaced = 0
            let next = min(max(wanted, Self.bitrates.lowerBound), Self.bitrates.upperBound)
            guard next != bitrate else { return }
            bitrate = next
            if let encoder {
                VTSessionSetProperty(encoder, key: kVTCompressionPropertyKey_AverageBitRate, value: next as CFNumber)
            }
        }
        timer.resume()
        rateTimer = timer
    }
}
