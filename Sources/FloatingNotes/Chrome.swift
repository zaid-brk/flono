import AppKit

/// The tint over the blur. Drawing instead of using a layer color keeps it right when the appearance changes.
final class Backdrop: NSView {
    var color = NSColor.clear { didSet { needsDisplay = true } }
    var opacity = 1.0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        // A pale tint turns grey over dark windows, so light mode lets half as much through.
        let light = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        color.withAlphaComponent(light ? (1 + opacity) / 2 : opacity).setFill()
        bounds.fill(using: .copy)
    }
}

/// The blurred window surface. Reports when the pointer enters or leaves.
final class Surface: NSVisualEffectView {
    var hover: ((Bool) -> Void)?
    var contextMenu: (() -> NSMenu?)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        state = .active
        blendingMode = .behindWindow
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        // The layer clips the content. The blur behind the window needs its own mask, or its square corners show.
        let mask = NSImage(size: NSSize(width: 33, height: 33), flipped: false) {
            NSBezierPath(roundedRect: $0, xRadius: 16, yRadius: 16).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        mask.resizingMode = .stretch
        maskImage = mask
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    // Right-clicks on the header, title, strip and bookmark bubble up to here.
    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
}

/// What every window of the app shares: borderless, blurred, above other apps and on every Space.
class FloatingPanel: NSPanel {
    let surface: Surface
    /// Tints only the background, so text and controls keep their full contrast.
    let backdrop = Backdrop()

    init(frame: CGRect, resizable: Bool = false) {
        surface = Surface(frame: CGRect(origin: .zero, size: frame.size))
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, resizable ? .resizable : []],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        contentView = surface
        backdrop.frame = surface.bounds
        backdrop.autoresizingMask = [.width, .height]
        surface.addSubview(backdrop)
    }
    /// While true no window here can take the keyboard.
    private static var letsGo = false
    override var canBecomeKey: Bool { !Self.letsGo }

    /// Closes this window and gives the keyboard back to the app in front. macOS would give it to a note that is open.
    func orderOutToOtherApp() {
        Self.letsGo = true
        orderOut(nil)
        Self.letsGo = false
    }
}

/// Empty space along the top. Drag to move the note, double-click to collapse or expand it.
final class Header: NSView {
    var toggle: (() -> Void)?
    var collapsed = false { didSet { setAccessibilityLabel(collapsed ? "Expand note" : "Collapse note") } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Collapse note")
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { collapsed }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { toggle?(); return true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { toggle?() } else { window?.performDrag(with: event) }
    }
    override func keyDown(with event: NSEvent) {
        if collapsed, ["\r", " "].contains(event.charactersIgnoringModifiers) { toggle?() }
        else { super.keyDown(with: event) }
    }
}

/// The bookmark. Click it to change the note's color.
final class Ribbon: NSView {
    static let size = CGSize(width: 14, height: 32)
    var accent = Accent.lime {
        didSet { needsDisplay = true; setAccessibilityLabel("Bookmark color, " + accent.rawValue) }
    }
    var choose: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        toolTip = "Change color"
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    // Reachable with Tab, but a click must not take the cursor out of the text.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { bounds.fill() }
    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\r", " ": choose?()
        case "\t": window?.selectNextKeyView(nil)
        case "\u{19}": window?.selectPreviousKeyView(nil)
        default: super.keyDown(with: event)
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { choose?() }
    override func accessibilityPerformPress() -> Bool { choose?(); return true }

    override func draw(_ dirtyRect: NSRect) {
        accent.color.setFill()
        Self.shape(in: bounds).fill()
    }

    static func shape(in area: CGRect) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 0, y: area.maxY))
        path.line(to: CGPoint(x: area.maxX, y: area.maxY))
        path.line(to: CGPoint(x: area.maxX, y: 0))
        path.line(to: CGPoint(x: area.midX, y: area.width * 5 / 14))
        path.line(to: .zero)
        path.close()
        return path
    }
}

extension Accent {
    /// The bookmark in miniature, for lists.
    var bookmark: NSImage {
        NSImage(size: NSSize(width: 8, height: 16), flipped: false) { area in
            color.setFill()
            Ribbon.shape(in: area).fill()
            return true
        }
    }
}

class TabButton: NSButton {
    // As with the bookmark, a click must not take the cursor out of the text.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }
    // Buttons normally join the Tab order only with Full Keyboard Access on.
    override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
    // A window that never takes the keyboard has to act on the first click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        window?.canBecomeKey == false || (window as? NSPanel)?.becomesKeyOnlyIfNeeded == true
    }

    func style(_ label: String, _ target: AnyObject, _ action: Selector) {
        title = label
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .medium)
        contentTintColor = .labelColor
        self.target = target
        self.action = action
        sizeToFit()
        setFrameSize(CGSize(width: frame.width + 12, height: 24))
    }
}

/// Lays out from the top, like text.
final class Upright: NSView {
    override var isFlipped: Bool { true }
}

/// A bookmark to filter by, with its color and name. On, it is filled.
final class Chip: TabButton {
    /// The bookmarks it stands for. None for the notes without one.
    let bookmarks: Set<UUID>
    private let color: NSColor?

    init(_ name: String, _ color: NSColor?, _ bookmarks: Set<UUID>) {
        self.bookmarks = bookmarks
        self.color = color
        super.init(frame: .zero)
        setButtonType(.pushOnPushOff)
        title = name
        toolTip = name
        setAccessibilityLabel(name + " notes")
        let width = ceil((name as NSString).size(withAttributes: [.font: Self.words]).width)
        setFrameSize(CGSize(width: min(width, 150) + 32, height: 24))
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    private static let words = NSFont.systemFont(ofSize: 12)

    // Over the blur, buttons are blended with what is behind them, which washes the color out.
    override var allowsVibrancy: Bool { false }

    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds)
        return super.becomeFirstResponder()
    }

    private var pill: NSBezierPath { NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 11, yRadius: 11) }

    override func draw(_ dirtyRect: NSRect) {
        if state == .on {
            NSColor.labelColor.withAlphaComponent(0.18).setFill()
            pill.fill()
        }
        let dot = NSBezierPath(ovalIn: CGRect(x: 7, y: bounds.midY - 5, width: 10, height: 10).insetBy(dx: color == nil ? 0.75 : 0, dy: color == nil ? 0.75 : 0))
        if let color {
            color.setFill()
            dot.fill()
        } else {
            NSColor.secondaryLabelColor.setStroke()
            dot.lineWidth = 1.5
            dot.stroke()
        }
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        let name = NSAttributedString(string: title, attributes: [
            .font: Self.words, .foregroundColor: state == .on ? NSColor.labelColor : .secondaryLabelColor, .paragraphStyle: cut])
        let height = ceil(name.size().height)
        name.draw(with: CGRect(x: 22, y: bounds.midY - height / 2, width: bounds.width - 29, height: height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { pill.fill() }
}

/// Invisible until the pointer is over the note or the button has keyboard focus.
final class QuietButton: TabButton {
    var revealed = false { didSet { update() } }
    private var focused = false { didSet { update() } }

    private func update() {
        NSAnimationContext.runAnimationGroup {
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            animator().alphaValue = revealed || focused ? 1 : 0
        }
    }
    override func becomeFirstResponder() -> Bool { focused = true; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { focused = false; return super.resignFirstResponder() }
}
