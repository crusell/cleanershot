import AppKit
import Carbon.HIToolbox
@preconcurrency import ScreenCaptureKit

enum SelectionResult {
    case area(CGRect, NSScreen, CGImage?)   // Cocoa global coordinates, and the frozen picture of it
    case window(SCWindow)
}

/// Full-screen overlay on every display for picking an area (drag) or a window (hover + click).
/// Space toggles area/window mode, Esc cancels, a click without dragging picks the whole display.
final class SelectionOverlay {
    enum Mode { case area, window }

    private(set) var mode: Mode
    private let allowWindow: Bool
    private var windows: [OverlayWindow] = []
    /// The displays as they looked before the overlay came up: it takes the mouse and the focus, which closes
    /// whatever was open only because the mouse was on it.
    private var frozen: [CGDirectDisplayID: CGImage] = [:]
    private var candidates: [(window: SCWindow, rect: CGRect)] = []  // front-to-back, Cocoa rects
    private var continuation: CheckedContinuation<SelectionResult?, Never>?
    private var previousApp: NSRunningApplication?

    private(set) var dragStart: CGPoint?
    private(set) var cursor: CGPoint = NSEvent.mouseLocation
    private(set) var hovered: (window: SCWindow, rect: CGRect)?

    var hintText: String {
        let action = mode == .area ? "Drag to select · click for full screen" : "Click a window"
        let toggle = allowWindow ? (mode == .area ? "   Space  Window" : "   Space  Area") : ""
        return action + toggle + "   Esc  Cancel"
    }

    var selection: CGRect? { dragStart.map { Geometry.rect(from: $0, to: cursor) } }

    private init(mode: Mode, allowWindow: Bool) {
        self.mode = mode
        self.allowWindow = allowWindow
    }

    private static var active: SelectionOverlay?

    /// `frozen` (see `Capture.displays`) is shown instead of the live screen, and an area is cut out of it.
    static func pick(mode: Mode, allowWindow: Bool = true, frozen: () async -> [CGDirectDisplayID: CGImage] = { [:] }) async -> SelectionResult? {
        guard active == nil else { return nil }
        let overlay = SelectionOverlay(mode: mode, allowWindow: allowWindow)
        active = overlay
        defer { active = nil }
        overlay.frozen = await frozen()
        if allowWindow { await overlay.loadWindows() }
        return await withCheckedContinuation { cont in
            overlay.continuation = cont
            overlay.present()
        }
    }

    private func loadWindows() async {
        guard let content = try? await Capture.shareableContent() else { return }
        // CGWindowList gives true z-order (front to back); SCShareableContent does not.
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let me = getpid()
        candidates = content.windows
            .filter { $0.windowLayer == 0 && $0.isOnScreen && $0.owningApplication?.processID != me
                && $0.frame.width > 40 && $0.frame.height > 40 }
            .sorted { (rank[$0.windowID] ?? .max) < (rank[$1.windowID] ?? .max) }
            .map { ($0, Geometry.cocoaRect(fromCG: $0.frame, primaryHeight: primaryHeight)) }
    }

    private func present() {
        previousApp = NSWorkspace.shared.frontmostApplication
        windows = NSScreen.screens.map { OverlayWindow(screen: $0, overlay: self, frozen: frozen[Capture.displayID(of: $0)]) }
        NSApp.activate()
        let mouse = NSEvent.mouseLocation
        for w in windows {
            if w.frame.contains(mouse) { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
        }
        NSCursor.crosshair.push()
        mouseMoved()
    }

    private func finish(_ result: SelectionResult?) {
        guard let continuation else { return }   // already finished: a late event from a closing window
        self.continuation = nil
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        previousApp?.activate()
        continuation.resume(returning: result)
    }

    private func redraw() { windows.forEach { $0.view.needsDisplay = true } }

    // MARK: Events (all points in Cocoa global coordinates)

    func mouseMoved() {
        cursor = NSEvent.mouseLocation
        if mode == .window { hovered = candidates.first { $0.rect.contains(cursor) } }
        redraw()
    }

    func mouseDown() {
        guard mode == .area else { return }
        dragStart = NSEvent.mouseLocation
        cursor = dragStart!
    }

    func mouseDragged() {
        cursor = NSEvent.mouseLocation
        redraw()
    }

    func mouseUp() {
        switch mode {
        case .window:
            if let hovered { finish(.window(hovered.window)) }
        case .area:
            guard let start = dragStart,
                  let screen = NSScreen.containing(start) else { return }
            let rect = (selection ?? .zero).intersection(screen.frame)
            dragStart = nil
            let area = rect.width < 4 || rect.height < 4 ? screen.frame : rect
            let image = frozen[Capture.displayID(of: screen)].flatMap {
                $0.cropping(to: Geometry.pixelRect(area, screenFrame: screen.frame, pixelWidth: $0.width))
            }
            finish(.area(area, screen, image))
        }
    }

    func keyDown(_ keyCode: UInt16) {
        switch Int(keyCode) {
        case kVK_Escape: finish(nil)
        case kVK_Space where allowWindow && dragStart == nil:
            mode = mode == .area ? .window : .area
            hovered = nil
            mouseMoved()
        default: break
        }
    }
}

private final class OverlayWindow: NSWindow {
    let view: OverlayView

    init(screen: NSScreen, overlay: SelectionOverlay, frozen: CGImage?) {
        view = OverlayView(overlay: overlay)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // The picture has a layer of its own, so moving the mouse only redraws what's on top of it.
        let back = NSView()
        back.wantsLayer = true
        back.layer?.contents = frozen
        contentView = back
        view.frame = back.bounds
        view.autoresizingMask = [.width, .height]
        back.addSubview(view)
        makeFirstResponder(view)
    }
    override var canBecomeKey: Bool { true }
}

private final class OverlayView: NSView {
    /// Strong: AppKit can keep a closed window alive and still send it events. `finish` breaks the cycle.
    let overlay: SelectionOverlay

    init(overlay: SelectionOverlay) {
        self.overlay = overlay
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseMoved(with event: NSEvent) { overlay.mouseMoved() }
    override func mouseDown(with event: NSEvent) { overlay.mouseDown() }
    override func mouseDragged(with event: NSEvent) { overlay.mouseDragged() }
    override func mouseUp(with event: NSEvent) { overlay.mouseUp() }
    override func keyDown(with event: NSEvent) { overlay.keyDown(event.keyCode) }

    private func local(_ r: CGRect) -> CGRect {
        r.offsetBy(dx: -(window?.frame.minX ?? 0), dy: -(window?.frame.minY ?? 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()

        let highlight: CGRect? = overlay.mode == .area ? overlay.selection : overlay.hovered?.rect
        if let highlight {
            let r = local(highlight)
            let radius: CGFloat = overlay.mode == .window ? 12 : 0   // approximates Tahoe window corners
            let shape = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
            NSGraphicsContext.current?.compositingOperation = .copy
            NSColor.clear.setFill()
            shape.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            if overlay.mode == .window {
                NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
                shape.fill()
                NSColor.controlAccentColor.setStroke()
                shape.lineWidth = 2
                shape.stroke()
            } else {
                // Dark halo keeps the white edge visible on light content.
                stroke(NSBezierPath(rect: r.insetBy(dx: -1.5, dy: -1.5)), .black.withAlphaComponent(0.35), 1)
                stroke(NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5)), .white, 1)
                drawLabel("\(Int(highlight.width)) × \(Int(highlight.height))", near: r)
            }
        } else if overlay.mode == .area {
            // Crosshair guides at the cursor.
            let c = local(CGRect(origin: overlay.cursor, size: .zero)).origin
            let guides = NSBezierPath()
            guides.move(to: CGPoint(x: c.x, y: bounds.minY)); guides.line(to: CGPoint(x: c.x, y: bounds.maxY))
            guides.move(to: CGPoint(x: bounds.minX, y: c.y)); guides.line(to: CGPoint(x: bounds.maxX, y: c.y))
            stroke(guides, .black.withAlphaComponent(0.25), 1.5)
            stroke(guides, .white.withAlphaComponent(0.7), 0.5)
        }

        if overlay.dragStart == nil, window?.frame.contains(overlay.cursor) == true {
            drawHint(overlay.hintText)
        }
    }

    private func stroke(_ path: NSBezierPath, _ color: NSColor, _ width: CGFloat) {
        color.setStroke()
        path.lineWidth = width
        path.stroke()
    }

    private func pill(_ text: String, size: CGFloat, at origin: (CGSize) -> CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let t = (text as NSString).size(withAttributes: attrs)
        let boxSize = CGSize(width: t.width + 16, height: t.height + 8)
        let box = CGRect(origin: origin(boxSize), size: boxSize)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 8, y: box.minY + 4), withAttributes: attrs)
    }

    private func drawLabel(_ text: String, near r: CGRect) {
        pill(text, size: 12) { s in
            var o = CGPoint(x: r.maxX - s.width, y: r.minY - s.height - 6)
            if o.y < bounds.minY { o.y = r.minY + 6 }
            o.x = max(bounds.minX + 4, o.x)
            return o
        }
    }

    private func drawHint(_ text: String) {
        pill(text, size: 12) { s in CGPoint(x: bounds.midX - s.width / 2, y: bounds.minY + 48) }
    }
}
