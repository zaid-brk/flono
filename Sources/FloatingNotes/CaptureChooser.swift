import AppKit

@MainActor
final class CaptureChooser {
    enum Choice {
        case text
        case area(CGRect, NSScreen)
    }

    private var overlays: [CaptureOverlay] = []
    private var completion: ((Choice?) -> Void)?

    func show(tint: Tint, opacity: Double, choose: @escaping (Choice?) -> Void) {
        cancel()
        let screens = NSScreen.screens
        let pointer = NSEvent.mouseLocation
        guard let active = screens.first(where: { $0.frame.contains(pointer) }) ?? screens.first else {
            choose(nil)
            return
        }
        completion = choose
        // Only one panel takes key events, even when the drag starts on another display.
        for screen in screens where screen !== active {
            let overlay = CaptureOverlay(screen: screen, chooser: self, keyboard: false)
            overlays.append(overlay)
            overlay.orderFrontRegardless()
        }
        let primary = CaptureOverlay(screen: active, chooser: self, keyboard: true)
        overlays.append(primary)
        primary.showButtons(tint: tint, opacity: opacity)
        NSCursor.crosshair.push()
        primary.makeKeyAndOrderFront(nil)
        guard primary.isKeyWindow else { cancel(); return }
        NSAccessibility.post(element: primary, notification: .announcementRequested, userInfo: [
            .announcement: "Capture selected text with T, or press A and drag an area. Escape cancels.",
            .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func cancel() { finish(nil) }

    @objc fileprivate func selectText() { finish(.text) }

    @objc fileprivate func selectArea() {
        guard let primary = overlays.last, !primary.surface.isHidden else { return }
        primary.makeFirstResponder(nil)
        primary.surface.isHidden = true
        primary.invalidateCursorRects(for: primary.canvas)
        NSCursor.crosshair.set()
    }

    fileprivate func finish(_ choice: Choice?) {
        guard let complete = completion else { return }
        completion = nil
        for panel in overlays {
            panel.chooser = nil
            panel.orderOutToOtherApp()
        }
        overlays.removeAll()
        NSCursor.pop()
        complete(choice)
    }
}

private final class CaptureOverlay: FloatingPanel {
    weak var chooser: CaptureChooser?
    private let captureScreen: NSScreen
    private let keyboard: Bool
    fileprivate let canvas = CaptureCanvas()
    override var canBecomeKey: Bool { keyboard && super.canBecomeKey }

    init(screen: NSScreen, chooser: CaptureChooser, keyboard: Bool) {
        captureScreen = screen
        self.keyboard = keyboard
        self.chooser = chooser
        super.init(frame: screen.frame)
        level = .screenSaver
        hasShadow = false
        isMovable = false
        animationBehavior = .none
        title = "Capture"
        contentView = canvas
        canvas.overlay = self
        setFrame(screen.frame, display: false)
    }

    func showButtons(tint: Tint, opacity: Double) {
        guard let chooser else { return }
        let visible = convertFromScreen(captureScreen.visibleFrame)
        surface.frame = CGRect(x: visible.midX - 86, y: visible.maxY - 56, width: 172, height: 44)
        surface.autoresizingMask = []
        backdrop.frame = surface.bounds
        backdrop.color = tint.color
        backdrop.opacity = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : opacity
        canvas.addSubview(surface)

        let text = TabButton()
        text.style("Text   T", chooser, #selector(CaptureChooser.selectText))
        text.setAccessibilityLabel("Capture selected text, T")
        text.frame = CGRect(x: 6, y: 6, width: 80, height: 32)
        surface.addSubview(text)
        let area = TabButton()
        area.style("Area   A", chooser, #selector(CaptureChooser.selectArea))
        area.setAccessibilityLabel("Select screen area, A")
        area.frame = CGRect(x: 86, y: 6, width: 80, height: 32)
        surface.addSubview(area)
        text.nextKeyView = area
        area.nextKeyView = text
    }

    override func resignKey() {
        super.resignKey()
        chooser?.cancel()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .rightMouseDown || (event.type == .keyDown && event.keyCode == 53) {
            chooser?.cancel()
            return
        }
        if event.type == .keyDown, !surface.isHidden,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "t": chooser?.selectText(); return
            case "a": chooser?.selectArea(); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    func finishDrag(_ rect: CGRect) {
        let global = convertToScreen(rect)
        guard global.width >= 4, global.height >= 4, captureScreen.frame.contains(global),
              NSScreen.screens.contains(captureScreen) else {
            chooser?.cancel()
            return
        }
        chooser?.finish(.area(global, captureScreen))
    }
}

private final class CaptureCanvas: NSView {
    weak var overlay: CaptureOverlay?
    private var start: CGPoint?
    private var selection = CGRect.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        if let bar = overlay?.surface, bar.superview === self, !bar.isHidden {
            addCursorRect(bar.frame, cursor: .arrow)
        }
    }

    override func mouseDown(with event: NSEvent) {
        overlay?.chooser?.selectArea()
        start = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = event.locationInWindow
        selection = CGRect(x: start.x, y: start.y,
                           width: point.x - start.x, height: point.y - start.y).standardized
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        mouseDragged(with: event)
        overlay?.finishDrag(selection)
    }

    override func draw(_ dirtyRect: NSRect) {
        // A fully transparent panel lets mouse clicks through to the app underneath.
        NSColor.black.withAlphaComponent(start == nil ? 0.04 : 0.22).setFill()
        bounds.fill(using: .copy)
        guard !selection.isEmpty else { return }
        NSColor.clear.setFill()
        selection.fill(using: .copy)
        NSColor.white.setStroke()
        NSBezierPath(rect: selection).stroke()
    }
}
