import ReplayKit

/// Runs in its own process while the iPhone broadcasts, so sharing continues when the user leaves the app.
final class SampleHandler: RPBroadcastSampleHandler {
    private var sender: ScreenSender?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard let target = BroadcastTarget.load() else {
            return finish("Open QuickShare and choose a device first.")
        }
        let sender = ScreenSender(host: target.ip)
        sender.onEnd = { [weak self] end in
            switch end {
            case .declined: self?.finish("\(target.name) declined.")
            case .unreachable: self?.finish("Couldn't reach \(target.name). Check that Tailscale is on and QuickShare is open there.")
            case .stopped: self?.finish("\(target.name) stopped viewing.")
            }
        }
        self.sender = sender
        sender.start()
    }

    override func processSampleBuffer(_ sample: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video, let buffer = sample.imageBuffer else { return }
        let orientation = CMGetAttachment(sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber
        sender?.push(buffer, orientation: orientation?.uint8Value ?? 1)
    }

    override func broadcastFinished() {
        sender?.onEnd = nil
        sender?.stop()
    }

    /// iOS shows the message in an alert.
    private func finish(_ message: String) {
        finishBroadcastWithError(NSError(domain: "QuickShare", code: 0, userInfo: [NSLocalizedDescriptionKey: message]))
    }
}
