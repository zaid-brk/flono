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

    var isBlank: Bool { (title + text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty && ink.isEmpty }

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
    private let db: OpaquePointer

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw StorageError(message: "Cannot open the notes database.")
        }
        db = handle
        try execute("CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, document BLOB NOT NULL)")
        try execute("CREATE TABLE IF NOT EXISTS images(id TEXT PRIMARY KEY, bytes BLOB NOT NULL)")
        // Overwrite erased notes instead of leaving their text in the file.
        try execute("PRAGMA secure_delete = ON")
        // Files from earlier builds can still hold old text in unused pages. Clean them once.
        var version = 0
        try execute("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
        if version == 0, (try? execute("VACUUM")) != nil, (try? execute("PRAGMA user_version = 1")) != nil { version = 1 }
        // Notes must open even if the index cannot be built. Search then looks through the notes themselves.
        hasIndex = version > 1 || (version == 1 && (try? buildIndex()) != nil)
    }

    /// Only the store queue uses this after launch.
    private var hasIndex = false

    /// The index is written together with each note, so a damaged one would keep notes from being saved.
    /// It only repeats what the notes hold: drop it, try again, and let the next launch build a new one.
    private func saving(_ work: () throws -> Void) throws {
        do { try work() } catch let error as StorageError where hasIndex
            // Damage shows up under many codes. These say the disk or another process is at fault, not the index.
            && ![SQLITE_BUSY, SQLITE_LOCKED, SQLITE_FULL, SQLITE_IOERR, SQLITE_READONLY, SQLITE_NOMEM,
                 SQLITE_CANTOPEN, SQLITE_PERM].contains(error.code) {
            try transaction {
                for name in ["replace", "add", "remove"] { try execute("DROP TRIGGER IF EXISTS words_\(name)") }
                try execute("PRAGMA user_version = 1")
            }
            hasIndex = false
            // ponytail: SQLite cannot drop an index whose settings are unreadable, and its defensive mode, on by
            // default in macOS, forbids repairing them. Saving works without it and search reads the notes.
            // Moving the notes to a new file would get the index back if this ever happens.
            try? execute("DROP TABLE IF EXISTS words")
            try work()
        }
    }

    private func indexQuery(_ sql: String, _ text: String, row: @escaping (String) -> Void) throws {
        try queue.sync {
            guard hasIndex else { throw StorageError(message: "There is no search index.") }
            try execute(sql, text: text) { stmt in
                if let word = sqlite3_column_text(stmt, 0) { row(String(cString: word)) }
            }
        }
    }

    /// The words of saved notes. Triggers keep it in step with every write, in the same transaction, so a
    /// deleted note leaves it, a restored one returns, and a build from before the index cannot make it stale.
    /// Its rows share row numbers with the notes. VACUUM can change those, so never run it after this.
    private func buildIndex() throws {
        func words(_ row: String) -> String {
            """
            SELECT \(row)rowid, \(row)id, json_extract(CAST(\(row)document AS TEXT), '$.title'),
                json_extract(CAST(\(row)document AS TEXT), '$.text')
            """
        }
        func listed(_ row: String) -> String {
            """
            WHERE json_extract(CAST(\(row)document AS TEXT), '$.saved')
                AND json_extract(CAST(\(row)document AS TEXT), '$.deleted') IS NULL
            """
        }
        try transaction {
            try execute("DROP TABLE IF EXISTS terms")
            try execute("DROP TABLE IF EXISTS words")
            try execute("""
                CREATE VIRTUAL TABLE words USING fts5(id UNINDEXED, title, text, prefix = '1 2 3',
                    tokenize = 'unicode61 remove_diacritics 2')
                """)
            // Otherwise the words of an erased note stay in the file for a while. Needs SQLite 3.42.
            try? execute("INSERT INTO words(words, rank) VALUES ('secure-delete', 1)")
            try execute("CREATE VIRTUAL TABLE terms USING fts5vocab(words, row)")
            try execute("INSERT INTO words(rowid, id, title, text) \(words("")) FROM notes \(listed(""))")
            // Replacing a row does not run delete triggers, so the old words go before the insert.
            try execute("""
                CREATE TRIGGER words_replace BEFORE INSERT ON notes BEGIN
                    DELETE FROM words WHERE rowid = (SELECT rowid FROM notes WHERE id = new.id);
                END
                """)
            try execute("""
                CREATE TRIGGER words_add AFTER INSERT ON notes BEGIN
                    INSERT INTO words(rowid, id, title, text) \(words("new.")) \(listed("new."));
                END
                """)
            try execute("""
                CREATE TRIGGER words_remove BEFORE DELETE ON notes BEGIN
                    DELETE FROM words WHERE rowid = old.rowid;
                END
                """)
            try execute("PRAGMA user_version = 2")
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
        // A word in the title counts for more.
        try indexQuery("SELECT id FROM words WHERE words MATCH ? ORDER BY bm25(words, 0, 8, 1)", query) {
            if let id = UUID(uuidString: $0) { found.append(id) }
        }
        return found
    }

    /// Words as the index spells them.
    private static func folded(_ word: String) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Words in the notes with this inside them, the most common first.
    func terms(containing word: String) throws -> [String] {
        var found = [String]()
        try indexQuery("SELECT term FROM terms WHERE instr(term, ?) > 0 ORDER BY doc DESC LIMIT 100",
                       Self.folded(word)) { found.append($0) }
        return found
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

    deinit { sqlite3_close(db) }

    private var failure: StorageError {
        StorageError(message: String(cString: sqlite3_errmsg(db)), code: sqlite3_errcode(db))
    }

    private func execute(_ sql: String, note: Note? = nil, key: UUID? = nil, text: String? = nil, data: Data? = nil,
                         row: ((OpaquePointer) throws -> Void)? = nil) throws {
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
            var notes = [Note]()
            try execute("SELECT document FROM notes") { stmt in
                guard let bytes = sqlite3_column_blob(stmt, 0) else { throw self.failure }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
                notes.append(try JSONDecoder().decode(Note.self, from: data))
            }
            return notes.sorted { $0.modified > $1.modified }
        }
    }

    private func write(_ note: Note) throws {
        if !note.saved && note.text.isEmpty && note.title.isEmpty && note.images.isEmpty && note.ink.isEmpty {
            try remove(note)
        } else {
            try execute("INSERT OR REPLACE INTO notes VALUES (?, ?)", note: note,
                        data: JSONEncoder().encode(note))
        }
    }

    private func remove(_ note: Note) throws { try execute("DELETE FROM notes WHERE id = ?", note: note) }

    /// Permanently deletes notes, all or none.
    func erase(_ notes: [Note]) throws {
        try queue.sync {
            try saving { try transaction { for note in notes { try remove(note) } } }
        }
    }

    func flush(_ note: Note) throws { try queue.sync { try saving { try write(note) } } }
    func flush(_ notes: [Note]) throws { try queue.sync { try saving { try transaction { for note in notes { try write(note) } } } } }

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

    /// Removes images no note refers to, such as ones deleted from a note or belonging to an erased note.
    /// Run at launch only, while no undo can bring one back.
    func dropUnusedImages() throws {
        try queue.sync {
            try execute("DELETE FROM images WHERE NOT EXISTS (SELECT 1 FROM notes WHERE instr(notes.document, images.id) > 0)")
        }
    }

    func enqueue(_ note: Note, onFailure: @escaping (Error) -> Void) {
        queue.async {
            do { try self.saving { try self.write(note) } }
            catch { DispatchQueue.main.async { onFailure(error) } }
        }
    }
}
