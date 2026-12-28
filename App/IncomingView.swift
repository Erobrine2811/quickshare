import AVFoundation
import SwiftUI

/// Asks whether to view an offered screen, then shows it.
struct IncomingView: View {
    let share: IncomingShare

    var body: some View {
        switch share.state {
        case .offered:
            VStack(spacing: 20) {
                Image(systemName: "rectangle.inset.filled.and.person.filled")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text("\(share.sender) wants to share its screen")
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Decline", role: .cancel) { share.close() }
                        .keyboardShortcut(.cancelAction)
                    Button("View Screen") { share.accept() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
                .buttonStyle(.bordered)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .waiting, .live:
            ZStack {
                Color.black
                VideoSurface(layer: share.layer, size: share.size, orientation: share.orientation)
                if share.state == .waiting {
                    ProgressView("Waiting for \(share.sender)…")
                        .tint(.white)
                        .foregroundStyle(.white)
                }
            }
            .ignoresSafeArea()
            #if os(iOS)
            .overlay(alignment: .topTrailing) {
                Button("Stop viewing", systemImage: "xmark.circle.fill") { share.close() }
                    .labelStyle(.iconOnly)
                    .font(.title)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.5))
                    .padding()
            }
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            #endif
        }
    }
}

/// Fits and rotates the layer inside a view.
@MainActor
private func place(_ layer: CALayer, in bounds: CGRect, orientation: UInt8) {
    let angle: CGFloat = switch orientation {
    case 3: .pi
    case 6: .pi / 2
    case 8: -.pi / 2
    default: 0
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let isSideways = orientation >= 5
    layer.bounds = CGRect(x: 0, y: 0, width: isSideways ? bounds.height : bounds.width,
                          height: isSideways ? bounds.width : bounds.height)
    layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
    #if os(macOS)
    // Mac layers have their origin at the bottom left, so positive angles turn the other way.
    layer.setAffineTransform(CGAffineTransform(rotationAngle: -angle))
    #else
    layer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
    #endif
    CATransaction.commit()
}

#if os(macOS)
private struct VideoSurface: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    let size: CGSize
    let orientation: UInt8

    final class Surface: NSView {
        var video: CALayer?
        var orientation: UInt8 = 1 { didSet { needsLayout = true } }

        override func layout() {
            super.layout()
            if let video { place(video, in: bounds, orientation: orientation) }
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        view.video = layer
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.orientation = orientation
    }
}

/// Shows an incoming share in its own window, even when the device list is closed.
@MainActor
final class IncomingWindow: NSObject, NSWindowDelegate {
    private static var current: IncomingWindow?

    private let share: IncomingShare
    private let window: NSWindow
    private var activity: NSObjectProtocol?

    static func show(_ share: IncomingShare) {
        current?.window.close()
        current = IncomingWindow(share)
    }

    private init(_ share: IncomingShare) {
        self.share = share
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = share.sender
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        // QuickShare is rarely the active app, so a normal window would open behind the others and go unnoticed.
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: IncomingView(share: share))
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate()
        NSSound(named: "Glass")?.play()
        follow()
    }

    /// Resizes the window to match the shared screen, and closes it when the share ends.
    private func follow() {
        withObservationTracking {
            guard share.state != .offered else { return }
            window.level = .normal
            window.collectionBehavior = .fullScreenPrimary
            if share.state == .live { fit(share.size) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private func fit(_ size: CGSize) {
        activity = activity ?? ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Viewing a shared screen")
        guard size.width > 0, size.height > 0, let screen = window.screen ?? .main else { return }
        window.contentAspectRatio = size
        guard !window.styleMask.contains(.fullScreen) else { return }
        let available = CGSize(width: screen.visibleFrame.width * 0.8, height: screen.visibleFrame.height * 0.8)
        let scale = min(available.width / size.width, available.height / size.height, 1)
        window.setContentSize(CGSize(width: size.width * scale, height: size.height * scale))
        window.center()
    }

    static func end(_ share: IncomingShare) {
        guard current?.share === share else { return }
        current?.window.close()
    }

    func windowWillClose(_ notification: Notification) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        share.close()
        // AppKit still uses the window after this returns, so keep it until the next turn of the run loop.
        Task { if Self.current === self { Self.current = nil } }
    }
}
#else
/// Pinch to zoom, because a Mac screen is small on an iPhone.
private struct VideoSurface: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    let size: CGSize
    let orientation: UInt8

    final class Surface: UIScrollView, UIScrollViewDelegate {
        let content = UIView()
        var video: CALayer?
        var size = CGSize.zero
        var orientation: UInt8 = 1
        private var fitted: (CGSize, CGSize, UInt8)?

        override func layoutSubviews() {
            super.layoutSubviews()
            if fitted == nil || fitted! != (bounds.size, size, orientation), let video, size.width > 0 {
                fitted = (bounds.size, size, orientation)
                zoomScale = 1
                let scale = min(bounds.width / size.width, bounds.height / size.height)
                content.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
                contentSize = content.frame.size
                place(video, in: content.bounds, orientation: orientation)
            }
            // Keep the picture centred while it is smaller than the screen.
            content.center = CGPoint(x: max(contentSize.width, bounds.width) / 2,
                                     y: max(contentSize.height, bounds.height) / 2)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.delegate = view
        view.maximumZoomScale = 6
        view.contentInsetAdjustmentBehavior = .never
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        view.addSubview(view.content)
        view.content.layer.addSublayer(layer)
        view.video = layer
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.size = size
        view.orientation = orientation
        view.setNeedsLayout()
    }
}
#endif
