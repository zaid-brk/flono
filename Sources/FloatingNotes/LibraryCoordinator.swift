import AppKit

extension App {
    @objc func showLibrary() {
        if library == nil {
            let window = LibraryWindow()
            library = window
            window.onSelect = { [weak self] id in self?.selectLibraryNote(id) }
            window.onNew = { [weak self] id in self?.newLibraryNote(id) }
            window.onPopOut = { [weak self] in self?.popOut() }
            window.canClose = { [weak self] in self?.leaveEditor() ?? true }
            window.didFocus = { [weak self] in self?.libraryWasLast = true }
            window.onClose = { [weak self] in self?.library = nil }
            window.onBookmarkMenu = { [weak self] id in
                guard let self else { return NSMenu() }
                return BookmarkMenus.manage(id, in: self.bookmarks, save: self.saveBookmarks)
            }
            window.onNewBookmark = { [weak self] in
                guard let self else { return }
                BookmarkMenus.create(in: self.bookmarks, parent: nil, save: self.saveBookmarks)
            }
            window.onRenameBookmark = { [weak self] id in
                guard let self else { return }
                BookmarkMenus.rename(id, in: self.bookmarks, save: self.saveBookmarks)
            }
            window.onNoteMenu = { [weak self] note in
                self?.bookmarkMenu(for: note) { self?.fileNote(note.id, under: $0) }
            }
            window.onFile = { [weak self] note, bookmark in
                guard let self, let item = self.bookmarks.first(where: { $0.id == bookmark }) else { return }
                self.fileNote(note, under: item)
            }
            window.editorShortcut = { [weak self] event in self?.embedded?.libraryKey(event) == true }
            window.find = { [weak self] query, notes in self?.searchLibrary(query, in: notes) ?? [] }
            refreshLibrary()
            // Hidden panels still belong to the floating group until explicitly selected.
            let floating = Set(panels.map { $0.note.id })
            if let first = try? savedNotes().first(where: { !$0.archived && !floating.contains($0.id) }) {
                selectLibraryNote(first.id)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        library?.makeKeyAndOrderFront(nil)
    }

    func saveBookmarks(_ items: [Bookmark]) {
        do {
            if bookmarksUnread { throw Store.bookmarksUnread }
            try store.saveBookmarks(items)
            let removed = Set(bookmarks.map(\.id)).subtracting(items.map(\.id))
            bookmarks = items
            for panel in panels where panel.note.bookmarkID.map(removed.contains) == true { panel.unfile() }
            panels.forEach { $0.syncBookmark() }
            refreshLibrary()
        } catch { show(error) }
    }

    /// The ribbon menu. An unfiled note gets its best matches on top.
    func bookmarkMenu(for note: Note, assign: @escaping (Bookmark?) -> Void) -> NSMenu {
        let likely = note.bookmarkID != nil ? [] :
            Bookmark.ranked(for: note, from: (try? store.load()) ?? [], bookmarks: bookmarks).prefix(3).map(\.bookmark)
        return BookmarkMenus.choose(note.bookmarkID, in: bookmarks, likely: likely, assign: assign, save: saveBookmarks)
    }

    func fileNote(_ id: UUID, under item: Bookmark?) {
        if let panel = panels.first(where: { $0.note.id == id }) {
            // An open note may have typing that is not written yet.
            panel.assign(item)
        } else {
            if let item, !bookmarks.contains(item) { return }
            do {
                guard var note = try store.savedNote(id) else { return }
                note.bookmarkID = item?.id
                note.accent = item?.accent ?? .lime
                note.dismissedBookmark = item == nil
                try store.flush(note)
            } catch { return show(error) }
        }
        refreshLibrary()
    }

    func scheduleLibraryRefresh() {
        guard library != nil, libraryRefresh?.isValid != true else { return }
        libraryRefresh = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLibrary() }
        }
    }

    func refreshLibrary() {
        guard let library else { return }
        do {
            var notes = try savedNotes()
            if let panel = embedded, !notes.contains(where: { $0.id == panel.note.id }) {
                notes.insert(panel.current, at: 0)
            }
            library.refresh(notes: notes, bookmarks: bookmarks, selected: embedded?.note.id)
        } catch { show(error) }
    }

    private func searchLibrary(_ query: String, in notes: [Note]) -> [Note] {
        let found = search(query, in: notes, store).notes
        // The index has neither a draft nor what was typed since the last write.
        guard let panel = embedded, !found.contains(where: { $0.id == panel.note.id }) else { return found }
        let note = panel.current
        guard !note.saved || !note.reads(like: panel.note), !matching([note], query).isEmpty else { return found }
        // Whether half a tag counts depends on the other notes.
        let live = notes.map { $0.id == note.id ? note : $0 }
        return matching(live, query).filter { $0.id == note.id } + found
    }

    private func selectLibraryNote(_ id: UUID?) {
        guard id != embedded?.note.id else { return }
        guard leaveEditor() else { return refreshLibrary() }
        do {
            if let id, let note = try store.savedNote(id) { open(note, inLibrary: true) }
            refreshLibrary()
        } catch { show(error) }
    }

    private func newLibraryNote(_ bookmark: UUID?) {
        guard leaveEditor() else { return }
        var note = Note()
        note.bookmarkID = bookmark
        note.accent = bookmarks.first(where: { $0.id == bookmark })?.accent ?? .lime
        open(note, inLibrary: true)
        refreshLibrary()
        library?.makeFirstResponder(embedded?.editor)
    }

    // A single editor owns selection, undo, images and unsaved text in both windows.
    func embed(_ panel: Panel) {
        guard let library, embedded == nil else { return }
        if panel.note.collapsed { panel.toggleCollapsed(); panel.finishResize() }
        panel.orderOut(nil)
        embedded = panel
        panel.dock(in: library.editorHost)
    }

    func detachEditor() {
        guard let panel = embedded else { return }
        embedded = nil
        panel.undock()
    }

    @discardableResult private func leaveEditor() -> Bool {
        guard let panel = embedded else { return true }
        guard panel.flush(save: true) else { return false }
        detachEditor()
        panel.close()
        return true
    }

    func popOut() {
        guard let panel = embedded else { return }
        detachEditor()
        panel.reveal()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.editor)
        refreshLibrary()
    }
}
