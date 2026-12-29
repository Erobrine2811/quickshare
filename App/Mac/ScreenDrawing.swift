import SwiftUI

/// Lets the person sharing a whole screen draw and put notes on it while they hold a shortcut.
/// Everything is in windows on that screen, so the capture includes it and the viewer needs nothing new.
@MainActor @Observable
final class ScreenDrawing {
    struct Ink: Hashable {
        let name: String
        let color: NSColor
        /// Readable on top of `color`.
        let text: Color

        static let all = [
            Ink(name: "Red", color: .systemRed, text: .white), Ink(name: "Yellow", color: .systemYellow, text: .black),
            Ink(name: "Green", color: .systemGreen, text: .black), Ink(name: "Blue", color: .systemBlue, text: .white),
            Ink(name: "White", color: .white, text: .black), Ink(name: "Black", color: .black, text: .white),
        ]
    }

    enum Tool: String, CaseIterable {
        case pen = "Pen", line = "Line", rectangle = "Rectangle", circle = "Circle"

        var symbol: String {
            switch self {
            case .pen: "scribble"
            case .line: "line.diagonal"
            case .rectangle: "rectangle"
            case .circle: "circle"
            }
        }
    }

    var tool = Tool.pen
    var ink = Ink.all[0]

    @ObservationIgnored private var canvas: DrawingPanel?
    @ObservationIgnored private var menu: DrawingPanel?
    @ObservationIgnored private var notes: [NotePanel] = []

    /// Starts drawing on the shared screen. `screen` is nil when only a window or an app is shared,
    /// because the capture then leaves these windows out.
    func hold(on screen: NSScreen?) {
        if let screen {
            let canvas = canvas ?? DrawingPanel(CanvasView(drawing: self, onClick: { [unowned self] in addNote(at: $0) }), level: 0)
            self.canvas = canvas
            canvas.setFrame(screen.frame, display: true)
            canvas.ignoresMouseEvents = false
            canvas.orderFrontRegardless()
            for note in notes { note.orderFrontRegardless() }
        }
        guard menu == nil, let visible = (screen ?? .main)?.visibleFrame else { return }
        let content = FirstClickView(rootView: DrawingMenu(drawing: self, canDraw: screen != nil))
        let menu = DrawingPanel(content, level: 2)
        let size = content.fittingSize
        menu.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 8, width: size.width, height: size.height), display: true)
        menu.orderFrontRegardless()
        self.menu = menu
    }

    /// Drawings and notes stay until they are cleared or the share ends.
    func release() {
        canvas?.ignoresMouseEvents = true
        menu?.close()
        menu = nil
    }

    func clear() {
        (canvas?.contentView as? CanvasView)?.clear()
        for note in notes { note.close() }
        notes = []
    }

    func end() {
        release()
        clear()
        canvas?.close()
        canvas = nil
    }

    private func addNote(at point: NSPoint) {
        let note = NotePanel(ink: ink, at: point) { [weak self] note in
            self?.notes.removeAll { $0 === note }
            note.close()
        }
        notes.append(note)
        note.edit()
    }
}

/// A see-through window above everything else that leaves the user's app active.
private class DrawingPanel: NSPanel {
    init(_ content: NSView, level: Int) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = content
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        self.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + level)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// Control turns a click into a right click, but it may be part of the shortcut being held.
    override func sendEvent(_ event: NSEvent) {
        guard [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type), event.modifierFlags.contains(.control),
              let plain = NSEvent.mouseEvent(
                with: event.type, location: event.locationInWindow, modifierFlags: event.modifierFlags.subtracting(.control),
                timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
                clickCount: event.clickCount, pressure: event.pressure)
        else { return super.sendEvent(event) }
        super.sendEvent(plain)
    }
}

/// Reacts to the first click even though QuickShare is not the active app.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Dragging draws with the chosen tool, and a click without dragging adds a note.
private final class CanvasView: NSView {
    private unowned let drawing: ScreenDrawing
    private let onClick: (NSPoint) -> Void
    private var start: NSPoint?
    private var last = NSPoint.zero
    private var penPath = CGMutablePath()
    /// What the current drag draws.
    private var shape: CAShapeLayer?

    init(drawing: ScreenDrawing, onClick: @escaping (NSPoint) -> Void) {
        self.drawing = drawing
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func clear() {
        (start, shape) = (nil, nil)
        layer?.sublayers = nil
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        if shape == nil {
            // A hand moves a little during a click.
            guard hypot(point.x - start.x, point.y - start.y) > 4 else { return }
            let shape = CAShapeLayer()
            shape.strokeColor = drawing.ink.color.cgColor
            shape.fillColor = nil
            shape.lineWidth = 5
            shape.lineCap = .round
            shape.lineJoin = .round
            layer?.addSublayer(shape)
            self.shape = shape
            penPath = CGMutablePath()
            penPath.move(to: start)
            last = start
        }
        shape?.path = switch drawing.tool {
        case .pen: extendPen(to: point)
        case .line: Self.line(from: start, to: point)
        case .rectangle: CGPath(rect: Self.box(from: start, to: point), transform: nil)
        case .circle: Self.circle(from: start, to: point)
        }
    }

    /// Curves through the midpoints look smooth even when the mouse moves fast.
    private func extendPen(to point: NSPoint) -> CGPath? {
        penPath.addQuadCurve(to: CGPoint(x: (last.x + point.x) / 2, y: (last.y + point.y) / 2), control: last)
        last = point
        let shown = penPath.mutableCopy()
        shown?.addLine(to: point)
        return shown
    }

    /// Snaps to horizontal or vertical within about 5 degrees.
    private static func line(from start: NSPoint, to end: NSPoint) -> CGPath {
        let (width, height) = (abs(end.x - start.x), abs(end.y - start.y))
        var end = end
        if height < width * 0.09 { end.y = start.y }
        if width < height * 0.09 { end.x = start.x }
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)
        return path
    }

    /// An oval that snaps to an even circle when its sides are within 10 percent.
    private static func circle(from start: NSPoint, to end: NSPoint) -> CGPath {
        var end = end
        let (width, height) = (abs(end.x - start.x), abs(end.y - start.y))
        if abs(width - height) < max(width, height) * 0.1 { end.y = start.y + (end.y < start.y ? -width : width) }
        return CGPath(ellipseIn: box(from: start, to: end), transform: nil)
    }

    private static func box(from start: NSPoint, to end: NSPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    override func mouseUp(with event: NSEvent) {
        if start != nil, shape == nil, let window { onClick(window.convertPoint(toScreen: event.locationInWindow)) }
        (start, shape) = (nil, nil)
    }
}

private struct DrawingMenu: View {
    @Bindable var drawing: ScreenDrawing
    let canDraw: Bool

    var body: some View {
        HStack(spacing: 10) {
            if canDraw {
                ForEach(ScreenDrawing.Tool.allCases, id: \.self) { tool in
                    Button { drawing.tool = tool } label: {
                        Image(systemName: tool.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 28, height: 28)
                            .background(.primary.opacity(drawing.tool == tool ? 0.2 : 0), in: .rect(cornerRadius: 7))
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(tool.rawValue)
                    .accessibilityAddTraits(drawing.tool == tool ? .isSelected : [])
                }
                Divider().frame(height: 20)
                ForEach(ScreenDrawing.Ink.all, id: \.self) { ink in
                    Button { drawing.ink = ink } label: {
                        Circle().fill(Color(nsColor: ink.color))
                            .overlay { Circle().strokeBorder(.primary.opacity(0.25)) }
                            .frame(width: 20, height: 20)
                            .padding(4)
                            .overlay { if drawing.ink == ink { Circle().strokeBorder(.primary, lineWidth: 2) } }
                            .contentShape(.circle)
                    }
                    .accessibilityLabel(ink.name)
                    .accessibilityAddTraits(drawing.ink == ink ? .isSelected : [])
                }
                Divider().frame(height: 20)
                Button { drawing.clear() } label: {
                    Label("Clear", systemImage: "trash").padding(.vertical, 6).contentShape(.rect)
                }
            } else {
                Text("To draw, share a whole screen instead of a window or an app.").padding(.vertical, 6)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: .capsule)
        .overlay { Capsule().strokeBorder(.primary.opacity(0.15)) }
        .fixedSize()
    }
}

/// A bubble of text that can be typed in, moved, and resized at any time, also after the shortcut is released.
private final class NotePanel: DrawingPanel {
    private static let minimum = CGSize(width: 120, height: 52)
    private let note: Note
    private let remove: (NotePanel) -> Void

    init(ink: ScreenDrawing.Ink, at point: NSPoint, remove: @escaping (NotePanel) -> Void) {
        note = Note(ink: ink)
        self.remove = remove
        let content = FirstClickView(rootView: AnyView(EmptyView()))
        super.init(content, level: 1)
        content.rootView = AnyView(NoteView(note: note, panel: self))
        content.sizingOptions = []
        becomesKeyOnlyIfNeeded = true
        setFrame(NSRect(x: point.x, y: point.y - Self.minimum.height, width: 240, height: Self.minimum.height), display: true)
    }

    override var canBecomeKey: Bool { true }

    func edit() {
        // Becoming key resets the focus, so the text field has to appear afterwards.
        makeKeyAndOrderFront(nil)
        note.isEditing = true
    }

    /// Gives the keyboard back to the app the user was in.
    func finish() {
        orderOut(nil)
        if !note.text.isEmpty { orderFrontRegardless() }
    }

    override func resignKey() {
        super.resignKey()
        note.isEditing = false
        // AppKit still uses the panel after this returns.
        if note.text.isEmpty { Task { discard() } }
    }

    func discard() { remove(self) }

    /// Changes the size and keeps the top left corner in place.
    func resize(to size: CGSize) {
        let size = CGSize(width: max(size.width, Self.minimum.width), height: max(size.height, note.textHeight, Self.minimum.height))
        setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    func fit(textHeight: CGFloat) {
        note.textHeight = textHeight
        if frame.height < textHeight { resize(to: frame.size) }
    }
}

@MainActor @Observable
private final class Note {
    let ink: ScreenDrawing.Ink
    var text = ""
    var isEditing = false
    @ObservationIgnored var textHeight: CGFloat = 0

    init(ink: ScreenDrawing.Ink) {
        self.ink = ink
    }
}

private struct NoteView: View {
    @Bindable var note: Note
    unowned let panel: NotePanel
    @FocusState private var isTyping: Bool
    @State private var isHovering = false
    /// The panel and the mouse when a drag began.
    @State private var grabbed: (frame: NSRect, mouse: NSPoint)?

    var body: some View {
        Group {
            if note.isEditing {
                TextField("", text: $note.text, prompt: Text("Type here").foregroundStyle(note.ink.text.opacity(0.6)), axis: .vertical)
                    .textFieldStyle(.plain)
                    .tint(note.ink.text)
                    .focused($isTyping)
                    .onSubmit { panel.finish() }
                    .onExitCommand { panel.finish() }
                    .task { isTyping = true }
            } else {
                Text(note.text)
            }
        }
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(note.ink.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 13)
        .padding(.leading, 14)
        .padding(.trailing, 28)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panel.fit(textHeight: $0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: note.ink.color), in: .rect(cornerRadius: 14))
        .contentShape(.rect)
        .onTapGesture { panel.edit() }
        .gesture(drag { frame, moved in panel.setFrameOrigin(NSPoint(x: frame.minX + moved.width, y: frame.minY + moved.height)) })
        .overlay(alignment: .topTrailing) {
            Button { panel.discard() } label: { control("xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete note")
        }
        .overlay(alignment: .bottomTrailing) {
            control("arrow.down.right")
                .gesture(drag { frame, moved in
                    panel.resize(to: CGSize(width: frame.width + moved.width, height: frame.height - moved.height))
                })
                .accessibilityLabel("Resize note")
        }
        .onHover { isHovering = $0 }
    }

    private func control(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(note.ink.text.opacity(0.8))
            .opacity(isHovering || note.isEditing ? 1 : 0)
            .frame(width: 24, height: 24)
            .contentShape(.rect)
    }

    /// Follows the mouse on the screen, because the view itself moves during the drag.
    private func drag(_ change: @escaping (NSRect, CGSize) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { _ in
                let mouse = NSEvent.mouseLocation
                let start = grabbed ?? (panel.frame, mouse)
                grabbed = start
                change(start.frame, CGSize(width: mouse.x - start.mouse.x, height: mouse.y - start.mouse.y))
            }
            .onEnded { _ in grabbed = nil }
    }
}
