import AppKit
@preconcurrency import ScreenCaptureKit

enum SelectionResult {
    case area(CGRect, NSScreen)   // Cocoa global coordinates
    case window(SCWindow)
}

/// Full-screen overlay on every display for picking an area (drag) or a window (hover + click).
/// Space toggles area/window mode, Esc cancels, a click without dragging picks the whole display.
final class SelectionOverlay {
    enum Mode { case area, window }

    private(set) var mode: Mode
    private let allowWindow: Bool
    private var windows: [OverlayWindow] = []
    private var candidates: [(window: SCWindow, rect: CGRect)] = []  // front-to-back, Cocoa rects
    private var continuation: CheckedContinuation<SelectionResult?, Never>?
    private var previousApp: NSRunningApplication?

    private(set) var dragStart: CGPoint?
    private(set) var cursor: CGPoint = NSEvent.mouseLocation
    private(set) var hovered: (window: SCWindow, rect: CGRect)?

    var selection: CGRect? { dragStart.map { Geometry.rect(from: $0, to: cursor) } }

    private init(mode: Mode, allowWindow: Bool) {
        self.mode = mode
        self.allowWindow = allowWindow
    }

    private static var active: SelectionOverlay?

    static func pick(mode: Mode, allowWindow: Bool = true) async -> SelectionResult? {
        guard active == nil else { return nil }
        let overlay = SelectionOverlay(mode: mode, allowWindow: allowWindow)
        active = overlay
        defer { active = nil }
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
        windows = NSScreen.screens.map { OverlayWindow(screen: $0, overlay: self) }
        NSApp.activate()
        let mouse = NSEvent.mouseLocation
        for w in windows {
            if w.frame.contains(mouse) { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
        }
        NSCursor.crosshair.push()
        mouseMoved()
    }

    private func finish(_ result: SelectionResult?) {
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        previousApp?.activate()
        continuation?.resume(returning: result)
        continuation = nil
    }

    private func redraw() { windows.forEach { $0.contentView?.needsDisplay = true } }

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
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(start) }) ?? NSScreen.main else { return }
            let rect = (selection ?? .zero).intersection(screen.frame)
            dragStart = nil
            finish(.area(rect.width < 4 || rect.height < 4 ? screen.frame : rect, screen))
        }
    }

    func keyDown(_ keyCode: UInt16) {
        switch keyCode {
        case 53: finish(nil)                                     // Esc
        case 49 where allowWindow && dragStart == nil:          // Space
            mode = mode == .area ? .window : .area
            hovered = nil
            mouseMoved()
        default: break
        }
    }
}

private final class OverlayWindow: NSWindow {
    init(screen: NSScreen, overlay: SelectionOverlay) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = OverlayView(overlay: overlay)
    }
    override var canBecomeKey: Bool { true }
}

private final class OverlayView: NSView {
    unowned let overlay: SelectionOverlay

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
            NSColor.clear.setFill()
            r.fill(using: .copy)
            if overlay.mode == .window {
                NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
                r.fill()
            }
            let border = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            (overlay.mode == .window ? NSColor.controlAccentColor : NSColor.white).setStroke()
            border.stroke()
            if overlay.mode == .area { drawLabel("\(Int(highlight.width)) × \(Int(highlight.height))", near: r) }
        } else if overlay.mode == .area {
            // Crosshair guides at the cursor.
            let c = local(CGRect(origin: overlay.cursor, size: .zero)).origin
            NSColor.white.withAlphaComponent(0.6).setStroke()
            let guides = NSBezierPath()
            guides.move(to: CGPoint(x: c.x, y: bounds.minY)); guides.line(to: CGPoint(x: c.x, y: bounds.maxY))
            guides.move(to: CGPoint(x: bounds.minX, y: c.y)); guides.line(to: CGPoint(x: bounds.maxX, y: c.y))
            guides.lineWidth = 0.5
            guides.stroke()
        }
    }

    private func drawLabel(_ text: String, near r: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var box = CGRect(x: r.maxX - size.width - 12, y: r.minY - size.height - 10, width: size.width + 12, height: size.height + 6)
        if box.minY < bounds.minY { box.origin.y = r.minY + 4 }
        box.origin.x = max(bounds.minX + 4, box.origin.x)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: attrs)
    }
}
