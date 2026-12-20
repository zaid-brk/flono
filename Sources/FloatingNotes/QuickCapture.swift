import AppKit
import Carbon.HIToolbox

struct CaptureAccess {
    var trusted: () -> Bool = { AXIsProcessTrusted() }
    var screenAllowed: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var askForText: () -> Void = {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
    var askForScreen: () -> Void = { _ = CGRequestScreenCaptureAccess() }

    func require(_ choice: CaptureChooser.Choice) throws {
        switch choice {
        case .text:
            guard trusted() else {
                askForText()
                throw StorageError(message: "Allow Accessibility for text, then try again")
            }
        case .area:
            guard screenAllowed() else {
                askForScreen()
                throw StorageError(message: "Allow Screen Recording, then try again")
            }
        }
    }
}

extension App {
    var captureChoice: Binding {
        let saved = Binding(rawValue: defaults.string(forKey: "captureShortcut") ?? "")
        return saved.flatMap { Binding.forCapture.contains($0) ? $0 : nil } ?? .captureC
    }

    func captureWith(_ choice: Binding) throws {
        try captureShortcut.start(choice) { [weak self] in self?.quickCapture() }
    }

    @objc func chooseCaptureShortcut(_ item: NSMenuItem) {
        guard let choice = Binding(rawValue: item.title), Binding.forCapture.contains(choice) else { return }
        do {
            try captureWith(choice)
            defaults.set(choice.rawValue, forKey: "captureShortcut")
        } catch { show(error) }
    }

    @objc func quickCapture() {
        if capturing { chooser.cancel(); return }
        guard NSApp.modalWindow == nil, NSApp.keyWindow == nil,
              let target = NSWorkspace.shared.frontmostApplication, target != .current else {
            notice("Switch to the app you want to capture")
            return
        }
        NSApp.unhideWithoutActivation()
        captureToast.dismiss()
        capturing = true
        chooser.show(tint: background, opacity: max(opacity, 0.8)) { [weak self] choice in
            guard let self else { return }
            guard let choice else { self.capturing = false; return }
            Task { [self] in
                defer { self.capturing = false }
                do {
                    let note = try await self.capture(choice, from: target)
                    self.notice("Saved to Flono", button: "Open") { [weak self] in
                        guard let self else { return }
                        self.captureToast.dismiss()
                        if let current = try? self.store.load().first(where: { $0.id == note.id && $0.deleted == nil }) {
                            self.bringUp(current)
                        }
                    }
                } catch let error as StorageError {
                    self.notice(error.message)
                } catch {
                    self.notice("Couldn't capture this area")
                }
            }
        }
    }

    private func notice(_ message: String, button: String? = nil, action: (() -> Void)? = nil) {
        let screen = placement.fallback
        let width: CGFloat = button == nil ? 370 : 216
        let frame = CGRect(x: screen.maxX - width - 16, y: screen.minY + 16, width: width, height: 44)
        tint(captureToast, background)
        captureToast.show(message, at: placement.fit(frame), button: button, action: action)
    }

    private func capture(_ choice: CaptureChooser.Choice, from target: NSRunningApplication) async throws -> Note {
        let library = store, date = Date.now, pid = target.processIdentifier
        func checkTarget() throws {
            guard !target.isTerminated, target == NSWorkspace.shared.frontmostApplication,
                  NSApp.keyWindow == nil, library === store else {
                throw StorageError(message: "App changed. Capture cancelled.")
            }
            guard !IsSecureEventInputEnabled() else { throw StorageError(message: "Secure input. Capture cancelled.") }
        }
        try checkTarget()
        try CaptureAccess().require(choice)
        let region: CaptureRegion?
        switch choice {
        case .text:
            region = nil
        case let .area(rect, screen):
            guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let crop = CaptureRegion(rect: rect, screen: screen.frame, display: display, scale: screen.backingScaleFactor) else {
                throw StorageError(message: "Select an area on one display")
            }
            region = crop
        }

        let window = region?.window()
        let wantsText = region == nil
        var focus = FocusedContent()
        if AXIsProcessTrusted(), wantsText || window?.pid == pid {
            focus = await Task.detached(priority: .userInitiated) {
                FocusedContent.read(pid: pid, text: wantsText)
            }.value
        }
        try checkTarget()
        guard !focus.secure else { throw StorageError(message: "Protected field. Capture cancelled.") }
        var app: NSRunningApplication? = target
        var png: Data?
        if let region {
            guard window == region.window() else { throw StorageError(message: "Window changed. Capture cancelled.") }
            png = try await region.image()
            try checkTarget()
            guard window == region.window() else { throw StorageError(message: "Window changed. Capture cancelled.") }
            app = window.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
            if window?.pid != pid || focus.windowFrame != window?.frame {
                focus = FocusedContent(title: window?.title)
            }
        }
        let title = focus.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = CaptureSource(app: app?.localizedName, bundleID: app?.bundleIdentifier,
                                   title: title?.isEmpty == false ? title : nil, link: focus.link, date: date)
        return try saveCapture(text: focus.selection ?? "", png: png, source: source)
    }

    /// Goes straight to the library. No restoreGroup, panel or draft flush.
    @discardableResult
    func saveCapture(text: String = "", png: Data? = nil, source: CaptureSource) throws -> Note {
        guard png != nil || !Note(text: text).isBlank else {
            throw StorageError(message: "No readable selection. Try Area or Services.")
        }
        var note = blank()
        note.text = text
        note.cursor = text.utf16.count
        note.saved = true
        note.modified = source.date
        note.source = source
        if let png {
            guard let image = NSImage(data: png), image.size.width > 0, image.size.height > 0 else {
                throw StorageError(message: "Couldn't read the screenshot")
            }
            let width = min(image.size.width, 320)
            let frame = CGRect(x: 0, y: 26, width: width, height: width * image.size.height / image.size.width)
            note.images = [Placed(id: UUID(), frame: frame)]
        }
        do { try store.saveCapture(note, png: png) }
        catch { throw StorageError(message: "Couldn't save the capture") }
        if png != nil { readImages() }
        return note
    }
}
