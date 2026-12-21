import AppKit

/// An image on a note. The picture itself is stored apart, under its id.
struct Placed: Codable, Equatable {
    var id: UUID
    /// From the top left of the page, in points.
    var frame: CGRect
    var source: CaptureSource?
}

/// A line drawn on a note.
struct Stroke: Codable, Equatable {
    var color: String
    var width: CGFloat
    /// From the top left of the page, in points.
    var points: [CGPoint]

    /// Ink follows the text color, so it shows in light and dark mode. The others are the bookmark colors.
    static let colors = [PenColor(rawValue: "Ink")] + Accent.allCases.map { PenColor(rawValue: $0.rawValue) }
    static let widths: [CGFloat] = [2, 4, 9]

    var path: NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        guard let first = points.first else { return path }
        path.move(to: first)
        // A single click still leaves a dot.
        points.count == 1 ? path.line(to: first) : points.dropFirst().forEach(path.line)
        return path
    }
}

struct PenColor: RawRepresentable, Equatable {
    var rawValue: String
    var color: NSColor { Accent(rawValue: rawValue)?.color ?? .labelColor }
}

/// An image that can be dragged anywhere on the page and resized from its lower right corner.
final class Picture: NSImageView {
    let id: UUID
    var source: CaptureSource?
    /// Before and after a move or resize.
    var changed: ((CGRect, CGRect) -> Void)?
    var remove: (() -> Void)?
    private var start: (frame: CGRect, point: CGPoint, corner: Bool)?
    private var chosen = false { didSet { needsDisplay = true } }

    init(_ id: UUID, _ image: NSImage) {
        self.id = id
        super.init(frame: .zero)
        self.image = image
        imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityLabel("Image")
        toolTip = "Drag to move. Drag the corner to resize."
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    // A note does not take the keyboard for most clicks. It must for this one, so Delete reaches the picture.
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func becomeFirstResponder() -> Bool { chosen = true; return true }
    override func resignFirstResponder() -> Bool { chosen = false; return true }
    // Over the blur, views are blended with what is behind them, which washes the picture out.
    override var allowsVibrancy: Bool { false }

    /// Outlined for a moment, without taking the keyboard, where Delete would remove it.
    func pointOut() {
        chosen = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if let self { self.chosen = self.window?.firstResponder === self }
        }
    }

    private var corner: CGRect { CGRect(x: bounds.maxX - 14, y: bounds.maxY - 14, width: 14, height: 14) }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        addCursorRect(corner, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard let superview else { return }
        window?.makeFirstResponder(self)
        let point = superview.convert(event.locationInWindow, from: nil)
        start = (frame, point, corner.contains(convert(event.locationInWindow, from: nil)))
    }

    override func mouseDragged(with event: NSEvent) {
        // Delete or undo can take the picture away in the middle of a drag.
        guard let start, let superview else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        let dx = point.x - start.point.x, dy = point.y - start.point.y
        if start.corner {
            let width = max(32, start.frame.width + dx)
            frame.size = CGSize(width: width, height: width * start.frame.height / start.frame.width)
        } else {
            frame.origin = CGPoint(x: max(0, start.frame.minX + dx), y: max(0, start.frame.minY + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let start, start.frame != frame { changed?(start.frame, frame) }
        start = nil
    }

    func copy(to board: NSPasteboard) {
        guard let tiff = image?.tiffRepresentation else { return }
        board.clearContents()
        board.setData(tiff, forType: .tiff)
        if let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            board.setData(png, forType: .png)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: remove?()
        case 53: window?.makeFirstResponder(superview)
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard chosen else { return }
        NSColor.controlAccentColor.set()
        let edge = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        edge.lineWidth = 2
        edge.stroke()
        NSBezierPath(rect: corner.insetBy(dx: 2, dy: 2)).fill()
    }
}

/// Lines drawn over the page and its images. Takes the mouse only while drawing.
final class Ink: NSView {
    var strokes = [Stroke]() { didSet { needsDisplay = true } }
    var drawing = false { didSet { window?.invalidateCursorRects(for: self) } }
    var erasing = false
    var pen = (color: Stroke.colors[0], width: Stroke.widths[1])
    var added: ((Stroke) -> Void)?
    var erased: ((Int) -> Void)?
    var finish: (() -> Void)?
    private var current: Stroke?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var allowsVibrancy: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { drawing ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { drawing }
    override var needsPanelToBecomeKey: Bool { drawing }
    override func keyDown(with event: NSEvent) { event.keyCode == 53 ? finish?() : super.keyDown(with: event) }
    override func resetCursorRects() { if drawing { addCursorRect(bounds, cursor: .crosshair) } }

    private func point(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: (point.x * 2).rounded() / 2, y: (point.y * 2).rounded() / 2)
    }

    /// The newest stroke that passes near the point.
    func stroke(near point: CGPoint) -> Int? {
        strokes.indices.last { index in
            let stroke = strokes[index], reach = stroke.width / 2 + 5
            guard let last = stroke.points.last else { return false }
            return zip(stroke.points, stroke.points.dropFirst() + [last]).contains { a, b in
                distance(point, a, b) <= reach
            }
        }
    }

    private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let t = length == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }

    override func mouseDown(with event: NSEvent) {
        if erasing { return erase(at: point(event)) }
        current = Stroke(color: pen.color.rawValue, width: pen.width, points: [point(event)])
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if erasing { return erase(at: point(event)) }
        guard current != nil else { return }
        let next = point(event)
        if next != current?.points.last { current?.points.append(next) }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let current { added?(current) }
        current = nil
    }

    private func erase(at point: CGPoint) {
        if let index = stroke(near: point) { erased?(index) }
    }

    override func draw(_ dirtyRect: NSRect) {
        for stroke in strokes + (current.map { [$0] } ?? []) {
            PenColor(rawValue: stroke.color).color.setStroke()
            stroke.path.stroke()
        }
    }
}

/// Pen color, width, eraser and Done, along the bottom of a note while drawing.
final class PenBar: NSView {
    let colorButton = TabButton(), eraser = TabButton(), done = TabButton()
    let widths = Stroke.widths.map { _ in TabButton() }
    var ink: Ink?
    var finish: (() -> Void)?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 218, height: 34))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        var x: CGFloat = 6
        func add(_ button: TabButton, _ label: String, _ action: Selector, width: CGFloat = 28) {
            button.isBordered = false
            button.title = ""
            button.target = self
            button.action = action
            button.setAccessibilityLabel(label)
            button.toolTip = label
            button.frame = CGRect(x: x, y: 3, width: width, height: 28)
            x += width + 2
            addSubview(button)
        }
        add(colorButton, "Pen Color", #selector(chooseColor))
        for (index, button) in widths.enumerated() {
            add(button, ["Thin", "Medium", "Thick"][index] + " Pen", #selector(chooseWidth))
            button.tag = index
        }
        add(eraser, "Eraser", #selector(toggleEraser))
        eraser.image = NSImage(systemSymbolName: "eraser", accessibilityDescription: "Eraser")
        done.style("Done", self, #selector(donePressed))
        done.setFrameOrigin(CGPoint(x: x + 2, y: 5))
        addSubview(done)
        setFrameSize(CGSize(width: done.frame.maxX + 6, height: 34))
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    func update() {
        guard let ink else { return }
        colorButton.image = .swatch(ink.pen.color.color)
        for (index, button) in widths.enumerated() {
            let size = Stroke.widths[index] + 3, on = !ink.erasing && ink.pen.width == Stroke.widths[index]
            button.image = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { area in
                (on ? NSColor.labelColor : .secondaryLabelColor).setFill()
                NSBezierPath(ovalIn: CGRect(x: area.midX - size / 2, y: area.midY - size / 2, width: size, height: size)).fill()
                return true
            }
            button.setAccessibilityValue(on ? "Selected" : nil)
        }
        eraser.contentTintColor = ink.erasing ? .controlAccentColor : .secondaryLabelColor
        eraser.setAccessibilityValue(ink.erasing ? "On" : "Off")
    }

    @objc private func chooseColor() {
        let menu = NSMenu()
        menu.addGrid(Stroke.colors, columns: 6, chosen: ink?.pen.color, target: self, action: #selector(colorChosen),
                     swatch: { .swatch($0.color) })
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: colorButton.frame.maxY + 4), in: self)
    }

    @objc func colorChosen(_ item: NSMenuItem) {
        guard let color = item.representedObject as? PenColor else { return }
        ink?.pen.color = color
        ink?.erasing = false
        update()
    }

    @objc func chooseWidth(_ button: NSButton) {
        ink?.pen.width = Stroke.widths[button.tag]
        ink?.erasing = false
        update()
    }

    @objc func toggleEraser() {
        ink?.erasing.toggle()
        update()
    }

    @objc private func donePressed() { finish?() }
}
