import Foundation
import SQLite3

struct Note: Codable, Equatable {
    var id = UUID()
    var text = ""
    var saved = false
    var frame: CGRect?
    var cursor = 0
    var modified = Date()
    var title = ""
    var accent = Accent.lime
    var bookmarkID: UUID?
    var bookmarkVersion = 1
    var dismissedBookmark = false
    var meetings = [Meeting]()
    /// This note's own background color. Without one it follows the menu bar choice.
    var tint: Tint?
    var scroll = 0.0
    var collapsed = false
    /// The size to return to when a collapsed note expands.
    var fullSize: CGSize?
    /// When the note went to Recently Deleted.
    var deleted: Date?
    var pinned = false
    /// Archived notes show up only in a search.
    var archived = false
    /// Lowercase, without the # and without spaces.
    var tags = [String]()
    /// Bold, headings and checklist items. Plain notes have none.
    var format: Format?
    var images = [Placed]()
    var ink = [Stroke]()
    /// One for the note at most, and one for each checklist item. Most notes have none.
    var reminders: [Reminder]?
    var source: CaptureSource?

    /// Reads typed tags. A comma or # starts another one, and a space inside a tag becomes a hyphen.
    static func tags(in words: String) -> [String] {
        words.lowercased().split(whereSeparator: { ",#".contains($0) })
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: "-") }
            .filter { !$0.isEmpty }
    }

    static let daysKept = 30

    /// Whole days until a deleted note is erased, counting today. Zero or less means it is due.
    func daysLeft(now: Date = .now) -> Int? {
        deleted.map { Int((Double(Self.daysKept) - now.timeIntervalSince($0) / 86400).rounded(.up)) }
    }

    /// Whether the note holds the same words, pictures and drawing. Its color or place may differ.
    func reads(like other: Note) -> Bool {
        title == other.title && text == other.text && format == other.format && images == other.images && ink == other.ink
    }

    var isBlank: Bool { meetings.isEmpty && (title + text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty && ink.isEmpty }

    /// The title, or else the first line with something on it.
    var heading: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        // Stops at the first such line. A search asks this of every note.
        guard let start = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted)?.lowerBound else { return "Untitled" }
        let end = text.rangeOfCharacter(from: .newlines, range: start..<text.endIndex)?.lowerBound ?? text.endIndex
        return text[start..<end].trimmingCharacters(in: .whitespaces)
    }
}

extension Note {
    // Notes written by earlier builds lack the newer fields.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        text = try box.decode(String.self, forKey: .text)
        saved = try box.decode(Bool.self, forKey: .saved)
        frame = try box.decodeIfPresent(CGRect.self, forKey: .frame)
        cursor = try box.decode(Int.self, forKey: .cursor)
        modified = try box.decode(Date.self, forKey: .modified)
        title = try box.decodeIfPresent(String.self, forKey: .title) ?? ""
        accent = try box.decodeIfPresent(Accent.self, forKey: .accent) ?? .lime
        // Only pre-bookmark documents should infer membership from their ribbon.
        bookmarkID = try box.decodeIfPresent(UUID.self, forKey: .bookmarkID)
        if !box.contains(.bookmarkVersion), bookmarkID == nil { bookmarkID = Bookmark.legacy(accent)?.id }
        dismissedBookmark = try box.decodeIfPresent(Bool.self, forKey: .dismissedBookmark) ?? false
        meetings = try box.decodeIfPresent([Meeting].self, forKey: .meetings) ?? []
        tint = try box.decodeIfPresent(Tint.self, forKey: .tint)
        scroll = try box.decodeIfPresent(Double.self, forKey: .scroll) ?? 0
        collapsed = try box.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        fullSize = try box.decodeIfPresent(CGSize.self, forKey: .fullSize)
        deleted = try box.decodeIfPresent(Date.self, forKey: .deleted)
        pinned = try box.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        archived = try box.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        tags = try box.decodeIfPresent([String].self, forKey: .tags) ?? []
        format = try box.decodeIfPresent(Format.self, forKey: .format)
        images = try box.decodeIfPresent([Placed].self, forKey: .images) ?? []
        ink = try box.decodeIfPresent([Stroke].self, forKey: .ink) ?? []
        reminders = try box.decodeIfPresent([Reminder].self, forKey: .reminders)
        source = try box.decodeIfPresent(CaptureSource.self, forKey: .source)
    }
}

struct StorageError: LocalizedError {
    let message: String
    var code: Int32 = 0
    var errorDescription: String? { message }
}

/// Claims a notes folder for this process. Returns false when another copy of the app already has it.
/// Two copies would both answer the shortcut and overwrite each other's drafts.
func claim(_ folder: URL) throws -> Bool {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = open(folder.appending(path: "lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard file >= 0 else { throw StorageError(message: "Cannot open the notes folder.") }
    // Stays open on success. The system releases it when the process ends, even after a crash.
    if flock(file, LOCK_EX | LOCK_NB) == 0 { return true }
    let reason = errno
    close(file)
    guard reason == EWOULDBLOCK else { throw StorageError(message: "Cannot lock the notes folder.") }
    return false
}

// Each row is independently replaceable. Only the store queue touches the connection.
final class Store {
    private let queue = DispatchQueue(label: "notes.database")
    private var db: OpaquePointer
    let url: URL

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw StorageError(message: "Cannot open the notes database.")
        }
        db = handle
        self.url = url
        try execute("CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, document BLOB NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS bookmarks(id TEXT PRIMARY KEY, document BLOB NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS audio(id TEXT NOT NULL, bytes BLOB NOT NULL)")
        try execute("CREATE INDEX IF NOT EXISTS audio_id ON audio(id)")
        try execute("CREATE TABLE IF NOT EXISTS images(id TEXT PRIMARY KEY, bytes BLOB NOT NULL)")
        // The words in each image. An image never changes, so what was read stays right for as long as it exists.
        try execute("CREATE TABLE IF NOT EXISTS seen(id TEXT PRIMARY KEY, words TEXT NOT NULL)")
        // What saved notes held before. The time a version was kept decides when it goes.
        try execute("""
            CREATE TABLE IF NOT EXISTS versions(id INTEGER PRIMARY KEY, note TEXT NOT NULL, document BLOB NOT NULL,
                kept INTEGER NOT NULL DEFAULT (unixepoch()))
            """)
        try execute("CREATE INDEX IF NOT EXISTS versions_note ON versions(note)")
        // Overwrite erased notes instead of leaving their text in the file.
        try execute("PRAGMA secure_delete = ON")
        // Files from earlier builds can still hold old text in unused pages. Clean them once.
        var version = 0
        try execute("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
        if version == 0, (try? execute("VACUUM")) != nil, (try? execute("PRAGMA user_version = 1")) != nil { version = 1 }
        // Notes must open even if the index cannot be built. Search then looks through the notes themselves.
        hasIndex = version > 3 || (version > 0 && (try? buildIndex()) != nil)
        // The triggers of an older index that cannot be replaced would make every save fail.
        if !hasIndex, version > 1 { try? transaction { try disconnectIndex() } }
    }

    /// Notes are then saved without the index, and the next launch tries to build a new one.
    private func disconnectIndex() throws {
        for name in ["replace", "add", "remove", "seen"] { try execute("DROP TRIGGER IF EXISTS words_\(name)") }
        try execute("PRAGMA user_version = 1")
    }

    /// Only the store queue uses this after launch.
    private var hasIndex = false

    /// Called on the store queue after any change to the notes.
    var didWrite: (() -> Void)?

    /// The index is written together with each note, so a damaged one would keep notes from being saved.
    /// It only repeats what the notes hold: drop it, try again, and let the next launch build a new one.
    private func saving(_ work: () throws -> Void) throws {
        // Every change to the index comes through here.
        inside = [:]
        do { try work() } catch let error as StorageError where hasIndex
            // Damage shows up under many codes. These say the disk or another process is at fault, not the index.
            && ![SQLITE_BUSY, SQLITE_LOCKED, SQLITE_FULL, SQLITE_IOERR, SQLITE_READONLY, SQLITE_NOMEM,
                 SQLITE_CANTOPEN, SQLITE_PERM].contains(error.code) {
            try transaction { try disconnectIndex() }
            hasIndex = false
            // ponytail: SQLite cannot drop an index whose settings are unreadable, and its defensive mode, on by
            // default in macOS, forbids repairing them. Saving works without it and search reads the notes.
            // Moving the notes to a new file would get the index back if this ever happens.
            try? execute("DROP TABLE IF EXISTS words")
            try work()
        }
        didWrite?()
    }

    private func indexQuery(_ sql: String, _ text: String, row: @escaping (String) -> Void) throws {
        try queue.sync { try readIndex(sql, text, row: row) }
    }

    private func readIndex(_ sql: String, _ text: String, row: @escaping (String) -> Void) throws {
        guard hasIndex else { throw StorageError(message: "There is no search index.") }
        try execute(sql, text: text) { stmt in
            if let word = sqlite3_column_text(stmt, 0) { row(String(cString: word)) }
        }
    }

    /// The words of saved notes. Triggers keep it in step with every write, in the same transaction, so a
    /// deleted note leaves it, a restored one returns, and a build from before the index cannot make it stale.
    /// Its rows share row numbers with the notes. VACUUM can change those, so never run it after this.
    /// SQLite stops at JSON it cannot read, so one such note would block the index and saves of the others.
    private func buildIndex() throws {
        func words(_ row: String) -> String {
            """
            SELECT \(row)rowid, \(row)id, json_extract(CAST(\(row)document AS TEXT), '$.title'),
                json_extract(CAST(\(row)document AS TEXT), '$.text'),
                (SELECT group_concat(seen.words, char(10)) FROM json_each(CAST(\(row)document AS TEXT), '$.images') AS image
                    JOIN seen ON seen.id = CASE WHEN image.type = 'object' THEN json_extract(image.value, '$.id') END)
            """
        }
        func listed(_ row: String) -> String {
            """
            WHERE CASE WHEN json_valid(CAST(\(row)document AS TEXT))
                THEN json_extract(CAST(\(row)document AS TEXT), '$.saved')
                    AND json_extract(CAST(\(row)document AS TEXT), '$.deleted') IS NULL END
            """
        }
        try transaction {
            try disconnectIndex()
            try execute("DROP TABLE IF EXISTS terms")
            try execute("DROP TABLE IF EXISTS words")
            try execute("""
                CREATE VIRTUAL TABLE words USING fts5(id UNINDEXED, title, text, pictures, prefix = '1 2 3',
                    tokenize = 'unicode61 remove_diacritics 2')
                """)
            // Otherwise the words of an erased note stay in the file for a while. Needs SQLite 3.42.
            try? execute("INSERT INTO words(words, rank) VALUES ('secure-delete', 1)")
            try execute("CREATE VIRTUAL TABLE terms USING fts5vocab(words, row)")
            try execute("INSERT INTO words(rowid, id, title, text, pictures) \(words("")) FROM notes \(listed(""))")
            // Replacing a row does not run delete triggers, so the old words go before the insert.
            try execute("""
                CREATE TRIGGER words_replace BEFORE INSERT ON notes BEGIN
                    DELETE FROM words WHERE rowid = (SELECT rowid FROM notes WHERE id = new.id);
                END
                """)
            try execute("""
                CREATE TRIGGER words_add AFTER INSERT ON notes BEGIN
                    INSERT INTO words(rowid, id, title, text, pictures) \(words("new.")) \(listed("new."));
                END
                """)
            try execute("""
                CREATE TRIGGER words_remove BEFORE DELETE ON notes BEGIN
                    DELETE FROM words WHERE rowid = old.rowid;
                END
                """)
            // An image is read after its note is written, so the note is indexed again then.
            try execute("""
                CREATE TRIGGER words_seen AFTER INSERT ON seen WHEN new.words <> '' BEGIN
                    DELETE FROM words WHERE rowid IN (SELECT rowid FROM notes WHERE instr(document, new.id) > 0);
                    INSERT INTO words(rowid, id, title, text, pictures) \(words("")) FROM notes \(listed(""))
                        AND instr(document, new.id) > 0;
                END
                """)
            try execute("PRAGMA user_version = 4")
        }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Saved notes with a word that starts with one choice from every group, best match first.
    func search(_ groups: [[String]]) throws -> [UUID] {
        let query = groups.map { group in
            "(" + group.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"*" }.joined(separator: " OR ") + ")"
        }.joined(separator: " AND ")
        var found = [UUID]()
        // A word in the title counts for more, and one in an image for less.
        try indexQuery("SELECT id FROM words WHERE words MATCH ? ORDER BY bm25(words, 0, 8, 1, 0.5)", query) {
            if let id = UUID(uuidString: $0) { found.append(id) }
        }
        return found
    }

    /// Words as the index spells them.
    private static func folded(_ word: String) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// What the last searches found inside words. Typing goes on with the last word, and the others stay the same.
    private var inside = [String: [String]]()

    /// Words in the notes with this inside them, the most common first.
    func terms(containing word: String) throws -> [String] {
        let word = Self.folded(word)
        return try queue.sync {
            if let known = inside[word] { return known }
            var found = [String]()
            try readIndex("SELECT term FROM terms WHERE instr(term, ?) > 0 ORDER BY doc DESC LIMIT 100", word) { found.append($0) }
            if inside.count >= 50 { inside = [:] }
            inside[word] = found
            return found
        }
    }

    /// Words in the notes that this one may be a typo of. The first letter has to be right.
    func terms(near word: String) throws -> [String] {
        let word = Self.folded(word)
        let allowed = word.count < 4 ? 0 : word.count < 8 ? 1 : 2
        guard allowed > 0, let first = word.first else { return [] }
        var found = [(typos: Int, term: String)]()
        try indexQuery("SELECT term FROM terms WHERE term >= ?1 AND term < ?1 || char(1114111) ORDER BY doc DESC",
                       String(first)) { term in
            guard abs(term.count - word.count) <= allowed else { return }
            let count = typos(word, term)
            // The word itself can be here when only notes left out by a tag have it.
            if count > 0, count <= allowed { found.append((count, term)) }
        }
        let least = found.map(\.typos).min()
        return found.filter { $0.typos == least }.prefix(5).map(\.term)
    }

    deinit { if !retired { sqlite3_close(db) } }

    private var failure: StorageError {
        StorageError(message: String(cString: sqlite3_errmsg(db)), code: sqlite3_errcode(db))
    }

    private func execute(_ sql: String, note: Note? = nil, key: UUID? = nil, text: String? = nil, data: Data? = nil,
                         row: ((OpaquePointer) throws -> Void)? = nil) throws {
        guard !retired else { throw StorageError(message: "These notes were replaced by a backup.") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure }
        defer { sqlite3_finalize(stmt) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if let first = text ?? (key ?? note?.id)?.uuidString, sqlite3_bind_text(stmt, 1, first, -1, copy) != SQLITE_OK { throw failure }
        if let data {
            let result = data.withUnsafeBytes {
                sqlite3_bind_blob64(stmt, 2, $0.baseAddress, UInt64($0.count), copy)
            }
            guard result == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try row?(stmt)
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }

    func load() throws -> [Note] {
        try queue.sync {
            skipped = []
            return try notes().sorted { $0.modified > $1.modified }
        }
    }

    /// Every reminder that counts. Only notes with one are decoded, as this runs after each change.
    func due() throws -> [Due] {
        try queue.sync {
            try notes("WHERE instr(document, CAST('\"reminders\":' AS BLOB)) > 0").flatMap(\.due)
        }
    }

    /// Brings repeating reminders up to now in notes that are not open. An open note does this itself.
    func settle(except open: Set<UUID>) throws {
        try queue.sync {
            for old in try notes("WHERE instr(document, CAST('\"repeats\":' AS BLOB)) > 0")
            where !open.contains(old.id) {
                var note = old
                note.settle()
                if note != old { try saving { try write(note) } }
            }
        }
    }

    private func write(_ note: Note) throws {
        let old = try? notes("WHERE id = ?", note.id).first
        // Read-only, so that saving does not take this for a damaged index.
        guard !skipped.contains(note.id.uuidString) else {
            throw StorageError(message: "The saved copy of this note could not be read, so nothing was saved over it.",
                               code: SQLITE_READONLY)
        }
        if !note.saved && note.text.isEmpty && note.title.isEmpty && note.images.isEmpty && note.ink.isEmpty && note.meetings.isEmpty {
            // Drafts have no versions, so damage there must not keep one from closing.
            try execute("DELETE FROM notes WHERE id = ?", note: note)
        } else {
            // Damage to the history must not stop new typing from being saved.
            if let old { try? keep(old, before: note) }
            try execute("INSERT OR REPLACE INTO notes VALUES (?, ?)", note: note,
                        data: JSONEncoder().encode(note))
        }
    }

    private func remove(_ note: Note) throws {
        for recording in note.meetings { try execute("DELETE FROM audio WHERE id = ?", key: recording.id) }
        try execute("DELETE FROM versions WHERE note = ?", note: note)
        try execute("DELETE FROM notes WHERE id = ?", note: note)
    }

    // MARK: Earlier versions

    /// Leaves out notes that cannot be decoded and remembers them. They stay in the file as they are.
    private func notes(_ filter: String = "", _ id: UUID? = nil) throws -> [Note] {
        var notes = [Note]()
        try execute("SELECT document, id FROM notes " + filter, key: id) { stmt in
            let bytes = sqlite3_column_blob(stmt, 0)
            // An empty document has no bytes either.
            if bytes == nil, sqlite3_errcode(self.db) == SQLITE_NOMEM { throw self.failure }
            let data = bytes.map { Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, 0))) } ?? Data()
            if let note = try? JSONDecoder().decode(Note.self, from: data) { notes.append(note) }
            else { self.skipped.insert(sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "") }
        }
        return notes
    }

    /// Only the store queue uses this.
    private var skipped = Set<String>()

    /// The IDs of notes that could not be decoded, complete after a load.
    var unreadable: Set<String> { queue.sync { skipped } }

    /// What was kept of a note, latest first. Leaves out versions that cannot be read.
    private func history(_ id: UUID, latest: Bool = false) throws -> [Note] {
        var found = [Note]()
        try execute("SELECT document FROM versions WHERE note = ? ORDER BY id DESC" + (latest ? " LIMIT 1" : ""), key: id) { stmt in
            guard let bytes = sqlite3_column_blob(stmt, 0) else { return }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            if let note = try? JSONDecoder().decode(Note.self, from: data) { found.append(note) }
        }
        return found
    }

    /// Typing again after a minute's pause starts a new version, and so do ten minutes without one.
    private func keep(_ old: Note, before note: Note) throws {
        guard old.saved, !old.reads(like: note) else { return }
        let last = try history(note.id, latest: true).first
        guard note.modified.timeIntervalSince(old.modified) >= 60
            || last.map({ note.modified.timeIntervalSince($0.modified) >= 600 }) ?? true else { return }
        try keep(old, unlessIn: last.map { [$0] } ?? [])
    }

    private func keep(_ note: Note, unlessIn known: [Note]) throws {
        guard !note.isBlank, !known.contains(where: note.reads) else { return }
        try execute("INSERT INTO versions(note, document) VALUES (?, ?)", note: note, data: JSONEncoder().encode(note))
    }

    /// What the note held before, newest first. Each has the date it was last edited.
    func versions(of id: UUID) throws -> [Note] {
        try queue.sync { try history(id).sorted { $0.modified > $1.modified } }
    }

    /// Puts an old version back as a new edit. What the note holds now becomes a version itself.
    func restore(_ version: Note) throws -> Note? {
        try queue.sync {
            guard var note = try notes("WHERE id = ?", version.id).first else { return nil }
            try saving {
                try keep(note, unlessIn: history(note.id))
                (note.title, note.text, note.format) = (version.title, version.text, version.format)
                (note.images, note.ink, note.cursor, note.scroll) = (version.images, version.ink, version.cursor, version.scroll)
                for index in note.meetings.indices {
                    let id = note.meetings[index].id
                    note.meetings[index].marks = version.meetings.first { $0.id == id }?.marks ?? []
                }
                note.modified = .now
                try execute("INSERT OR REPLACE INTO notes VALUES (?, ?)", note: note, data: JSONEncoder().encode(note))
            }
            return note
        }
    }

    func dropOldVersions() throws {
        try queue.sync { try execute("DELETE FROM versions WHERE kept < unixepoch() - \(Note.daysKept) * 86400") }
    }

    // MARK: Backups

    var backups: URL { url.deletingLastPathComponent().appending(path: "Backups") }

    private static let asideName = "Set Aside "
    private static let stamp: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return format
    }()

    /// Backups by date, newest first.
    func listBackups() -> [(date: Date, url: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "sqlite" }
            .compactMap { file in
                let name = file.deletingPathExtension().lastPathComponent
                // Exactly the names given below. Any other file here is not ours to delete.
                guard let date = Self.stamp.date(from: name), Self.stamp.string(from: date) == name else { return nil }
                return (date, file)
            }
            .sorted { $0.date > $1.date }
    }

    /// Copies the whole library, once a day unless asked for now. The copy gets its name only after it was
    /// opened and checked, and only then do backups older than 30 days go. They stay while a note or the bookmarks
    /// cannot be read, as an old one may be the last to have them whole.
    func backUp(always: Bool = false, now: Date = .now) throws {
        try backupQueue.sync { try copyLibrary(always, now) }
    }

    /// Whether a copy may stay longer than 30 days: see `backUp`, and a copy that was set aside always stays.
    var keepsOldCopies: Bool {
        if !unreadable.isEmpty || (try? bookmarks()) == nil { return true }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []
        return files.contains { $0.hasPrefix(Self.asideName) }
    }

    /// One at a time, as they share the name of the unfinished copy.
    private let backupQueue = DispatchQueue(label: "notes.backup")

    private func copyLibrary(_ always: Bool, _ now: Date) throws {
        if !always, listBackups().contains(where: { Calendar.current.isDate($0.date, inSameDayAs: now) }) { return }
        let files = FileManager.default
        try files.createDirectory(at: backups, withIntermediateDirectories: true)
        let part = backups.appending(path: "unfinished")
        clear(part)
        // No write can run meanwhile, and nothing else opens this file, so a plain copy is consistent.
        // On the Mac's own disk the copy shares its storage with the original until either changes.
        try queue.sync { try files.copyItem(at: url, to: part) }
        let unreadable: Int
        do {
            unreadable = try Store(url: part).check()
            try files.moveItem(at: part, to: backups.appending(path: Self.stamp.string(from: now) + ".sqlite"))
        } catch {
            clear(part)
            throw error
        }
        guard unreadable == 0 else { return }
        for old in listBackups() where now.timeIntervalSince(old.date) > Double(Note.daysKept) * 86400 {
            try? files.removeItem(at: old.url)
        }
    }

    private func clear(_ file: URL) {
        for end in ["", "-journal"] { try? FileManager.default.removeItem(atPath: file.path + end) }
    }

    private var restoring: URL { url.deletingLastPathComponent().appending(path: "restoring.sqlite") }

    /// Takes away copies left when the app was killed halfway. Erased notes must not live on in them.
    func clearUnfinished() {
        clear(backups.appending(path: "unfinished"))
        clear(restoring)
    }

    /// Adds notes the library would not take to a copy made by `prepare`, as drafts with their pictures.
    /// A note the copy already holds as it is needs no second one.
    func carry(_ unsaved: [Note], into copy: URL) throws {
        let other = try Store(url: copy), there = try other.load()
        for var note in unsaved where !note.isBlank {
            if there.contains(where: { $0.id == note.id && $0.deleted == nil && $0.reads(like: note) && $0.meetings == note.meetings }) { continue }
            for picture in note.images where try other.image(picture.id) == nil {
                // One that cannot be read shows as missing, as it would here.
                if let bytes = try? image(picture.id) { try other.saveImage(bytes, as: picture.id) }
            }
            for index in note.meetings.indices {
                let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: temp) }
                try exportAudio(note.meetings[index].id, to: temp)
                note.meetings[index].id = UUID()
                try other.importAudio(note.meetings[index].id, from: temp)
            }
            note.id = UUID()
            note.saved = false
            try other.flush(note)
        }
    }

    /// Set while another file has this store's place. The file is closed then, as SQLite cannot use one that moved.
    private var retired = false

    private func reopen() throws {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw StorageError(message: "Cannot open the notes database.")
        }
        db = handle
        retired = false
        try execute("PRAGMA secure_delete = ON")
    }

    /// The library and a copy from `prepare` trade places in one step. Doing it again undoes it.
    func trade(with copy: URL) throws {
        // A failed write, as on a full disk, can leave a journal. It belongs to the file it was written for.
        let mine = url.path + "-journal", other = copy.path + "-journal", between = mine + ".part"
        try queue.sync {
            let wasOpen = !retired
            if wasOpen { sqlite3_close(db) }
            retired = true
            var moved = [(String, String)]()
            do {
                for (from, to) in [(mine, between), (other, mine), (between, other)] {
                    if rename(from, to) == 0 { moved.append((from, to)) } else if errno != ENOENT { throw Self.notInPlace(errno) }
                }
                guard renamex_np(copy.path, url.path, UInt32(RENAME_SWAP)) == 0 else { throw Self.notInPlace(errno) }
            } catch {
                for (from, to) in moved.reversed() { _ = rename(to, from) }
                if wasOpen { try reopen() }
                throw error
            }
            if !wasOpen { try reopen() }
        }
    }

    private static func notInPlace(_ reason: Int32) -> StorageError {
        StorageError(message: "The backup could not be put in place. \(String(cString: strerror(reason))).")
    }

    /// Keeps the library as it is when it cannot be backed up in the usual way. Nothing deletes this copy.
    func setAside(now: Date = .now) throws {
        let files = FileManager.default
        try files.createDirectory(at: backups, withIntermediateDirectories: true)
        let file = backups.appending(path: Self.asideName + Self.stamp.string(from: now) + ".sqlite")
        try queue.sync {
            try files.copyItem(at: url, to: file)
            let journal = url.path + "-journal"
            if files.fileExists(atPath: journal) { try files.copyItem(atPath: journal, toPath: file.path + "-journal") }
        }
    }

    /// Reads everything once. The search index is left out, since it can be built again.
    /// Notes or bookmarks that cannot be decoded are no damage to the file, so they are only counted.
    @discardableResult func check() throws -> Int {
        _ = try load()
        var lost = 0
        do { _ = try bookmarks() } catch is DecodingError { lost = 1 }
        try queue.sync {
            for table in ["notes", "images", "versions", "bookmarks", "audio"] {
                var result = ""
                try execute("PRAGMA integrity_check(\(table))") { stmt in
                    if let line = sqlite3_column_text(stmt, 0) { result += String(cString: line) }
                }
                guard result == "ok" else { throw StorageError(message: "The notes file is damaged.") }
            }
        }
        return unreadable.count + lost
    }

    /// A checked copy of a backup next to the library, ready to take its place.
    func prepare(_ backup: URL) throws -> URL {
        let copy = restoring
        clear(copy)
        do {
            try FileManager.default.copyItem(at: backup, to: copy)
            try Store(url: copy).check()
        } catch {
            clear(copy)
            throw StorageError(message: "This backup cannot be read. Your notes have not changed.")
        }
        return copy
    }

    /// Permanently deletes notes, all or none.
    func erase(_ notes: [Note]) throws {
        try queue.sync {
            try saving { try transaction { for note in notes { try remove(note) } } }
        }
    }

    func flush(_ note: Note) throws { try queue.sync { try saving { try write(note) } } }
    func flush(_ notes: [Note]) throws { try queue.sync { try saving { try transaction { for note in notes { try write(note) } } } } }

    func savedNote(_ id: UUID) throws -> Note? {
        try queue.sync {
            try notes("WHERE id = ?", id).first { $0.saved && $0.deleted == nil }
        }
    }

    /// A failed capture must leave neither a note nor an unattached screenshot.
    func saveCapture(_ note: Note, png: Data?, movingFrom previous: Note? = nil, discardEmpty: Bool = false) throws {
        try queue.sync {
            try saving {
                try transaction {
                    if let previous {
                        if discardEmpty && previous.isBlank { try remove(previous) }
                        else { try write(previous) }
                    }
                    if let png, let image = note.images.last {
                        try execute("INSERT INTO images VALUES (?, ?)", key: image.id, data: png)
                    }
                    try write(note)
                }
            }
        }
    }

    /// Images are written before any note refers to them, and never change.
    func saveImage(_ bytes: Data, as id: UUID) throws {
        try queue.sync { try execute("INSERT OR REPLACE INTO images VALUES (?, ?)", key: id, data: bytes) }
    }

    func image(_ id: UUID) throws -> Data? {
        try queue.sync {
            var found: Data?
            try execute("SELECT bytes FROM images WHERE id = ?", key: id) { stmt in
                guard let bytes = sqlite3_column_blob(stmt, 0) else { return }
                found = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            }
            return found
        }
    }

    /// Images whose words have not been read yet.
    func unread() throws -> [UUID] {
        try queue.sync {
            var found = [UUID]()
            try execute("SELECT id FROM images WHERE id NOT IN (SELECT id FROM seen)") { stmt in
                if let id = sqlite3_column_text(stmt, 0).flatMap({ UUID(uuidString: String(cString: $0)) }) { found.append(id) }
            }
            return found
        }
    }

    /// Keeps the words of an image, also when there are none, so that it is read only once.
    func keep(_ words: String, readIn image: UUID) throws {
        try queue.sync {
            try saving { try execute("INSERT OR IGNORE INTO seen VALUES ('\(image.uuidString)', ?)", text: words) }
        }
    }

    func words(inImage id: UUID) -> String? {
        queue.sync {
            var found: String?
            try? execute("SELECT words FROM seen WHERE id = ?", key: id) { stmt in
                found = sqlite3_column_text(stmt, 0).map { String(cString: $0) }
            }
            return found
        }
    }

    /// Removes images no note refers to, such as ones deleted from a note or belonging to an erased note.
    /// Run at launch only, while no undo can bring one back.
    func dropUnusedImages() throws {
        try queue.sync {
            // An unreadable note may have lost the IDs of its images, so nothing goes while there is one.
            skipped = []
            _ = try notes()
            guard skipped.isEmpty else { return }
            try execute("""
                DELETE FROM images WHERE NOT EXISTS (SELECT 1 FROM notes WHERE instr(notes.document, images.id) > 0)
                    AND NOT EXISTS (SELECT 1 FROM versions WHERE instr(versions.document, images.id) > 0)
                """)
            try execute("DELETE FROM seen WHERE id NOT IN (SELECT id FROM images)")
        }
    }

    func enqueue(_ note: Note, onFailure: @escaping (Error) -> Void) {
        queue.async {
            do { try self.saving { try self.write(note) } }
            catch { DispatchQueue.main.async { onFailure(error) } }
        }
    }
}

extension Store {
    static let bookmarksUnread = StorageError(message: "Your bookmarks could not be read, so they were left as they are.")

    /// The saved list, or nil when none was saved yet. Throws a DecodingError when there is one this build cannot read.
    private func savedBookmarks() throws -> [Bookmark]? {
        var result: [Bookmark]?
        try execute("SELECT document FROM bookmarks WHERE id = 'library'") { stmt in
            // An empty value has no bytes to point at.
            let data = sqlite3_column_blob(stmt, 0).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, 0))) }
            result = try JSONDecoder().decode([Bookmark].self, from: data ?? Data())
        }
        return result
    }

    func bookmarks() throws -> [Bookmark] {
        try queue.sync {
            if let result = try savedBookmarks() { return result }
            let used = Set(try notes().compactMap(\.bookmarkID))
            return Accent.allCases.compactMap(Bookmark.legacy).filter { used.contains($0.id) }
        }
    }

    func saveBookmarks(_ values: [Bookmark]) throws {
        try queue.sync {
            let old: [Bookmark]
            do { old = try savedBookmarks() ?? Accent.allCases.compactMap(Bookmark.legacy) }
            catch is DecodingError { throw Self.bookmarksUnread }
            let removed = Set(old.map(\.id)).subtracting(values.map(\.id))
            try saving {
                try transaction {
                    try execute("INSERT OR REPLACE INTO bookmarks VALUES (?, ?)", text: "library", data: JSONEncoder().encode(values))
                    for var note in try notes() {
                        if let id = note.bookmarkID, removed.contains(id) {
                            // Its bookmark is being deleted. The note stays.
                            note.bookmarkID = nil
                            note.accent = .lime
                        } else {
                            guard let item = values.first(where: { $0.id == note.bookmarkID }), item.accent != note.accent else { continue }
                            note.accent = item.accent
                        }
                        try write(note)
                    }
                }
            }
        }
    }

    // Bounded chunks keep hour-long meetings off the heap. Backup and restore include audio.
    func importAudio(_ id: UUID, from file: URL) throws {
        try queue.sync {
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            try transaction {
                try execute("DELETE FROM audio WHERE id = ?", key: id)
                var any = false
                while let data = try input.read(upToCount: 1_048_576), !data.isEmpty {
                    try execute("INSERT INTO audio VALUES (?, ?)", key: id, data: data)
                    any = true
                }
                if !any { throw StorageError(message: "No audio was recorded.") }
            }
        }
    }

    func exportAudio(_ id: UUID, to file: URL) throws {
        try queue.sync {
            try Data().write(to: file, options: .withoutOverwriting)
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            try execute("SELECT bytes FROM audio WHERE id = ? ORDER BY rowid", key: id) { stmt in
                guard let bytes = sqlite3_column_blob(stmt, 0) else { throw self.failure }
                try output.write(contentsOf: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0))))
            }
            if try output.offset() == 0 { throw StorageError(message: "Recording unavailable.") }
        }
    }
}
