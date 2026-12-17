import AppKit

struct DoubleControl {
    private var down: TimeInterval?
    private var firstRelease: TimeInterval?

    mutating func handle(control: Bool, interrupted: Bool, time: TimeInterval) -> Bool {
        if interrupted {
            self = Self()
        } else if control {
            if down != nil { self = Self() }
            else { down = time }
        } else if let start = down, time - start <= 0.3 {
            down = nil
            if let firstRelease, time - firstRelease <= 0.4 {
                self.firstRelease = nil
                return true
            }
            firstRelease = time
        } else {
            self = Self()
        }
        return false
    }
}

@MainActor
final class Shortcut {
    private var monitors = [Any]()
    private var taps = DoubleControl()

    func start(toggle: @escaping () -> Void) {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown,
                                          .rightMouseDown, .otherMouseDown, .scrollWheel]
        func observe(_ event: NSEvent) {
            let flags = event.modifierFlags.intersection([.control, .command, .option, .shift, .function])
            let mixed = event.type != .flagsChanged || ![59, 62].contains(event.keyCode)
                || !flags.subtracting(.control).isEmpty
            if taps.handle(control: flags.contains(.control), interrupted: mixed, time: event.timestamp) {
                DispatchQueue.main.async { toggle() }
            }
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: observe) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            observe(event)
            return event
        }) { monitors.append(monitor) }
    }
}
