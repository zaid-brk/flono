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
                    if case .area = choice { self.showScreenshot(note) }
                    else { self.notice("Saved to Flono", button: "Open", action: { [weak self] in self?.openCapture(note.id) }) }
                } catch let error as StorageError {
                    self.notice(error.message)
                } catch {
                    self.notice("Couldn't capture this area")
                }
            }
        }
    }

    private func openCapture(_ id: UUID, image: UUID? = nil) {
        captureToast.dismiss()
        guard let note = try? store.savedNote(id) else { return }
        bringUp(note)
        if let image { panels.first { $0.note.id == id }?.jump(toImage: image) }
    }

    func notice(_ message: String, button: String? = nil, change: (() -> Void)? = nil, action: (() -> Void)? = nil) {
        let screen = placement.fallback
        let width: CGFloat = change != nil ? 400 : button == nil ? 370 : 216
        let frame = CGRect(x: screen.maxX - width - 16, y: screen.minY + 16, width: width, height: 44)
        tint(captureToast, background)
        captureToast.show(message, at: placement.fit(frame), button: button, change: change, action: action)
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
        if let png { return try saveScreenshot(png, source: source) }
        return try saveCapture(text: focus.selection ?? "", source: source)
    }

    /// Save a standalone capture without changing the current screenshot destination.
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
            note.images = [try screenshot(png, source: source).placement]
        }
        do { try store.saveCapture(note, png: png) }
        catch { throw StorageError(message: "Couldn't save the capture") }
        if png != nil { readImages() }
        return note
    }
}

struct RecentShot {
    let noteID: UUID
    let imageID: UUID
    let date: Date
    // Only remove a temporary single-shot note if it is still exactly as we created it.
    let standalone: Note?
}

extension App {
    private func screenshot(_ png: Data, source: CaptureSource) throws -> (image: NSImage, placement: Placed) {
        guard let image = NSImage(data: png), image.size.width > 0, image.size.height > 0 else {
            throw StorageError(message: "Couldn't read the screenshot")
        }
        let width = min(image.size.width, 320)
        let frame = CGRect(x: 0, y: 26, width: width, height: width * image.size.height / image.size.width)
        return (image, Placed(id: UUID(), frame: frame, source: source))
    }

    private func destination(_ id: UUID) throws -> Note? {
        let panel = panels.first { $0.note.id == id }
        guard panel?.flush() != false else { throw StorageError(message: "Couldn't save the note") }
        return try store.savedNote(id)
    }

    private func append(_ placement: Placed, to note: inout Note) {
        let width = max(100, (note.fullSize ?? note.frame?.size ?? Panel.defaultSize).width - 48)
        var bottom = max(note.images.map(\.frame.maxY).max() ?? 0,
                         note.ink.map { $0.path.bounds.maxY + $0.width }.max() ?? 0)
        if !note.text.isEmpty {
            let editor = Editor()
            editor.textContainer?.containerSize = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            editor.textContainer?.lineFragmentPadding = 0
            editor.load(note.text, note.format)
            if let layout = editor.layoutManager, let container = editor.textContainer {
                layout.ensureLayout(for: container)
                bottom = max(bottom, layout.usedRect(for: container).maxY)
            }
        }
        var picture = placement
        picture.frame.origin = CGPoint(x: 0, y: max(26, bottom + 16))
        if picture.frame.width > width {
            picture.frame.size.height *= width / picture.frame.width
            picture.frame.size.width = width
        }
        note.images.append(picture)
        note.modified = .now
    }

    func saveScreenshot(_ png: Data, source: CaptureSource, now: Date = .now) throws -> Note {
        if let last = recentShot, (0..<120).contains(now.timeIntervalSince(last.date)),
           var note = try destination(last.noteID), !note.archived,
           note.images.contains(where: { $0.id == last.imageID }) {
            let (image, shot) = try screenshot(png, source: source)
            append(shot, to: &note)
            do { try store.saveCapture(note, png: png) }
            catch { throw StorageError(message: "Couldn't save the screenshot") }
            panels.first { $0.note.id == note.id }?.syncScreenshot(note, id: shot.id, image: image)
            recentShot = RecentShot(noteID: note.id, imageID: shot.id, date: now, standalone: nil)
            readImages()
            return note
        }
        let note = try saveCapture(png: png, source: source)
        recentShot = RecentShot(noteID: note.id, imageID: note.images[0].id, date: now, standalone: note)
        return note
    }

    func moveScreenshot(to id: UUID?, now: Date = .now) throws -> Note {
        guard let shot = recentShot, id != shot.noteID,
              var old = try destination(shot.noteID),
              let index = old.images.firstIndex(where: { $0.id == shot.imageID }),
              let bytes = try store.image(shot.imageID), let image = NSImage(data: bytes) else {
            throw StorageError(message: "Screenshot unavailable")
        }
        let from = panels.first { $0.note.id == old.id }
        let discard = from == nil && old == shot.standalone
        let placed = old.images.remove(at: index)
        var note: Note
        if let id {
            guard let target = try destination(id), !target.archived else {
                throw StorageError(message: "Note unavailable")
            }
            note = target
        } else {
            note = blank()
            note.saved = true
            note.source = placed.source
        }
        append(placed, to: &note)
        try store.saveCapture(note, png: nil, movingFrom: old, discardEmpty: discard)
        from?.syncScreenshot(old, id: shot.imageID, image: image)
        panels.first { $0.note.id == note.id }?.syncScreenshot(note, id: shot.imageID, image: image)
        recentShot = RecentShot(noteID: note.id, imageID: shot.imageID, date: now, standalone: id == nil ? note : nil)
        return note
    }

    func showScreenshot(_ note: Note) {
        guard let shot = recentShot else { return }
        notice("Saved to \(note.displayHeading)", button: "Open", change: { [weak self] in
            guard let self else { return }
            do {
                let menu = try self.screenshotMenu()
                let button = self.captureToast.changeButton
                menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY), in: button)
            } catch { self.notice("Couldn't load notes") }
        }) { [weak self] in self?.openCapture(note.id, image: shot.imageID) }
    }

    func screenshotMenu() throws -> NSMenu {
        let menu = NSMenu()
        let create = menu.addItem(withTitle: "New Note", action: #selector(changeDestination), keyEquivalent: "")
        create.target = self
        menu.addItem(.separator())
        let notes = try savedNotes().filter { !$0.archived }
        let titles = notes.map { String($0.displayHeading.prefix(54)) }
        let groups = Dictionary(grouping: titles, by: { $0 })
        for (note, name) in zip(notes, titles) {
            let time = note.modified.formatted(date: .abbreviated, time: .standard)
            let title = groups[name]?.count == 1 ? name : "\(name) (\(time))"
            let item = menu.addItem(withTitle: title, action: #selector(changeDestination), keyEquivalent: "")
            item.target = self
            item.representedObject = note.id
            item.toolTip = note.modified.formatted()
            if note.id == recentShot?.noteID { item.state = .on }
        }
        return menu
    }

    @objc private func changeDestination(_ item: NSMenuItem) {
        let id = item.representedObject as? UUID
        guard id != recentShot?.noteID else { return }
        do { showScreenshot(try moveScreenshot(to: id)) }
        catch { notice("Couldn't move the screenshot") }
    }
}
