import AppKit
import ServiceManagement

@MainActor
final class App: NSObject, NSApplicationDelegate {
    let shortcut = Shortcut(), pullShortcut = Shortcut(), captureShortcut = Shortcut()
    let chooser = CaptureChooser()
    lazy var captureToast = Toast()
    var capturing = false
    var answers: AnswerBook!
    var screenshots: ScreenshotFolder!
    var screenshotReader = Reader()
    var recentShot: RecentShot?
    var status: NSStatusItem!
    var store: Store! {
        didSet {
            let saved = try? store.bookmarks()
            bookmarks = saved ?? []
            bookmarksUnread = saved == nil
            screenshotReader = Reader()
            answers = AnswerBook(directory: store.url.deletingLastPathComponent())
            screenshots?.stop()
            screenshots = ScreenshotFolder(directory: store.url.deletingLastPathComponent())
            screenshots.changed = { [weak self] in
                guard let self else { return }
                self.screenshotReader = Reader()
                self.list.refreshScreenshots()
            }
            screenshots.start()
            recentShot = nil
            store?.didWrite = { [weak self] in DispatchQueue.main.async { self?.remindersChanged(); self?.scheduleLibraryRefresh() } }
            // At launch, and when a backup brings in other reminders, and images it has no words for.
            tried = []
            remindersChanged()
        }
    }
    var panels = [Panel]()
    var library: LibraryWindow?
    weak var embedded: Panel?
    var libraryRefresh: Timer?
    var bookmarks = [Bookmark]()
    /// The list above is empty because it could not be read, so it must not be saved.
    var bookmarksUnread = false
    weak var lastFocused: Panel?
    /// The library had the keyboard after any note did.
    var libraryWasLast = false
    let list = NotesList()
    private let reader = Reader()
    let toast = Toast()
    let cheatSheet = CheatSheet()
    let picker = ReminderPicker()
    lazy var welcome = Welcome()
    /// Nothing without a bundle, as in tests, and nothing in test runs that share the real app's alerts.
    private var alerts: Alerts?
    var confirm: (_ question: String, _ detail: String) -> Bool = { question, detail in
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = detail
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        // Return must not erase anything by accident.
        delete.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    var alert: (Error) -> Void = { NSAlert(error: $0).runModal() }
    var confirmRestore: (Date) -> Bool = { date in
        let alert = NSAlert()
        alert.messageText = "Go back to the backup from \(date.menuLabel)?"
        alert.informativeText = "It replaces all notes. The notes you have now are backed up first."
        alert.addButton(withTitle: "Restore").keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    private var backupTimer: Timer?
    var backupFailed = false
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
        guard let choice = sender.representedObject as? Tint else { return }
        defaults.set(choice.rawValue, forKey: "backgroundTint")
        paint()
    }

    var opacity: Double {
        max(Tint.lowestOpacity, defaults.object(forKey: "backgroundOpacity") as? Double ?? Tint.defaultOpacity)
    }

    @objc func changeOpacity(_ sender: NSSlider) {
        defaults.set(sender.doubleValue, forKey: "backgroundOpacity")
        paint()
    }

    private func paint() { panels.forEach { $0.apply(background, opacity: opacity) } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            // macOS starts an app without arguments for a Service or at login, so a QA copy is marked in its Info.plist too.
            let testing = CommandLine.arguments.contains("--qa")
                || Bundle.main.object(forInfoDictionaryKey: "FlonoQA") != nil
            var root = URL.applicationSupportDirectory.appending(path: "FloatingNotes")
            if testing {
                // Per-bundle, so two QA builds running side by side never share notes or settings.
                let name = (Bundle.main.bundleIdentifier ?? "com.zaidbrk.FloatingNotes") + ".qa"
                root = FileManager.default.temporaryDirectory.appending(path: name)
                defaults = UserDefaults(suiteName: name)!
            }
            if CommandLine.arguments.contains("--smoke-test") {
                let id = UUID().uuidString
                root = FileManager.default.temporaryDirectory.appending(path: id)
                defaults = UserDefaults(suiteName: id)!
                smokeDirectory = root
                DispatchQueue.main.async {
                    if testing && CommandLine.arguments.contains("--library-preview") { self.previewLibrary() }
                    else { self.checkMenu() }
                }
            }
            guard try claim(root) else { return NSApp.terminate(nil) }
            // A test copy with the real app's identity would cancel the real reminders.
            if !CommandLine.arguments.contains("--smoke-test"),
               !testing || Bundle.main.object(forInfoDictionaryKey: "FlonoQA") != nil {
                alerts = Alerts()
                alerts?.open = { [weak self] in self?.openReminder($0, item: $1) }
            }
            for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                                   (.default, .NSSystemClockDidChange), (.default, .NSSystemTimeZoneDidChange)] {
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.matchReminders() }
                }
            }
            // Reduce Transparency can be switched while notes are open.
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.paint() } }
            store = try Store(url: root.appending(path: "notes.sqlite"))
            _ = try? deletedNotes()
            let unreadable = store.unreadable.count
            try? store.dropUnusedImages()
            store.clearUnfinished()
            backUp()
            backupTimer = .scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.backUp(); self?.matchReminders() }
            }
            backupTimer?.tolerance = 600
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let url = Bundle.main.url(forResource: "FlonoTemplate", withExtension: "svg"),
               let mark = NSImage(contentsOf: url), mark.isValid {
                mark.size = NSSize(width: 18, height: 18)
                mark.isTemplate = true
                mark.accessibilityDescription = "Flono"
                status.button?.image = mark
            } else {
                status.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Flono")
            }
            status.button?.toolTip = "Flono"
            status.menu = NSMenu()
            status.menu?.delegate = self
            NSApp.servicesProvider = self
            // Once, as the menu goes on saying it.
            let lost = (bookmarksUnread ? ["Bookmarks"] : []) + (unreadable > 0 ? [unreadable == 1 ? "1 note" : "\(unreadable) notes"] : [])
            if !lost.isEmpty { notice(lost.joined(separator: " and ") + " could not be read") }
            let new = smokeDirectory == nil && isNewUser()
            if testing, smokeDirectory == nil, !new { toggle() }
            let choice = Binding(rawValue: defaults.string(forKey: "shortcut") ?? "") ?? .control
            if !CommandLine.arguments.contains("--smoke-test") {
                configure(choice)
                // If another app has it, the menu says so. An alert at every launch would be too much.
                try? pullWith(pullChoice)
                try? captureWith(captureChoice)
                for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
                    NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.chooser.cancel(); self?.shortcut.retry() }
                    }
                }
                if new { showWelcome() }
            }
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

    func applicationWillTerminate(_ notification: Notification) {
        PasteHandoff.finish()
        shortcut.stop()
        pullShortcut.stop()
        captureShortcut.stop()
    }

    private func configure(_ choice: Binding) {
        do {
            try shortcut.start(choice) { [weak self] in
                if NSApp.modalWindow == nil { self?.toggle() }
            }
            defaults.set(choice.rawValue, forKey: "shortcut")
        } catch { show(error) }
    }

    private var pullChoice: Binding { Binding(rawValue: defaults.string(forKey: "pullShortcut") ?? "") ?? .pullCommand }

    private func pullWith(_ choice: Binding) throws {
        try pullShortcut.start(choice) { [weak self] in
            if NSApp.modalWindow == nil { self?.togglePull() }
        }
    }

    @objc func choosePullShortcut(_ item: NSMenuItem) {
        guard let choice = Binding(rawValue: item.title) else { return }
        do {
            try pullWith(choice)
            defaults.set(choice.rawValue, forKey: "pullShortcut")
        } catch { show(error) }
    }

    @objc func chooseShortcut(_ item: NSMenuItem) {
        if let choice = Binding(rawValue: item.title) { configure(choice) }
    }

    func show(_ error: Error) {
        alert(error)
        returnFocus()
    }

    @objc func toggle() {
        chooser.cancel()
        list.orderOut(nil)
        cheatSheet.dismiss()
        picker.orderOut(nil)
        var floating = panels.filter { $0 !== embedded }
        if floating.contains(where: { $0.isVisible }) {
            guard floating.allSatisfy({ $0.flush() }) else { return }
            // NSApp.orderedWindows leaves out panels.
            let order = (NSWindow.windowNumbers(options: []) ?? []).compactMap { number in
                floating.first { $0.windowNumber == number.intValue }
            }
            if order.count == floating.count { floating = order.reversed() }
            if let lastFocused, let index = floating.firstIndex(of: lastFocused) {
                floating.remove(at: index)
                floating.append(lastFocused)
            }
            previous = floating.last?.fullFrame
            panels = floating + (embedded.map { [$0] } ?? [])
            floating.forEach { $0.orderOut(nil) }
            returnFocus()
            return
        }
        if restoreGroup(), panels.allSatisfy({ $0 === embedded }) { open(blank()) }
    }

    // Alerts activate this app. Once no note is visible, step aside so the previous app gets the keyboard back.
    func returnFocus() {
        guard library?.isVisible != true, !panels.contains(where: { $0.isVisible }), NSApp.modalWindow == nil,
              NSWorkspace.shared.frontmostApplication == .current else { return }
        NSApp.hide(nil)
    }

    private func restoreGroup() -> Bool {
        NSApp.unhideWithoutActivation()
        if !started {
            do {
                let drafts = try store.load().filter { !$0.saved && $0.deleted == nil }
                started = true
                // Reopening a draft already in the library would pop its editor out.
                let openIDs = Set(panels.map { $0.note.id })
                for note in drafts.reversed() where !openIDs.contains(note.id) { open(note) }
            } catch { show(error); return false }
        }

        for panel in panels where panel !== embedded {
            if panel.settledFrame == panel.frame { panel.setFrame(placement.fit(panel.frame), display: true) }
            if !panel.isVisible { panel.reveal() }
            panel.orderFrontRegardless()
        }
        panels.last(where: { $0 !== embedded })?.makeKeyAndOrderFront(nil)
        return true
    }

    var placement: Placement {
        let screens = NSScreen.screens
        let active = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        return Placement(screens: screens.map(\.visibleFrame),
                         fallback: active?.visibleFrame ?? CGRect(x: 0, y: 0, width: 400, height: 440))
    }

    @objc func newNote() {
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        open(blank())
    }

    /// The Services menu item for selected text. The text opens as a new draft, ready for more typing.
    @objc func capture(_ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard NSApp.modalWindow == nil else { return error.pointee = "Flono is waiting for an answer." }
        let text = board.string(forType: .string) ?? ""
        guard !Note(text: text).isBlank else { return error.pointee = "There is no text to capture." }
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        list.orderOut(nil)
        var note = blank()
        note.text = text
        note.cursor = text.utf16.count
        open(note)
        // Opening alone writes nothing, and this text exists nowhere else in the app.
        _ = panels.last?.flush(save: false)
    }

    @objc func toggleLogin() {
        let login = SMAppService.mainApp
        do {
            if login.status == .enabled { return try login.unregister() }
            if login.status != .requiresApproval { try login.register() }
        } catch { if login.status != .requiresApproval { return show(error) } }
        // It was turned off in System Settings, and only System Settings can turn it back on.
        if login.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// A new note in the color after the last one used.
    func blank() -> Note {
        let last = panels.last?.note.accent ?? defaults.string(forKey: "lastAccent").flatMap(Accent.init)
        let note = Note(accent: last?.next ?? .lime)
        defaults.set(note.accent.rawValue, forKey: "lastAccent")
        return note
    }

    func open(_ note: Note, inLibrary: Bool = false) {
        if let panel = panels.first(where: { $0.note.id == note.id }) {
            if inLibrary { embed(panel) }
            else if panel === embedded { popOut() }
            else { panel.makeKeyAndOrderFront(nil) }
            return
        }
        let layout = placement
        let center = layout.fallback
        let initial = CGRect(x: center.midX - 200, y: center.midY - 220, width: 400, height: 440)
        let anchor = lastFocused?.fullFrame ?? panels.last?.fullFrame ?? previous ?? initial
        let frame = layout.place(note.frame ?? anchor, avoiding: panels.map(\.frame))
        let panel = Panel(note, store: store, frame: frame)
        panel.owner = self
        panel.syncBookmark()
        panel.apply(background, opacity: opacity)
        panel.fit = { [weak self] in self?.placement.fit($0) ?? $0 }
        panel.didFocus = { [weak self, weak panel] in
            self?.lastFocused = panel
            self?.libraryWasLast = false
        }
        panel.didDelete = { [weak self, weak panel] in self?.offerUndo($0, from: panel?.settledFrame) }
        panel.restore = { [weak self, weak panel] version in
            guard let self, let panel else { return }
            do {
                guard let note = try self.store.restore(version) else { return }
                panel.close()
                // Closing the last note can hide the app.
                NSApp.unhideWithoutActivation()
                self.open(note)
            } catch { self.show(error) }
        }
        panel.askForReminder = { [weak self, weak panel] in if let panel { self?.askForReminder(panel, $0) } }
        panel.didFile = { [weak self] in self?.list.orderOut(nil) }
        panel.knownTags = { [weak self] in (try? self?.savedNotes().flatMap(\.tags)) ?? [] }
        panel.openList = { [weak self] in self?.showList() }
        panel.openCheatSheet = { [weak self] in self?.toggleCheatSheet() }
        panel.searchCheatSheet = { [weak self] in
            guard let sheet = self?.cheatSheet, sheet.isVisible else { return false }
            sheet.find()
            return true
        }
        panel.report = { [weak self] in self?.show($0) }
        panel.didClose = { [weak self, weak panel] in
            if let panel, self?.embedded === panel {
                self?.detachEditor()
                self?.scheduleLibraryRefresh()
            }
            self?.previous = panel?.fullFrame
            self?.picker.orderOut(nil)
            if self?.lastFocused === panel { self?.lastFocused = nil }
            self?.panels.removeAll { $0 === panel }
            self?.returnFocus()
        }
        panels.append(panel)
        if inLibrary { embed(panel); return }
        panel.reveal()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(note.collapsed ? panel.header : panel.editor)
    }

    // MARK: Saved notes

    /// Saved notes, pinned and then newest first, with the latest text of any that are open.
    func savedNotes() throws -> [Note] {
        try store.load().filter { $0.saved && $0.deleted == nil }
            .map { note in panels.first { $0.note.id == note.id }?.current ?? note }
            .sorted { ($0.pinned ? 1 : 0, $0.modified) > ($1.pinned ? 1 : 0, $1.modified) }
    }

    /// Deleted notes, latest first. Those past their 30 days are erased on the way.
    private func deletedNotes() throws -> [Note] {
        let all = try store.load().filter { $0.deleted != nil }
        let due = all.filter { $0.daysLeft()! <= 0 }
        // A failure here can wait for the next look. Due notes are never shown either way.
        if !due.isEmpty { try? store.erase(due) }
        return all.filter { $0.daysLeft()! > 0 }.sorted { $0.deleted! > $1.deleted! }
    }

    @objc func showList() { present(.saved) }
    @objc func showArchived() { present(.archived) }
    @objc func showDeleted() { present(.deleted) }
    @objc func togglePull() {
        chooser.cancel()
        if list.isVisible, list.kind == .pull { list.cancel?(); return }
        // Hiding the last note can hide the app, and then nothing would show.
        NSApp.unhideWithoutActivation()
        present(.pull)
    }

    /// The note the list was opened from, which gets the keyboard back.
    private weak var listOrigin: Panel?

    private func present(_ kind: NotesList.Kind) {
        let trash = kind == .deleted
        let notes: [Note]
        // Search reads what is stored, so write the latest typing first.
        guard panels.allSatisfy({ !$0.note.saved || $0.flush() }) else { return }
        do {
            notes = switch kind {
            case .saved, .pull: try savedNotes()
            case .archived: try savedNotes().filter(\.archived)
            case .deleted: try deletedNotes()
            }
        } catch { return show(error) }
        // The cheat sheet and the reminder picker have the keyboard only for a moment, so the note is still the one in use.
        // So does a list that turns into another one.
        let origin = list.isKeyWindow ? listOrigin : panels.first { $0.isKeyWindow }
            ?? (cheatSheet.isKeyWindow || picker.isKeyWindow ? lastFocused.flatMap { $0.isVisible ? $0 : nil } : nil)
        listOrigin = origin
        let layout = placement
        let size = NotesList.fullSize(kind)
        let around = origin?.settledFrame ?? layout.fallback
        // Over the note in use, just below its title. Otherwise in the upper middle of the screen.
        let top = origin == nil ? around.maxY - around.height / 5 : around.maxY - min(76, around.height + 8)
        tint(list, background)
        list.directPaste = kind == .pull && defaults.bool(forKey: "directPaste")
        list.targetField = list.directPaste && origin == nil ? PasteTarget.focused() : nil
        list.stillCurrent = { [weak self] row in
            guard let self, row.remembered else { return true }
            let current = self.answers.lookup(self.list.filter.stringValue)?.resolve(self.store, files: self.screenshots.files)
            return current?.note.id == row.note.id && current?.answer == row.answer
        }
        list.teach = { [weak self] in self?.teach($0, row: $1, editing: $2) }
        list.offerFolder = kind == .pull && screenshots.root == nil && !defaults.bool(forKey: "skipScreenshots")
        list.folderAction = { [weak self] skip in
            if skip { self?.defaults.set(true, forKey: "skipScreenshots") }
            else { self?.chooseFolder() }
        }
        list.choose = { [weak self] in
            if let shot = $0.screenshot { self?.previewScreenshot(shot, $0.fact); return }
            guard let self, let note = trash ? self.undelete($0.note) : $0.note else { return }
            let words = self.list.words, fact = $0.fact
            let image = fact.map { $0.image.map { note.images[$0].id } } ?? picture(of: words, in: note, self.list.read)?.id
            self.bringUp(note, at: image != nil ? nil : fact.map { place(of: $0, words, in: note.text) } ?? place(of: words, in: note.text))
            if let image { self.panels.first { $0.note.id == note.id }?.jump(toImage: image) }
        }
        list.search = { [weak self] query, notes in
            guard let self else { return ([], []) }
            var result = FloatingNotes.rows(query, in: notes, self.store, self.reader, answersFirst: kind == .pull)
            if kind == .pull && !query.isEmpty {
                let external = self.screenshots.results(query, reader: self.screenshotReader)
                if ["my address", "address"].contains(AnswerLink.key(query)) {
                    let addresses = addressRows(notes)
                    let ids = Set(addresses.map { $0.note.id })
                    result.rows.removeAll { ids.contains($0.note.id) }
                    result.rows.insert(contentsOf: addresses, at: 0)
                }
                let index = result.rows.firstIndex { $0.answer == nil } ?? result.rows.count
                result.rows.insert(contentsOf: external.filter { $0.answer != nil }, at: index)
                result.rows += external.filter { $0.answer == nil }
                self.prioritize(query, rows: &result.rows)
            }
            return result
        }
        list.preview = { [weak self] in try? self?.store.image($0) }
        list.bookmarkName = { [weak self] id in self?.bookmarks.first { $0.id == id }?.name }
        list.read = { [weak self] in self?.store.words(inImage: $0) }
        list.deleteNote = { [weak self] in self?.deleteFromList($0) }
        list.erase = { [weak self] in self?.erase($0) }
        list.cancel = { [weak self, weak origin] in
            if let origin, origin.isVisible {
                self?.list.orderOut(nil)
                origin.makeKeyAndOrderFront(nil)
            } else {
                self?.list.orderOutToOtherApp()
                self?.returnFocus()
            }
        }
        list.show(notes, kind, at: layout.fit(CGRect(x: around.midX - size.width / 2, y: top - size.height,
                                               width: size.width, height: size.height)))
        if !trash {
            reader.prepare(notes.map { ($0.id, reader.page($0) { store.words(inImage: $0) }) }) { [weak self] in self?.list.searchAgain() }
        }
    }

    /// Opens beside the note in use, on whichever side has room.
    @objc func toggleCheatSheet() {
        if cheatSheet.isVisible { return cheatSheet.dismiss() }
        let layout = placement, size = cheatSheet.frame.size, screen = layout.fallback
        var frame = CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                           width: size.width, height: size.height)
        if let note = panels.first(where: { $0.isKeyWindow }) ?? lastFocused, note.isVisible {
            let right = note.settledFrame.maxX + 12
            frame.origin = CGPoint(x: right + size.width <= screen.maxX ? right : note.settledFrame.minX - 12 - size.width,
                                   y: note.settledFrame.maxY - size.height)
        }
        tint(cheatSheet, background)
        cheatSheet.done = { [weak self] in
            guard let self else { return }
            if self.libraryWasLast, let library = self.library, library.isVisible { return library.makeKeyAndOrderFront(nil) }
            let visible = self.panels.filter(\.isVisible)
            if let note = visible.first(where: { $0 === self.lastFocused }) ?? visible.last {
                note.makeKeyAndOrderFront(nil)
            } else { self.returnFocus() }
        }
        cheatSheet.show(shortcut.binding, pullShortcut.binding, captureShortcut.binding, at: layout.fit(frame))
    }

    /// Small windows need a denser background than notes do to stay readable over text.
    func tint(_ panel: FloatingPanel, _ tint: Tint) {
        panel.backdrop.color = tint.color
        panel.backdrop.opacity = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : max(opacity, 0.8)
    }

    // MARK: Deleting

    private func deleteFromList(_ id: UUID) {
        if let panel = panels.first(where: { $0.note.id == id }) {
            panel.deleteNote()
            return
        }
        do {
            guard var note = try store.savedNote(id) else { return }
            note.deleted = .now
            try store.flush(note)
            offerUndo(note, from: list.frame)
        } catch { show(error) }
    }

    private func offerUndo(_ note: Note, from frame: CGRect?) {
        if recentShot?.noteID == note.id {
            recentShot = nil
            captureToast.dismiss()
        }
        // An open list would still offer the deleted note.
        list.orderOut(nil)
        tint(toast, note.tint ?? background)
        let size = Panel.strip, old = frame ?? placement.fallback
        toast.show(at: placement.fit(CGRect(x: old.maxX - size.width, y: old.maxY - size.height,
                                            width: size.width, height: size.height))) { [weak self] in
            guard let self, let note = self.undelete(note) else { return }
            if self.panels.contains(where: { $0.isVisible }) || self.restoreGroup() { self.open(note) }
        }
    }

    /// Works from the stored note, never from the caller's copy. That could be older than
    /// what is stored, or belong to a note that has since been erased.
    private func undelete(_ note: Note) -> Note? {
        do {
            guard var value = try store.load().first(where: { $0.id == note.id }) else {
                toast.dismiss()
                return nil
            }
            if value.deleted != nil {
                value.deleted = nil
                try store.flush(value)
            }
            toast.dismiss()
            return value
        } catch { show(error); return nil }
    }

    private func erase(_ notes: [Note]) {
        guard let first = notes.first else { return }
        let name = notes.count == 1 ? "\u{201C}" + first.heading.prefix(40) + "\u{201D}" : "\(notes.count) notes"
        // Old backups go only after a new one was made.
        let limit = store.keepsOldCopies || backupFailed ? "longer than" : "up to"
        if confirm("Delete \(name) permanently?", "You can't undo this. Backups can keep a copy for \(limit) \(Note.daysKept) days.") {
            // Undo must not bring back a note that was just erased.
            toast.dismiss()
            do { try store.erase(notes) } catch { return show(error) }
        }
        // The question took the keyboard, which closed the list.
        showDeleted()
    }

    // MARK: Reminders

    private var matching: Timer?
    private(set) var nextDue: Timer?

    /// Typing writes several times a second, and once a second is enough here.
    private func remindersChanged() {
        guard matching?.isValid != true else { return }
        let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.matchReminders(); self?.readImages() }
        }
        // Also while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        matching = timer
    }

    /// Brings the alerts and the open notes in step with what is stored. If the notes cannot be read, the
    /// alerts stay as they are.
    private func matchReminders() {
        guard let store else { return }
        panels.forEach { $0.settleReminders() }
        let open = Set(panels.map(\.note.id))
        DispatchQueue.global(qos: .utility).async {
            try? store.settle(except: open)
            guard let due = try? store.due() else { return }
            let unreadable = store.unreadable
            DispatchQueue.main.async { [weak self] in
                guard let self, self.store === store else { return }
                self.alerts?.match(due, unreadable: unreadable)
                self.panels.forEach { $0.showReminders() }
                self.nextDue?.invalidate()
                guard let next = due.flatMap(\.rounds).map(\.date).filter({ $0 > .now }).min() else { return }
                // An open note says Overdue as soon as it is.
                let timer = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.matchReminders() }
                }
                RunLoop.main.add(timer, forMode: .common)
                self.nextDue = timer
            }
        }
    }

    private func askForReminder(_ panel: Panel, _ item: UUID?) {
        let note = panel.current, size = ReminderPicker.size
        // The editor may be in the library, and then the note's own window is empty and stays hidden.
        let over = panel === embedded ? library?.frame ?? panel.settledFrame : panel.settledFrame
        let back: () -> Void = { [weak panel] in panel?.editor.window?.makeKeyAndOrderFront(nil) }
        let words = item.flatMap { panel.editor.words(of: $0) }
            .map { (panel.editor.string as NSString).substring(with: $0) } ?? ""
        tint(picker, note.tint ?? background)
        picker.choose = { [weak panel] reminder in
            panel?.setReminder(reminder, for: item)
            back()
        }
        picker.finishRound = { [weak panel] in
            panel?.finishRound()
            back()
        }
        picker.fit = { [weak self] in self?.placement.fit($0) ?? $0 }
        picker.cancel = back
        picker.show(words.isEmpty ? note.heading : words, note.due.contains { $0.item == item } ? note.reminders?.first { $0.item == item } : nil,
                    items: item == nil && note.format?.items.isEmpty == false,
                    at: placement.fit(CGRect(x: over.midX - size.width / 2, y: over.maxY - 44 - size.height,
                                             width: size.width, height: size.height)))
    }

    /// Opens the note a reminder is about, at its item.
    func openReminder(_ id: UUID, item: UUID?) {
        guard NSApp.modalWindow == nil else { return }
        do {
            guard let note = try store.load().first(where: { $0.id == id && $0.deleted == nil }) else {
                if store.unreadable.contains(id.uuidString) { notice("This note could not be read") }
                return
            }
            bringUp(note)
            if let item { panels.first { $0.note.id == id }?.jump(toItem: item) }
        } catch { show(error) }
    }

    private func remindersMenu(_ due: [Due]) -> NSMenu {
        let menu = NSMenu(), now = Date.now
        if alerts?.blocked == true {
            menu.addItem(withTitle: "Notifications Are Off\u{2026}", action: #selector(openNotificationSettings), keyEquivalent: "")
                .target = self
        }
        for (name, part) in [("Overdue", due.filter { $0.date <= now }), ("Upcoming", due.filter { $0.date > now })]
        where !part.isEmpty {
            menu.addItem(.sectionHeader(title: name))
            for reminder in part.sorted(by: { $0.date < $1.date }) {
                let item = menu.addItem(withTitle: "", action: #selector(chooseReminder), keyEquivalent: "")
                item.setLabel(reminder.date, reminder.words)
                item.representedObject = reminder
                item.target = self
            }
        }
        if due.isEmpty { menu.addItem(withTitle: "None Yet", action: nil, keyEquivalent: "") }
        return menu
    }

    @objc func chooseReminder(_ sender: NSMenuItem) {
        if let due = sender.representedObject as? Due { openReminder(due.note, item: due.item) }
    }

    @objc private func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }

    // MARK: Images

    private var reading = false
    /// One that cannot be read must not be tried after every write. The next launch tries it again.
    private var tried = Set<UUID>()

    private var readAgain = false

    /// A capture can arrive while a previous batch is still being read.
    func readImages() {
        guard let store else { return }
        guard !reading else { readAgain = true; return }
        readAgain = false
        reading = true
        let tried = tried
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let new = ((try? store.unread()) ?? []).filter { !tried.contains($0) }
            for id in new {
                autoreleasepool {
                    if let bytes = try? store.image(id), let words = words(in: bytes),
                       (try? store.keep(words, readIn: id)) != nil, !words.isEmpty {
                        DispatchQueue.main.async { [weak self] in
                            if self?.store === store { self?.list.searchAgain() }
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.reading = false
                if self?.store === store { self?.tried.formUnion(new) }
                // A backup may have taken its place meanwhile.
                if let self, self.store !== store || self.readAgain { self.readImages() }
            }
        }
    }

    // MARK: Backups

    /// Checking a copy reads every image, so it stays off the main thread. Failing must not get in the way
    /// of writing. The menu says so instead.
    private func backUp() {
        guard let store else { return }
        DispatchQueue.global(qos: .utility).async {
            try? store.dropOldVersions()
            let failed = (try? store.backUp()) == nil
            DispatchQueue.main.async { [weak self] in self?.backupFailed = failed }
        }
    }

    private func backupMenu() -> NSMenu {
        let menu = NSMenu()
        if backupFailed { menu.addItem(withTitle: "Today's Backup Failed", action: nil, keyEquivalent: "") }
        for (date, url) in store.listBackups() {
            let item = menu.addItem(withTitle: date.menuLabel, action: #selector(chooseBackup), keyEquivalent: "")
            item.representedObject = url
            item.target = self
        }
        if menu.items.isEmpty { menu.addItem(withTitle: "None Yet", action: nil, keyEquivalent: "") }
        return menu
    }

    @objc func chooseBackup(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL,
              let date = store.listBackups().first(where: { $0.url == url })?.date,
              confirmRestore(date) else { return }
        // Typing that the library will not take, as when it is damaged, goes into the restored one as drafts.
        let unsaved = panels.filter { !$0.flush() }.map(\.current), old = store!, library = old.url
        do {
            let copy = try old.prepare(url)
            defer { old.clearUnfinished() }
            try old.carry(unsaved, into: copy)
            let checked = (try? old.backUp(always: true)) != nil
            // Without either copy the restore stops here, as the traded file is deleted at the end.
            if !checked { try old.setAside() }
            // Notes close only once the restored library is open. Until then everything can go back.
            try old.trade(with: copy)
            do { store = try Store(url: library) } catch {
                try old.trade(with: copy)
                throw error
            }
            list.orderOut(nil)
            toast.dismiss()
            captureToast.dismiss()
            detachEditor()
            self.library?.close()
            panels.forEach { $0.close() }
            NSApp.unhideWithoutActivation()
            // Opens the drafts of the restored library, as after a launch.
            started = false
            toggle()
            if !checked {
                show(StorageError(message: "The notes you had could not be checked. Their file is in the Backups folder."))
            }
        } catch { show(error) }
    }

    /// Opens a saved note, or raises it if it is already open, ready for typing.
    /// A search result opens at its match.
    func bringUp(_ note: Note, at match: NSRange? = nil) {
        list.orderOut(nil)
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        open(note)
        guard let panel = panels.first(where: { $0.note.id == note.id }) else { return }
        if panel.note.collapsed { panel.toggleCollapsed() }
        panel.makeFirstResponder(panel.editor)
        if let match { panel.jump(to: match) }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        chooser.cancel()
        list.orderOut(nil)
        let layout = placement
        var occupied = [CGRect]()
        for panel in panels {
            panel.finishResize()
            let adjusted = layout.place(panel.frame, avoiding: occupied)
            panel.setFrame(adjusted, display: true)
            occupied.append(adjusted)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let frame = lastFocused?.fullFrame ?? panels.last?.fullFrame { previous = frame }
        guard panels.allSatisfy({ $0.flush() }) else { return .terminateCancel }
        cleanSmokeFixture()
        guard let alerts, let store, let due = try? store.due() else { return .terminateNow }
        // A reminder set just now must reach macOS first. An unanswered permission question must not block quitting.
        // Both ways out need the main queue, so never call terminate from a block on it.
        alerts.match(due, unreadable: store.unreadable)
        var waiting = true
        let quit = { if waiting { waiting = false; sender.reply(toApplicationShouldTerminate: true) } }
        Task { await alerts.settle(); quit() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: quit)
        return .terminateLater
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
        _ = item("Open Library", #selector(showLibrary))
        _ = item("Quick Capture", #selector(quickCapture))
        let current = panels.first(where: { $0.isKeyWindow }) ?? lastFocused
        if let current, current.isVisible, panels.contains(current) {
            let save = item("Save and Exit", #selector(Panel.saveAndExit), key: "s")
            save.target = current
            item(current.note.collapsed ? "Expand Note" : "Collapse Note", #selector(Panel.toggleCollapsed), key: "m")
                .target = current
            current.filingItems().forEach(menu.addItem)
            item("Delete Note", #selector(Panel.deleteNote), key: "\u{8}").target = current
        }
        if toast.isVisible { item("Undo Delete", #selector(Toast.undoPressed)).target = toast }
        let colors = NSMenu()
        colors.addGrid(Tint.allCases, columns: 6, chosen: background, target: self, action: #selector(chooseTint),
                       swatch: \.swatch)
        menu.addItem(withTitle: "Background Tint", action: nil, keyEquivalent: "").submenu = colors
        let slider = NSSlider(value: opacity, minValue: Tint.lowestOpacity, maxValue: 1, target: self, action: #selector(changeOpacity))
        slider.frame = CGRect(x: 14, y: 2, width: 172, height: 24)
        slider.setAccessibilityLabel("Background opacity")
        let holder = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 28))
        holder.addSubview(slider)
        let levels = NSMenu()
        levels.addItem(withTitle: "", action: nil, keyEquivalent: "").view = holder
        menu.addItem(withTitle: "Background Opacity", action: nil, keyEquivalent: "").submenu = levels
        let shortcuts = NSMenu()
        for choice in Binding.forNotes {
            let entry = shortcuts.addItem(withTitle: choice.rawValue, action: #selector(chooseShortcut), keyEquivalent: "")
            entry.target = self
            entry.state = shortcut.binding == choice ? .on : .off
        }
        menu.addItem(withTitle: "Shortcut", action: nil, keyEquivalent: "").submenu = shortcuts
        let captures = NSMenu()
        for choice in Binding.forCapture {
            let entry = captures.addItem(withTitle: choice.rawValue, action: #selector(chooseCaptureShortcut), keyEquivalent: "")
            entry.target = self
            entry.state = captureShortcut.binding == choice ? .on : .off
        }
        menu.addItem(withTitle: "Capture Shortcut", action: nil, keyEquivalent: "").submenu = captures
        if captureShortcut.binding != captureChoice {
            menu.addItem(withTitle: "\(captureChoice.rawValue) is already in use. Choose another above.", action: nil, keyEquivalent: "")
        }
        menu.addItem(withTitle: "Screenshots", action: nil, keyEquivalent: "").submenu = screenshotSettings()
        item("Direct Paste in Pull", #selector(toggleDirectPaste)).state = defaults.bool(forKey: "directPaste") ? .on : .off
        let pulls = NSMenu()
        for choice in Binding.forPull {
            let entry = pulls.addItem(withTitle: choice.rawValue, action: #selector(choosePullShortcut), keyEquivalent: "")
            entry.target = self
            entry.state = pullShortcut.binding == choice ? .on : .off
        }
        menu.addItem(withTitle: "Pull Shortcut", action: nil, keyEquivalent: "").submenu = pulls
        if pullShortcut.binding != pullChoice {
            menu.addItem(withTitle: "\(pullChoice.rawValue) is already in use. Choose another above.", action: nil, keyEquivalent: "")
        }
        item("Open at Login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        if shortcut.needsPermission {
            _ = item("Double Control Needs Accessibility\u{2026}", #selector(showWelcome))
        }
        menu.addItem(.separator())
        if bookmarksUnread { menu.addItem(withTitle: "Bookmarks Could Not Be Read", action: nil, keyEquivalent: "") }
        do {
            let notes = try savedNotes(), unreadable = store.unreadable.count
            if unreadable > 0 {
                menu.addItem(withTitle: unreadable == 1 ? "1 Note Could Not Be Read" : "\(unreadable) Notes Could Not Be Read",
                             action: nil, keyEquivalent: "")
            }
            for note in notes.filter({ !$0.archived }).prefix(5) {
                item(String(note.displayHeading.prefix(40)), #selector(reopen)).representedObject = note
            }
            let due = notes.flatMap(\.due), reminders = menu.addItem(withTitle: "Reminders", action: nil, keyEquivalent: "")
            reminders.submenu = remindersMenu(due)
            let late = due.filter { $0.date <= .now }.count
            if late > 0 { reminders.badge = NSMenuItemBadge(count: late) }
        } catch {
            // An alert would stand in front of Restore Backup, which is just below.
            menu.addItem(withTitle: "Notes Could Not Be Read", action: nil, keyEquivalent: "")
        }
        _ = item("All Notes", #selector(showList), key: "k")
        _ = item("Pull from Notes", #selector(togglePull))
        _ = item("Archived", #selector(showArchived))
        _ = item("Recently Deleted", #selector(showDeleted))
        menu.addItem(withTitle: "Restore Backup", action: nil, keyEquivalent: "").submenu = backupMenu()
        menu.addItem(.separator())
        item("Cheat Sheet", #selector(toggleCheatSheet), key: "/").state = cheatSheet.isVisible ? .on : .off
        menu.addItem(withTitle: "Quit Flono", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    @objc func reopen(_ sender: NSMenuItem) {
        if let note = sender.representedObject as? Note { bringUp(note) }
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
