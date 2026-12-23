import AppKit
import Carbon.HIToolbox

struct DoubleControl {
    private var down: TimeInterval?
    private var firstRelease: TimeInterval?
    private var spoiled: TimeInterval?

    mutating func handle(control: Bool, interrupted: Bool, time: TimeInterval) -> Bool {
        if interrupted {
            self = Self()
            spoiled = control ? time : nil
        } else if control {
            // Both Control keys at once, or a chord, is not a tap. Wait until neither is held.
            // macOS can drop a release, for example while an app enters full screen, so an old press expires.
            if let held = down ?? spoiled {
                self = Self()
                if time - held <= 0.5 { spoiled = held; return false }
            }
            down = time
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

enum Binding: String {
    case control = "Double Control"
    case command = "Option + Command + N"
    case shift = "Control + Shift + N"
    case pullCommand = "Option + Command + K"
    case pullSpace = "Option + Space"
    case pullShift = "Control + Shift + P"
    case captureFour = "Control + Shift + 4"
    case captureC = "Control + Shift + C"
    case captureFourOption = "Option + Command + 4"
    case off = "Menu only"

    /// The choices offered for each global command.
    static let forNotes: [Binding] = [.control, .command, .shift, .off]
    static let forPull: [Binding] = [.pullCommand, .pullSpace, .pullShift, .off]
    static let forCapture: [Binding] = [.captureC, .captureFour, .captureFourOption, .off]

    var keys: (code: Int, modifiers: Int)? {
        switch self {
        case .command: (kVK_ANSI_N, optionKey | cmdKey)
        case .shift: (kVK_ANSI_N, controlKey | shiftKey)
        case .pullCommand: (kVK_ANSI_K, optionKey | cmdKey)
        case .pullSpace: (kVK_Space, optionKey)
        case .pullShift: (kVK_ANSI_P, controlKey | shiftKey)
        case .captureFour: (kVK_ANSI_4, controlKey | shiftKey)
        case .captureC: (kVK_ANSI_C, controlKey | shiftKey)
        case .captureFourOption: (kVK_ANSI_4, optionKey | cmdKey)
        case .control, .off: nil
        }
    }
}

@MainActor
final class Shortcut {
    private var monitors = [Any]()
    private var taps = DoubleControl()

    private static var sequence: UInt32 = 0
    private(set) var registrationID: UInt32?
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var callback: (() -> Void)?
    private var pressed = false
    private(set) var binding: Binding = .off
    /// Double Control started without Accessibility and hears no other app until it starts again.
    private var deaf = false
    var trusted: () -> Bool = { AXIsProcessTrusted() }

    var needsPermission: Bool { binding == .control && !trusted() }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if let registered { UnregisterEventHotKey(registered) }
        if let handler { RemoveEventHandler(handler) }
        registrationID = nil
        registered = nil
        handler = nil
        callback = nil
        pressed = false
        taps = DoubleControl()
        binding = .off
        deaf = false
    }

    /// Starts Double Control again once Accessibility is allowed. True if it did.
    @discardableResult func retry() -> Bool {
        guard deaf, trusted(), let callback else { return false }
        stop()
        binding = .control
        self.callback = callback
        observeControl(callback)
        return true
    }

    func start(_ choice: Binding, toggle: @escaping () -> Void) throws {
        if let keys = choice.keys {
            if choice == binding { callback = toggle; return }
            // Reserve the replacement before giving up a working shortcut.
            var token: EventHotKeyRef?
            Self.sequence &+= 1
            let id = Self.sequence
            let result = RegisterEventHotKey(UInt32(keys.code), UInt32(keys.modifiers),
                EventHotKeyID(signature: 0x464e4f54, id: id), GetApplicationEventTarget(),
                UInt32(kEventHotKeyExclusive), &token)
            guard result == noErr, let token else {
                throw StorageError(message: "Could not register " + choice.rawValue + ". It may already be in use.")
            }
            if handler == nil {
                var kinds = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
                    EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
                }
                let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                    guard let event, let context else { return OSStatus(eventNotHandledErr) }
                    var key = EventHotKeyID()
                    guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                        nil, &key) == noErr, key.signature == 0x464e4f54 else {
                        return OSStatus(eventNotHandledErr)
                    }
                    let owner = Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue()
                    return MainActor.assumeIsolated {
                        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                        return owner.receive(id: key.id, down: down) ? noErr : OSStatus(eventNotHandledErr)
                    }
                }, 2, &kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
                guard status == noErr else {
                    UnregisterEventHotKey(token)
                    throw StorageError(message: "Unable to receive shortcut events.")
                }
            }
            monitors.forEach { NSEvent.removeMonitor($0) }
            monitors.removeAll()
            if let registered { UnregisterEventHotKey(registered) }
            registrationID = id
            registered = token
            pressed = false
            binding = choice
            deaf = false
            callback = toggle
            return
        }
        stop()
        binding = choice
        guard choice == .control else { return }
        callback = toggle
        deaf = !trusted()
        observeControl(toggle)
    }

    @discardableResult func receive(id: UInt32, down: Bool) -> Bool {
        guard registrationID == id else { return false }
        let fire = down && !pressed
        pressed = down
        if fire { callback?() }
        return true
    }

    private func observeControl(_ toggle: @escaping () -> Void) {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown,
                                          .rightMouseDown, .otherMouseDown, .scrollWheel]
        let observe: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            let flags = event.modifierFlags.intersection([.control, .command, .option, .shift, .function])
            let mixed = event.type != .flagsChanged || ![59, 62].contains(event.keyCode)
                || !flags.subtracting(.control).isEmpty
            if self.taps.handle(control: flags.contains(.control), interrupted: mixed, time: event.timestamp) {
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
