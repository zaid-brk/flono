import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate {
    let shortcut = Shortcut()
    var status: NSStatusItem!
    var store: Store!
    var panels = [Panel]()
    weak var lastFocused: Panel?
    var previous: CGRect? {
        get {
            guard let string = defaults.string(forKey: "lastPanelFrame") else { return nil }
            let rect = NSRectFromString(string)
            return rect.isEmpty || rect.isInfinite ? nil : rect
        }
        set { defaults.set(newValue.map(NSStringFromRect), forKey: "lastPanelFrame") }
    }
    private var smokeDirectory: URL?
    var started = false
    var defaults = UserDefaults.standard
    var background: Tint {
        Tint(rawValue: defaults.string(forKey: "backgroundTint") ?? "") ?? .pine
    }

    @objc func chooseTint(_ sender: NSMenuItem) {
        guard let choice = Tint(rawValue: sender.title) else { return }
        defaults.set(choice.rawValue, forKey: "backgroundTint")
        panels.forEach { $0.apply(choice) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let testing = CommandLine.arguments.contains("--qa")
            var root = URL.applicationSupportDirectory.appending(path: "FloatingNotes")
            if testing {
                // Per-bundle, so two QA builds running side by side never share notes or settings.
                let name = (Bundle.main.bundleIdentifier ?? "com.zaidbrk.FloatingNotes") + ".qa"
                root = FileManager.default.temporaryDirectory.appending(path: name)
                defaults = UserDefaults(suiteName: name)!
            }
            #if DEBUG
            if CommandLine.arguments.contains("--smoke-test") {
                let id = UUID().uuidString
                root = FileManager.default.temporaryDirectory.appending(path: id)
                defaults = UserDefaults(suiteName: id)!
                smokeDirectory = root
                DispatchQueue.main.async { self.checkMenu() }
            }
            #endif
            guard try claim(root) else { return NSApp.terminate(nil) }
            store = try Store(url: root.appending(path: "notes.sqlite"))
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            status.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Floating Notes")
            status.button?.toolTip = "Floating Notes"
            status.menu = NSMenu()
            status.menu?.delegate = self
            if testing { toggle() }
            let choice = Binding(rawValue: defaults.string(forKey: "shortcut") ?? "") ?? .control
            if !CommandLine.arguments.contains("--smoke-test") { configure(choice) }
        } catch {
            show(error)
            NSApp.terminate(nil)
        }
    }

    private func cleanSmokeFixture() {
        guard let root = smokeDirectory else { return }
        defaults.removePersistentDomain(forName: root.lastPathComponent)
        try? FileManager.default.removeItem(at: root)
    }

    func applicationWillTerminate(_ notification: Notification) { shortcut.stop() }

    private func configure(_ choice: Binding) {
        do {
            try shortcut.start(choice) { [weak self] in
                if NSApp.modalWindow == nil { self?.toggle() }
            }
            defaults.set(choice.rawValue, forKey: "shortcut")
        } catch { show(error) }
    }

    @objc func chooseShortcut(_ item: NSMenuItem) {
        if let choice = Binding(rawValue: item.title) { configure(choice) }
    }

    func show(_ error: Error) {
        NSAlert(error: error).runModal()
        returnFocus()
    }

    @objc func toggle() {
        if panels.contains(where: { $0.isVisible }) {
            guard panels.allSatisfy({ $0.flush() }) else { return }
            // NSApp.orderedWindows leaves out panels.
            let order = (NSWindow.windowNumbers(options: []) ?? []).compactMap { number in
                panels.first { $0.windowNumber == number.intValue }
            }
            if order.count == panels.count { panels = order.reversed() }
            if let lastFocused, let index = panels.firstIndex(of: lastFocused) {
                panels.remove(at: index)
                panels.append(lastFocused)
            }
            previous = panels.last?.frame
            panels.forEach { $0.orderOut(nil) }
            returnFocus()
            return
        }
        if restoreGroup(), panels.isEmpty { open(Note()) }
    }

    // Alerts activate this app. Once no note is visible, step aside so the previous app gets the keyboard back.
    private func returnFocus() {
        guard !panels.contains(where: { $0.isVisible }), NSApp.modalWindow == nil,
              NSWorkspace.shared.frontmostApplication == .current else { return }
        NSApp.hide(nil)
    }

    private func restoreGroup() -> Bool {
        NSApp.unhideWithoutActivation()
        if !started {
            do {
                let drafts = try store.load().filter { !$0.saved }
                started = true
                for note in drafts.reversed() { open(note) }
            } catch { show(error); return false }
        }

        for panel in panels {
            panel.setFrame(placement.fit(panel.frame), display: true)
            panel.orderFrontRegardless()
        }
        panels.last?.makeKeyAndOrderFront(nil)
        return true
    }

    private var placement: Placement {
        let screens = NSScreen.screens
        let active = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        return Placement(screens: screens.map(\.visibleFrame),
                         fallback: active?.visibleFrame ?? CGRect(x: 0, y: 0, width: 400, height: 440))
    }

    @objc func newNote() {
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        open(Note())
    }

    func open(_ note: Note) {
        if let panel = panels.first(where: { $0.note.id == note.id }) {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let layout = placement
        let center = layout.fallback
        let initial = CGRect(x: center.midX - 200, y: center.midY - 220, width: 400, height: 440)
        let anchor = lastFocused?.frame ?? panels.last?.frame ?? previous ?? initial
        let frame = layout.place(note.frame ?? anchor, avoiding: panels.map(\.frame))
        let panel = Panel(note, store: store, frame: frame)
        panel.apply(background)
        panel.didFocus = { [weak self, weak panel] in self?.lastFocused = panel }
        panel.report = { [weak self] in self?.show($0) }
        panel.didClose = { [weak self, weak panel] in
            self?.previous = panel?.frame
            if self?.lastFocused === panel { self?.lastFocused = nil }
            self?.panels.removeAll { $0 === panel }
            self?.returnFocus()
        }
        panels.append(panel)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.editor)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        let layout = placement
        var occupied = [CGRect]()
        for panel in panels {
            let adjusted = layout.place(panel.frame, avoiding: occupied)
            panel.setFrame(adjusted, display: true)
            occupied.append(adjusted)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let frame = lastFocused?.frame ?? panels.last?.frame { previous = frame }
        guard panels.allSatisfy({ $0.flush() }) else { return .terminateCancel }
        cleanSmokeFixture()
        return .terminateNow
    }
}

extension App: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ label: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let entry = menu.addItem(withTitle: label, action: action, keyEquivalent: key)
            entry.target = self
            return entry
        }
        _ = item(panels.contains(where: { $0.isVisible }) ? "Hide Notes" : "Show Notes", #selector(toggle))
        _ = item("New Note", #selector(newNote), key: "n")
        let current = panels.first(where: { $0.isKeyWindow }) ?? lastFocused
        if let current, current.isVisible, panels.contains(current) {
            let save = item("Save and Exit", #selector(Panel.saveAndExit), key: "s")
            save.target = current
        }
        let colors = NSMenu()
        for choice in Tint.allCases {
            let entry = colors.addItem(withTitle: choice.rawValue, action: #selector(chooseTint), keyEquivalent: "")
            entry.target = self
            entry.state = background == choice ? .on : .off
            let swatch = NSImage(size: NSSize(width: 14, height: 14))
            swatch.lockFocus()
            choice.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 12, height: 12)).fill()
            swatch.unlockFocus()
            entry.image = swatch
        }
        menu.addItem(withTitle: "Background Tint", action: nil, keyEquivalent: "").submenu = colors
        let shortcuts = NSMenu()
        for choice in Binding.allCases {
            let entry = shortcuts.addItem(withTitle: choice.rawValue, action: #selector(chooseShortcut), keyEquivalent: "")
            entry.target = self
            entry.state = shortcut.binding == choice ? .on : .off
        }
        menu.addItem(withTitle: "Shortcut", action: nil, keyEquivalent: "").submenu = shortcuts
        if shortcut.needsPermission {
            menu.addItem(withTitle: "Double Control needs Accessibility. Choose a shortcut above.", action: nil, keyEquivalent: "")
        }
        do {
            for note in try store.load().filter({ $0.saved }) {
                let name = String(note.text.split(separator: "\n").first?.prefix(40) ?? "")
                item(name.isEmpty ? "Untitled" : name, #selector(reopen)).representedObject = note
            }
        } catch { show(error) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Floating Notes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    @objc func reopen(_ sender: NSMenuItem) {
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        if let note = sender.representedObject as? Note { open(note) }
    }
}

@main
enum Launcher {
    @MainActor static func main() {
        let app = NSApplication.shared
        let coordinator = App()
        app.setActivationPolicy(.accessory)
        app.delegate = coordinator
        withExtendedLifetime(coordinator) { app.run() }
    }
}
