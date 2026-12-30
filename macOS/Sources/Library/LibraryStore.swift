import Foundation

/// A folder or disk the user added, with its index.
struct SoundDatabase: Identifiable, Hashable, Sendable {
    let id: Int64
    var name: String
    let root: String
    /// nil until a first scan has gone all the way through.
    var indexed: Date?
    var fileCount: Int
    /// Whether its folder was there when the list was read: kept with the value, so that a disk that comes or goes changes the database and the sidebar shows it.
    var isConnected: Bool
    var transcription = TranscriptionStage.none
    /// Those that a scan passes.
    var excluded = ExcludedFolders()

    /// Whether its folder is there now.
    var isReachable: Bool { FileManager.default.fileExists(atPath: root) }
}

struct SoundFolder: Identifiable, Hashable, Sendable {
    let id: Int64
    let databaseID: Int64
    let name: String
    /// Relative to the database's root, without a leading slash.
    let path: String
    let hasChildren: Bool
}

struct SoundFile: Identifiable, Equatable, Sendable {
    enum PeaksState: Int64, Sendable { case pending, ready, failed }

    let id: Int64
    let databaseID: Int64
    let name: String
    let path: String
    let duration: Double
    let channels: Int
    let sampleRate: Double
    let bitDepth: Int
    /// The one written in Soundiver, or else the file's own.
    let description: String
    let fileDescription: String
    let isMarked: Bool
    let categoryID: Int64?
    /// The sound library its metadata names, or "".
    let library: String
    /// Of its file on disk, as scanned. nil and 0: not known.
    let size: Int64
    let modified: Date?
    /// What only its file says, for the columns of the list (`FileDetails`). nil: not read yet.
    let details: [MetadataField: String]?
    let peaksState: PeaksState
    let thumbnail: Thumbnail?

    init(id: Int64, databaseID: Int64, name: String, path: String, duration: Double, channels: Int, sampleRate: Double,
         bitDepth: Int, description: String, fileDescription: String, isMarked: Bool, categoryID: Int64? = nil, library: String = "",
         size: Int64 = 0, modified: Date? = nil, details: [MetadataField: String]? = nil, peaksState: PeaksState, thumbnail: Thumbnail?) {
        self.id = id
        self.databaseID = databaseID
        self.name = name
        self.path = path
        self.duration = duration
        self.channels = channels
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.description = description
        self.fileDescription = fileDescription
        self.isMarked = isMarked
        self.categoryID = categoryID
        self.library = library
        self.size = size
        self.modified = modified
        self.details = details
        self.peaksState = peaksState
        self.thumbnail = thumbnail
    }

    var url: URL { URL(filePath: path) }
    var hasCustomDescription: Bool { description != fileDescription }
}

enum LibraryScope: Hashable, Sendable {
    case all
    case database(Int64)
    case folder(database: Int64, path: String)
    /// A category, in every database (nil) or in one.
    case localCategory(Int64, database: Int64? = nil)
    /// The local files without a category, in every database (nil) or in one.
    case uncategorized(database: Int64? = nil)

    /// Whether the files in it change with their categories.
    var dependsOnCategories: Bool {
        switch self {
        case .localCategory, .uncategorized: true
        default: false
        }
    }

    /// The database whose categories the sidebar shows, or nil for all of them.
    var categoryDatabase: Int64? {
        switch self {
        case .database(let id), .folder(let id, _): id
        case .localCategory(_, let database), .uncategorized(let database): database
        default: nil
        }
    }

    /// Where the panel's libraries are counted: the whole database of a folder, every database under "Local sounds".
    var libraryPlace: LibraryScope {
        switch self {
        case .folder(let id, _): .database(id)
        default: self
        }
    }
}

/// The orders of the file list. All but `marked` have the name of their column (`FileColumn`).
enum FileSort: String, CaseIterable, Sendable {
    case marked, name, duration, channels, sampleRate, description
    case category, database, manufacturer, library, folder, path, bitDepth, bitRate, fileSize, modified
    case timecode, frameRate, scene, take, tape, circled, project, trackNames, notes, originator, originatorReference, originationDate
    case title, keywords, ucsCategory, catID, designer, publisher, microphone, location, artist, genre, year, copyright, comment, software
    case fileType, encoding, loudness, created, chunks

    /// Whether it's by what only the files say.
    var isInFile: Bool { FileColumn(rawValue: rawValue)?.isInFile == true }

    /// Of a row of `files`. NULL, always last, for the files that have nothing there.
    fileprivate var sql: String {
        let folder = "(SELECT path FROM folders WHERE id = files.folder_id)"
        // Up to the first "/" of what comes before it, or all of it.
        func first(_ path: String) -> String { "substr(\(path), 1, instr(\(path) || '/', '/') - 1)" }
        let detail = "(SELECT json_extract(data, '$.\(rawValue)') FROM details WHERE file_id = files.id)"
        return switch self {
        case .marked: "marked"
        case .name: "name COLLATE NOCASE"
        case .duration: "duration"
        case .channels: "channels"
        case .sampleRate: "sample_rate"
        case .description: "COALESCE(custom_description, description) COLLATE NOCASE"
        case .category: "(SELECT name FROM categories WHERE id = files.category_id) COLLATE NOCASE"
        case .database: "(SELECT name FROM databases WHERE id = files.database_id) COLLATE NOCASE"
        case .manufacturer: "NULLIF(\(first(folder)), '') COLLATE NOCASE"
        // As `MetadataText`: the second folder, or else the one that the metadata name.
        case .library: "(SELECT NULLIF(CASE WHEN instr(path, '/') > 0 THEN \(first("substr(path, instr(path, '/') + 1)")) ELSE files.library END, '') FROM folders WHERE id = files.folder_id) COLLATE NOCASE"
        case .folder: "\(folder) COLLATE NOCASE"
        case .path: "(SELECT d.root || '/' || p.path FROM folders p JOIN databases d ON d.id = p.database_id WHERE p.id = files.folder_id) COLLATE NOCASE"
        case .bitDepth: "bit_depth"
        case .bitRate: "CASE WHEN duration > 0 THEN size / duration END"
        case .fileSize: "size"
        case .modified: "modified"
        // What starts with a number: "23.976 fps", "-23.1 LUFS", "2".
        case .frameRate, .take, .year, .loudness, .created: "CAST(\(detail) AS REAL)"
        case .timecode, .scene, .tape, .circled, .project, .trackNames, .notes, .originator, .originatorReference, .originationDate, .title, .keywords, .ucsCategory, .catID, .designer,
             .publisher, .microphone, .location, .artist, .genre, .copyright, .comment, .software, .fileType, .encoding, .chunks: "\(detail) COLLATE NOCASE"
        }
    }
}

/// The index of every database, in one SQLite file.
final class LibraryStore: Sendable {
    private let writer: SQLite
    private let searcher: SQLite
    private let reader: SQLite

    let location: URL

    /// `-libraryPath`, for the tests and to try something aside.
    static var customLocation: URL? { UserDefaults.standard.string(forKey: "libraryPath").map { URL(filePath: $0) } }
    static var defaultLocation: URL { customLocation ?? LibraryLocation().file }
    /// Where the rest is kept (presets, list of the effects), wherever the user puts the library itself.
    static var companionsFolder: URL { customLocation?.deletingLastPathComponent() ?? AppIdentity.supportFolder }

    init(location: URL = LibraryStore.defaultLocation) throws {
        self.location = location
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = location.path(percentEncoded: false)
        writer = try SQLite(path: path)
        try writer.script("""
            CREATE TABLE IF NOT EXISTS databases(
                id INTEGER PRIMARY KEY, name TEXT NOT NULL, root TEXT NOT NULL UNIQUE, indexed REAL);
            CREATE TABLE IF NOT EXISTS folders(
                id INTEGER PRIMARY KEY, database_id INTEGER NOT NULL REFERENCES databases(id) ON DELETE CASCADE,
                parent_id INTEGER REFERENCES folders(id) ON DELETE CASCADE, name TEXT NOT NULL, path TEXT NOT NULL,
                UNIQUE(database_id, path));
            CREATE INDEX IF NOT EXISTS folders_parent ON folders(parent_id);
            CREATE TABLE IF NOT EXISTS files(
                id INTEGER PRIMARY KEY, database_id INTEGER NOT NULL REFERENCES databases(id) ON DELETE CASCADE,
                folder_id INTEGER NOT NULL REFERENCES folders(id) ON DELETE CASCADE, name TEXT NOT NULL,
                size INTEGER NOT NULL, modified REAL NOT NULL, duration REAL NOT NULL, channels INTEGER NOT NULL,
                sample_rate REAL NOT NULL, bit_depth INTEGER NOT NULL, description TEXT NOT NULL,
                peaks_state INTEGER NOT NULL DEFAULT 0, UNIQUE(folder_id, name));
            CREATE TABLE IF NOT EXISTS excluded_folders(
                database_id INTEGER NOT NULL REFERENCES databases(id) ON DELETE CASCADE, path TEXT NOT NULL, PRIMARY KEY(database_id, path));
            CREATE INDEX IF NOT EXISTS files_database ON files(database_id);
            CREATE INDEX IF NOT EXISTS files_name ON files(name COLLATE NOCASE);
            CREATE INDEX IF NOT EXISTS files_pending ON files(database_id) WHERE peaks_state = 0;
            CREATE TABLE IF NOT EXISTS peaks(
                file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, data BLOB NOT NULL);
            CREATE VIRTUAL TABLE IF NOT EXISTS files_search USING fts5(
                words, content='', contentless_delete=1, tokenize="unicode61 remove_diacritics 2", prefix='2 3');
            """)
        try Self.migrate(writer)
        searcher = try SQLite(path: path)
        reader = try SQLite(path: path)
        // Gone with this connection, which is the one that `files` reads.
        try reader.script("CREATE TEMP TABLE session_peaks(file_id INTEGER PRIMARY KEY, size INTEGER NOT NULL, modified REAL NOT NULL, data BLOB NOT NULL)")
    }

    private static func migrate(_ writer: SQLite) throws {
        let version = try writer.query("PRAGMA user_version", [], { $0.int(0) })[0]
        // Version 1 stopped taking the technical fields of field recorders for a description: those files are read again.
        if version < 1 {
            try writer.transaction {
                try writer.script("""
                    UPDATE files SET modified = -1 WHERE description LIKE '%=%';
                    UPDATE databases SET indexed = NULL WHERE id IN (SELECT database_id FROM files WHERE modified = -1);
                    PRAGMA user_version = 1;
                    """)
            }
        }
        // Version 2 added what the user writes in the list.
        if version < 2 {
            try writer.transaction {
                try writer.script("""
                    ALTER TABLE files ADD COLUMN marked INTEGER NOT NULL DEFAULT 0;
                    ALTER TABLE files ADD COLUMN custom_description TEXT;
                    PRAGMA user_version = 2;
                    """)
            }
        }
        // Version 3 added user-defined local categories stored only in Soundiver.
        if version < 3 {
            try writer.transaction {
                try writer.script("""
                    CREATE TABLE IF NOT EXISTS categories(
                        id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE COLLATE NOCASE);
                    """)
                let columns = try writer.query("PRAGMA table_info(files)", []) { $0.text(1) }
                if !columns.contains("category_id") {
                    try writer.script("ALTER TABLE files ADD COLUMN category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL;")
                }
                try writer.script("""
                    CREATE INDEX IF NOT EXISTS files_category ON files(category_id);
                    PRAGMA user_version = 3;
                    """)
            }
        }
        // Version 4 tells the categories given automatically (1) from the user's choices (2), "None" included.
        if version < 4 {
            try writer.transaction {
                try writer.script("""
                    ALTER TABLE files ADD COLUMN category_source INTEGER NOT NULL DEFAULT 0;
                    UPDATE files SET category_source = 2 WHERE category_id IS NOT NULL;
                    ALTER TABLE categories ADD COLUMN built_in TEXT;
                    PRAGMA user_version = 4;
                    """)
            }
        }
        // Version 5 keeps the language a file is transcribed in, when it isn't the default one.
        if version < 5 {
            try writer.transaction {
                let columns = try writer.query("PRAGMA table_info(files)", []) { $0.text(1) }
                if !columns.contains("transcript_language") {
                    try writer.script("ALTER TABLE files ADD COLUMN transcript_language TEXT;")
                }
                try writer.script("PRAGMA user_version = 5;")
            }
        }
        // Version 7 keeps what each sound sounds like (`SoundFeatures`), for Universe. Measured again when the file
        // changes, or when `SoundFeatures.version` does. An empty one: nothing to hear, or unreadable.
        if version < 7 {
            try writer.script("""
                CREATE TABLE IF NOT EXISTS features(
                    file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, version INTEGER NOT NULL,
                    size INTEGER NOT NULL, modified REAL NOT NULL, data BLOB NOT NULL);
                PRAGMA user_version = 7;
                """)
        }
        // Version 8 no longer has transcripts (versions 5 to 7): they only last while the app is open (`TranscriptCache`).
        if version < 8 {
            try writer.script("DROP TABLE IF EXISTS transcripts; PRAGMA user_version = 8;")
        }
        // Version 9 keeps the words of the databases transcribed as a whole (`DatabaseTranscription`). `transcribed` has the files done, with
        // or without words, as they were then: they're transcribed again when they change. `transcripts` has the channels with words.
        if version < 9 {
            try writer.transaction {
                let columns = try writer.query("PRAGMA table_info(databases)", []) { $0.text(1) }
                if !columns.contains("transcription") {
                    try writer.script("ALTER TABLE databases ADD COLUMN transcription INTEGER NOT NULL DEFAULT 0;")
                }
                try writer.script("""
                    DROP TABLE IF EXISTS transcripts;
                    DROP TABLE IF EXISTS transcribed;
                    DROP TABLE IF EXISTS transcripts_search;
                    CREATE TABLE transcribed(
                        file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, language TEXT NOT NULL,
                        size INTEGER NOT NULL, modified REAL NOT NULL);
                    CREATE TABLE transcripts(
                        id INTEGER PRIMARY KEY, file_id INTEGER NOT NULL REFERENCES transcribed(file_id) ON DELETE CASCADE,
                        channel INTEGER NOT NULL, words BLOB NOT NULL, UNIQUE(file_id, channel));
                    CREATE VIRTUAL TABLE transcripts_search USING fts5(
                        words, content='', contentless_delete=1, tokenize="unicode61 remove_diacritics 2", prefix='2 3');
                    CREATE TRIGGER transcripts_deleted AFTER DELETE ON transcripts BEGIN
                        DELETE FROM transcripts_search WHERE rowid = old.id;
                    END;
                    PRAGMA user_version = 9;
                    """)
            }
        }
        // Version 10 keeps the library each file's metadata names (`AudioMetadata.library`), for the panel's "Libraries". NULL: not read yet,
        // `filesWithoutLibrary` reads them in the background (`Indexer.readLibraries`), without reading the files again for their waveforms.
        if version < 10 {
            try writer.transaction {
                let columns = try writer.query("PRAGMA table_info(files)", []) { $0.text(1) }
                if !columns.contains("library") {
                    try writer.script("ALTER TABLE files ADD COLUMN library TEXT;")
                }
                try writer.script("""
                    CREATE INDEX IF NOT EXISTS files_library ON files(database_id, library);
                    PRAGMA user_version = 10;
                    """)
            }
        }
        // Version 11 keeps what only the files say, for the columns that show it (`FileDetails`): read when such a column is shown for the first time.
        if version < 11 {
            try writer.script("""
                CREATE TABLE IF NOT EXISTS details(
                    file_id INTEGER PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE, version INTEGER NOT NULL, data TEXT NOT NULL);
                PRAGMA user_version = 11;
                """)
        }
    }

    // MARK: Databases and folders

    func databases() throws -> [SoundDatabase] {
        let excluded = Dictionary(grouping: try reader.query("SELECT database_id, path FROM excluded_folders ORDER BY path COLLATE NOCASE", []) { ($0.int(0), $0.text(1)) }, by: \.0)
        return try reader.query("""
            SELECT id, name, root, indexed, (SELECT COUNT(*) FROM files WHERE database_id = databases.id), transcription
            FROM databases ORDER BY name COLLATE NOCASE
            """) {
            let root = $0.text(2)
            return SoundDatabase(id: $0.int(0), name: $0.text(1), root: root,
                                 indexed: $0.isNull(3) ? nil : Date(timeIntervalSince1970: $0.double(3)), fileCount: Int($0.int(4)),
                                 isConnected: FileManager.default.fileExists(atPath: root),
                                 transcription: TranscriptionStage(rawValue: $0.int(5)) ?? .none,
                                 excluded: ExcludedFolders(excluded[$0.int(0)]?.map(\.1) ?? []))
        }
    }

    func addDatabase(name: String, root: String) throws -> Int64 {
        try writer.run("INSERT INTO databases(name, root) VALUES(?, ?)", .text(name), .text(root))
    }

    func renameDatabase(_ id: Int64, to name: String) throws {
        try writer.run("UPDATE databases SET name = ? WHERE id = ?", .text(name), .int(id))
    }

    /// Forgets the index. The sounds on disk stay as they are.
    @concurrent func removeDatabase(_ id: Int64) async throws {
        try writer.transaction {
            try writer.run("DELETE FROM files_search WHERE rowid IN (SELECT id FROM files WHERE database_id = ?)", .int(id))
            try writer.run("DELETE FROM databases WHERE id = ?", .int(id))
        }
    }

    /// Leaves a folder out of a database: its sounds are taken out of the index, with their marks, descriptions and categories, and the next scans pass it.
    /// Returns the ids they had.
    @concurrent func exclude(_ path: String, from database: Int64) async throws -> Set<Int64> {
        // In the order of the bytes, "0" comes right after "/".
        let inside = "database_id = ?1 AND (path = ?2 OR (path > ?2 || '/' AND path < ?2 || '0'))"
        let place = [SQLValue.int(database), .text(path)]
        return try writer.transaction {
            // Those under it are now part of it.
            _ = try writer.query("DELETE FROM excluded_folders WHERE \(inside)", place) { _ in }
            _ = try writer.query("INSERT INTO excluded_folders(database_id, path) VALUES(?1, ?2)", place) { _ in }
            let files = "SELECT id FROM files WHERE folder_id IN (SELECT id FROM folders WHERE \(inside))"
            let ids = try writer.query(files, place) { $0.int(0) }
            _ = try writer.query("DELETE FROM files_search WHERE rowid IN (\(files))", place) { _ in }
            _ = try writer.query("DELETE FROM files WHERE folder_id IN (SELECT id FROM folders WHERE \(inside))", place) { _ in }
            try removeEmptyFolders(of: database)
            return Set(ids)
        }
    }

    /// The next scan reads it again.
    func include(_ path: String, in database: Int64) throws {
        try writer.run("DELETE FROM excluded_folders WHERE database_id = ? AND path = ?", .int(database), .text(path))
    }

    func subfolders(database: Int64, path: String) throws -> [SoundFolder] {
        try reader.query("""
            SELECT id, name, path, EXISTS(SELECT 1 FROM folders c WHERE c.parent_id = f.id) FROM folders f
            WHERE parent_id = (SELECT id FROM folders WHERE database_id = ? AND path = ?) ORDER BY name COLLATE NOCASE
            """, [.int(database), .text(path)]) {
            SoundFolder(id: $0.int(0), databaseID: database, name: $0.text(1), path: $0.text(2), hasChildren: $0.int(3) != 0)
        }
    }

    // MARK: Categories

    /// Every category with its number of files, or, in one database, the ones it has sounds in, with their number there.
    /// The categories without any sound yet are always there, and so is `keeping`.
    func categories(in database: Int64? = nil, keeping: Int64? = nil) throws -> [SoundCategory] {
        let make: (SQLite.Row) -> SoundCategory = {
            SoundCategory(id: $0.int(0), name: $0.text(1), fileCount: Int($0.int(2)), builtInKey: $0.isNull(3) ? nil : $0.text(3))
        }
        guard let database else {
            return try reader.query("""
                SELECT id, name, (SELECT COUNT(*) FROM files WHERE category_id = categories.id), built_in
                FROM categories ORDER BY name COLLATE NOCASE
                """, [], make)
        }
        return try reader.query("""
            SELECT c.id, c.name, COUNT(f.id), c.built_in FROM categories c
            LEFT JOIN files f ON f.category_id = c.id AND f.database_id = ?1
            GROUP BY c.id
            HAVING COUNT(f.id) > 0 OR c.id IS ?2 OR NOT EXISTS(SELECT 1 FROM files WHERE category_id = c.id)
            ORDER BY c.name COLLATE NOCASE
            """, [.int(database), keeping.map(SQLValue.int) ?? .null], make)
    }

    func uncategorizedCount(in database: Int64? = nil) throws -> Int {
        guard let database else {
            return try reader.query("SELECT COUNT(*) FROM files WHERE category_id IS NULL") { Int($0.int(0)) }[0]
        }
        return try reader.query("SELECT COUNT(*) FROM files WHERE category_id IS NULL AND database_id = ?", [.int(database)]) { Int($0.int(0)) }[0]
    }

    func addCategory(name: String) throws -> Int64 {
        if let existing = try writer.query("SELECT id FROM categories WHERE name = ? COLLATE NOCASE", [.text(name)], { $0.int(0) }).first {
            return existing
        }
        return try writer.run("INSERT INTO categories(name) VALUES(?)", .text(name))
    }

    func renameCategory(_ id: Int64, to name: String) throws {
        try writer.run("UPDATE categories SET name = ? WHERE id = ?", .text(name), .int(id))
    }

    func removeCategory(_ id: Int64) throws {
        try writer.run("DELETE FROM categories WHERE id = ?", .int(id))
    }

    func setCategory(_ categoryID: Int64?, for ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        let value: SQLValue = categoryID.map(SQLValue.int) ?? .null
        try writer.run("UPDATE files SET category_id = ?, category_source = 2 WHERE id IN (SELECT value FROM json_each(?))",
                       value, .text("[" + ids.map(String.init).joined(separator: ",") + "]"))
    }

    /// Gives a category to the files that have none, from what is written about them: to all of them, or only to `ids`. The user's choices are kept.
    @concurrent func categorizeAutomatically(only ids: [Int64]? = nil) async throws -> AutoCategorization {
        let categorizer = Categorizer()
        let found = try searcher.query("""
            SELECT f.id, COALESCE(f.custom_description, f.description), f.name, p.path
            FROM files f JOIN folders p ON p.id = f.folder_id WHERE f.category_source = 0
            \(ids == nil ? "" : "AND f.id IN (SELECT value FROM json_each(?))")
            """, ids.map { [.text("[" + $0.map(String.init).joined(separator: ",") + "]")] } ?? []) {
            (id: $0.int(0), category: categorizer.category(description: $0.text(1), name: $0.text(2), folder: $0.text(3)))
        }
        let groups = Dictionary(grouping: found.filter { $0.category != nil }, by: { $0.category! })
        try writer.transaction {
            for (index, files) in groups {
                let category = try builtInCategoryID(BuiltInCategory.all[index])
                // The user may have chosen one in the meantime.
                try writer.run("""
                    UPDATE files SET category_id = ?, category_source = 1
                    WHERE category_source = 0 AND id IN (SELECT value FROM json_each(?))
                    """, .int(category), .text("[" + files.map { String($0.id) }.joined(separator: ",") + "]"))
            }
        }
        let left = found.count { $0.category == nil }
        return AutoCategorization(categorized: found.count - left, left: left)
    }

    /// The one made earlier, even renamed, or else the user's own category of that name, or else a new one.
    private func builtInCategoryID(_ category: BuiltInCategory) throws -> Int64 {
        let existing = try writer.query("""
            SELECT id FROM categories WHERE built_in = ?1 OR name = ?2 COLLATE NOCASE ORDER BY built_in IS NOT ?1
            """, [.text(category.key), .text(category.name)]) { $0.int(0) }
        if let id = existing.first { return id }
        return try writer.run("INSERT INTO categories(name, built_in) VALUES(?, ?)", .text(category.name), .text(category.key))
    }

    /// Takes back every category given automatically, and removes the built-in ones that are left empty.
    @concurrent func removeAutomaticCategories() async throws {
        try writer.transaction {
            try writer.run("UPDATE files SET category_id = NULL, category_source = 0 WHERE category_source = 1")
            try writer.run("""
                DELETE FROM categories WHERE built_in IS NOT NULL AND NOT EXISTS(SELECT 1 FROM files WHERE category_id = categories.id)
                """)
        }
    }

    // MARK: Files

    /// The ids of the matching files, in order. Rows are then read as they are shown. `transcript`: only those where it's said, on any channel.
    /// `library`: only those of that library of the panel.
    @concurrent func search(_ text: String, transcript: String = "", library: LibraryFilter? = nil, in scope: LibraryScope, sort: FileSort,
                            ascending: Bool) async throws -> [Int64] {
        let (filter, values) = Self.filter(SearchQuery(text), transcript: transcript, library: library, in: scope)
        let direction = ascending ? "ASC" : "DESC"
        let tieBreak = sort == .name ? "" : ", name COLLATE NOCASE"
        return try searcher.query("SELECT id FROM files \(filter) ORDER BY \(sort.sql) \(direction) NULLS LAST\(tieBreak)", values) { $0.int(0) }
    }

    /// In which categories the files found are, in one database or in all of them.
    @concurrent func categoryMatches(_ query: SearchQuery, transcript: String = "", library: LibraryFilter? = nil,
                                     in database: Int64?) async throws -> CategoryMatches {
        let (filter, values) = Self.filter(query, transcript: transcript, library: library, in: database.map(LibraryScope.database) ?? .all)
        var matches = CategoryMatches()
        _ = try searcher.query("SELECT category_id, COUNT(*) FROM files \(filter) GROUP BY category_id", values) { row -> Void in
            if row.isNull(0) { matches.uncategorized = Int(row.int(1)) } else { matches.counts[row.int(0)] = Int(row.int(1)) }
        }
        return matches
    }

    /// How many of the files that a search finds in a scope are right in each folder, for the panel's libraries (`LibraryNode.tree`).
    @concurrent func folderCounts(_ query: SearchQuery, transcript: String = "", in scope: LibraryScope) async throws -> [FolderCount] {
        let (filter, values) = Self.filter(query, transcript: transcript, in: scope)
        return try searcher.query("""
            SELECT p.database_id, p.path, c.found FROM (SELECT folder_id, COUNT(*) AS found FROM files \(filter) GROUP BY folder_id) c
            JOIN folders p ON p.id = c.folder_id
            """, values) { FolderCount(database: $0.int(0), path: $0.text(1), count: Int($0.int(2))) }
    }

    /// The WHERE clause for the files of a scope that a search finds, or nothing for all of them.
    private static func filter(_ query: SearchQuery, transcript: String, library: LibraryFilter? = nil,
                               in scope: LibraryScope) -> (sql: String, values: [SQLValue]) {
        var conditions: [String] = []
        var values: [SQLValue] = []
        // "0" is the character after "/": this is every path that starts with "path/".
        let inFolder = "folder_id IN (SELECT id FROM folders WHERE database_id = ? AND (path = ? OR (path > ? AND path < ?)))"
        switch scope {
        case .all: break
        case .database(let id):
            conditions.append("database_id = ?")
            values.append(.int(id))
        case .folder(let database, let path):
            conditions.append(inFolder)
            values += [.int(database), .text(path), .text(path + "/"), .text(path + "0")]
        case .localCategory(let id, let database):
            conditions.append("category_id = ?")
            values.append(.int(id))
            if let database {
                conditions.append("database_id = ?")
                values.append(.int(database))
            }
        case .uncategorized(let database):
            conditions.append("category_id IS NULL")
            if let database {
                conditions.append("database_id = ?")
                values.append(.int(database))
            }
        }
        if let library {
            conditions.append(inFolder)
            values += [.int(library.database), .text(library.path), .text(library.path + "/"), .text(library.path + "0")]
        }
        if let match = query.includedMatch {
            conditions.append("id IN (SELECT rowid FROM files_search WHERE files_search MATCH ?)")
            values.append(.text(match))
        }
        if let match = query.excludedMatch {
            conditions.append("id NOT IN (SELECT rowid FROM files_search WHERE files_search MATCH ?)")
            values.append(.text(match))
        }
        if let match = transcriptMatch(transcript) {
            conditions.append("""
                id IN (SELECT t.file_id FROM transcripts_search s JOIN transcripts t ON t.id = s.rowid
                JOIN transcribed x ON x.file_id = t.file_id JOIN files g ON g.id = x.file_id AND g.size = x.size AND g.modified = x.modified
                WHERE transcripts_search MATCH ?)
                """)
            values.append(.text(match))
        }
        return (conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "), values)
    }

    func files(_ ids: some Collection<Int64>) throws -> [SoundFile] {
        guard !ids.isEmpty else { return [] }
        return try reader.query("""
            SELECT f.id, f.database_id, f.name, d.root, p.path, f.duration, f.channels, f.sample_rate, f.bit_depth,
                   f.description, f.custom_description, f.marked, f.category_id, f.peaks_state, COALESCE(k.data, s.data), COALESCE(f.library, ''),
                   f.size, f.modified, x.data
            FROM json_each(?) j JOIN files f ON f.id = j.value JOIN databases d ON d.id = f.database_id
            JOIN folders p ON p.id = f.folder_id LEFT JOIN peaks k ON k.file_id = f.id
            LEFT JOIN temp.session_peaks s ON s.file_id = f.id AND s.size = f.size AND s.modified = f.modified
            LEFT JOIN details x ON x.file_id = f.id AND x.version = \(FileDetails.version)
            """, [.text("[" + ids.map(String.init).joined(separator: ",") + "]")]) {
            let folder = $0.text(4).isEmpty ? $0.text(3) : Self.join($0.text(3), $0.text(4))
            return SoundFile(id: $0.int(0), databaseID: $0.int(1), name: $0.text(2), path: Self.join(folder, $0.text(2)),
                             duration: $0.double(5), channels: Int($0.int(6)), sampleRate: $0.double(7),
                             bitDepth: Int($0.int(8)), description: $0.isNull(10) ? $0.text(9) : $0.text(10), fileDescription: $0.text(9),
                             isMarked: $0.int(11) != 0, categoryID: $0.isNull(12) ? nil : $0.int(12), library: $0.text(15),
                             size: $0.int(16), modified: Date(timeIntervalSince1970: $0.double(17)), details: $0.isNull(18) ? nil : FileDetails.values(json: $0.text(18)),
                             peaksState: .init(rawValue: $0.int(13)) ?? .failed,
                             thumbnail: $0.blob(14).flatMap(Thumbnail.init(data:)))
        }
    }

    func setMarked(_ isMarked: Bool, for ids: [Int64]) throws {
        try writer.run("UPDATE files SET marked = ? WHERE id IN (SELECT value FROM json_each(?))",
                       .int(isMarked ? 1 : 0), .text("[" + ids.map(String.init).joined(separator: ",") + "]"))
    }

    /// Only in the library: the file on disk isn't written to. nil goes back to the file's own description.
    func setDescription(_ description: String?, for id: Int64) throws {
        try writer.transaction {
            try writer.run("UPDATE files SET custom_description = NULLIF(?, description) WHERE id = ?", description.map { .text($0) } ?? .null, .int(id))
            try updateSearch(id)
        }
    }

    /// After the file was renamed on disk. Its mark, description and category stay.
    func renameFile(_ id: Int64, to name: String) throws {
        try writer.transaction {
            try writer.run("UPDATE files SET name = ? WHERE id = ?", .text(name), .int(id))
            try updateSearch(id)
        }
    }

    /// Writes what the file can be found with.
    private func updateSearch(_ id: Int64) throws {
        let words = try writer.query("""
            SELECT f.name, COALESCE(f.custom_description, f.description), p.path FROM files f JOIN folders p ON p.id = f.folder_id WHERE f.id = ?
            """, [.int(id)]) {
            [$0.text(0), Self.splitCamelCase(($0.text(0) as NSString).deletingPathExtension), $0.text(1), $0.text(2)].joined(separator: " ")
        }
        try writer.run("DELETE FROM files_search WHERE rowid = ?", .int(id))
        if let words = words.first { try writer.run("INSERT INTO files_search(rowid, words) VALUES(?, ?)", .int(id), .text(words)) }
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    // MARK: Transcription

    /// The language chosen for this file. nil: the default one.
    func transcriptLanguage(of fileID: Int64) throws -> String? {
        try reader.query("SELECT transcript_language FROM files WHERE id = ?", [.int(fileID)]) { $0.isNull(0) ? nil : $0.text(0) }.first ?? nil
    }

    func setTranscriptLanguage(_ language: String?, of fileID: Int64) throws {
        try writer.run("UPDATE files SET transcript_language = ? WHERE id = ?", language.map { .text($0) } ?? .null, .int(fileID))
    }

    func setTranscription(_ stage: TranscriptionStage, of database: Int64) throws {
        try writer.run("UPDATE databases SET transcription = ? WHERE id = ?", .int(stage.rawValue), .int(database))
    }

    /// The same words as `TranscriptSearch`: in a row, the last one by its start. nil without any.
    private static func transcriptMatch(_ text: String) -> String? {
        let words = TranscriptSearch.pieces(text)
        return words.isEmpty ? nil : "\"" + words.joined(separator: " ") + "\"*"
    }

    private static func transcriptionWeight(_ tracks: TranscribedTracks) -> String {
        let channels = tracks == .all ? "f.channels" : "MIN(f.channels, \(TranscribedTracks.mixdownCount))"
        return "((f.duration + 10) * MAX(\(channels), 1))"
    }
    private static let untranscribed = "(x.file_id IS NULL OR x.size <> f.size OR x.modified <> f.modified)"

    /// Those that were never transcribed, or that have changed since. The longest first, so that the last ones end together.
    func filesToTranscribe(in database: Int64, tracks: TranscribedTracks = .all) throws -> [PendingTranscription] {
        try searcher.query("""
            SELECT f.id, d.root, p.path, f.name, f.channels, f.transcript_language, f.size, f.modified, \(Self.transcriptionWeight(tracks))
            FROM files f JOIN databases d ON d.id = f.database_id JOIN folders p ON p.id = f.folder_id LEFT JOIN transcribed x ON x.file_id = f.id
            WHERE f.database_id = ? AND \(Self.untranscribed) ORDER BY 9 DESC
            """, [.int(database)]) {
            let folder = $0.text(2).isEmpty ? $0.text(1) : Self.join($0.text(1), $0.text(2))
            return PendingTranscription(id: $0.int(0), path: Self.join(folder, $0.text(3)), channels: Int($0.int(4)),
                                        language: $0.isNull(5) ? nil : $0.text(5), size: $0.int(6), modified: $0.double(7), tracks: tracks,
                                        weight: $0.double(8))
        }
    }

    /// Of all the files of the database, transcribed or not.
    func transcriptionWeight(in database: Int64, tracks: TranscribedTracks = .all) throws -> Double {
        try searcher.query("SELECT TOTAL(\(Self.transcriptionWeight(tracks))) FROM files f WHERE f.database_id = ?", [.int(database)]) { $0.double(0) }[0]
    }

    /// Those of the files left to transcribe.
    func languagesToTranscribe(in database: Int64, default language: String) throws -> Set<String> {
        Set(try searcher.query("""
            SELECT DISTINCT COALESCE(f.transcript_language, ?) FROM files f LEFT JOIN transcribed x ON x.file_id = f.id
            WHERE f.database_id = ? AND \(Self.untranscribed)
            """, [.text(language), .int(database)]) { $0.text(0) })
    }

    /// The words of each channel, in place of those it had. Nothing is kept when the file was scanned again or removed in the meantime.
    func saveTranscripts(_ channels: [Int: [TranscriptWord]], language: String, of file: PendingTranscription) throws {
        try writer.transaction {
            try writer.run("DELETE FROM transcribed WHERE file_id = ?", .int(file.id))
            let kept = try writer.query("""
                INSERT INTO transcribed(file_id, language, size, modified)
                SELECT id, ?, size, modified FROM files WHERE id = ? AND size = ? AND modified = ? RETURNING file_id
                """, [.text(language), .int(file.id), .int(file.size), .double(file.modified)]) { $0.int(0) }
            guard !kept.isEmpty else { return }
            for (channel, words) in channels where !words.isEmpty {
                let id = try writer.run("INSERT INTO transcripts(file_id, channel, words) VALUES(?, ?, ?)",
                                        .int(file.id), .int(Int64(channel)), .blob(TranscriptWord.data(words)))
                try writer.run("INSERT INTO transcripts_search(rowid, words) VALUES(?, ?)",
                               .int(id), .text(words.flatMap { TranscriptSearch.pieces($0.text) }.joined(separator: " ")))
            }
        }
    }

    /// The channels of a file where `text` is said, with all their words.
    func transcripts(of fileID: Int64, matching text: String) throws -> [Int: [TranscriptWord]] {
        guard let match = Self.transcriptMatch(text) else { return [:] }
        let rows = try reader.query("""
            SELECT t.channel, t.words FROM transcripts t JOIN transcribed x ON x.file_id = t.file_id
            JOIN files f ON f.id = x.file_id AND f.size = x.size AND f.modified = x.modified
            WHERE t.file_id = ? AND t.id IN (SELECT rowid FROM transcripts_search WHERE transcripts_search MATCH ?)
            """, [.int(fileID), .text(match)]) { (Int($0.int(0)), TranscriptWord.words(from: $0.blob(1) ?? Data())) }
        return Dictionary(rows, uniquingKeysWith: { a, _ in a })
    }

    /// The words of one channel, in that language, while the file on disk is the one that was transcribed. nil without any.
    func transcript(for request: TranscriptRequest) throws -> Transcript? {
        guard let fileID = request.source.fileID else { return nil }
        let found = try reader.query("""
            SELECT t.words, x.size, x.modified FROM transcripts t JOIN transcribed x ON x.file_id = t.file_id
            WHERE t.file_id = ? AND t.channel = ? AND x.language = ?
            """, [.int(fileID), .int(Int64(request.source.channel)), .text(request.language)]) {
            (data: $0.blob(0) ?? Data(), size: Int($0.int(1)), modified: $0.double(2))
        }.first
        guard let found, let stamp = TranscriptCache.Stamp(request.source.url), stamp.size == found.size,
              let modified = stamp.modified, abs(modified.timeIntervalSince1970 - found.modified) < 0.001 else { return nil }
        return Transcript(language: request.language, words: TranscriptWord.words(from: found.data))
    }

    /// The file is then transcribed again with its database.
    func removeTranscripts(of fileID: Int64) throws {
        try writer.run("DELETE FROM transcribed WHERE file_id = ?", .int(fileID))
    }

    @concurrent func removeTranscripts(in database: Int64) async throws {
        try writer.transaction {
            try writer.run("DELETE FROM transcribed WHERE file_id IN (SELECT id FROM files WHERE database_id = ?)", .int(database))
            try writer.run("UPDATE databases SET transcription = 0 WHERE id = ?", .int(database))
        }
    }

    // MARK: Sound features

    /// The condition for files whose features are missing or out of date.
    private static let staleFeatures = "(x.file_id IS NULL OR x.version <> ?1 OR x.size <> f.size OR x.modified <> f.modified)"

    private static func jsonList(_ ids: some Collection<Int64>) -> String {
        "[" + ids.map(String.init).joined(separator: ",") + "]"
    }

    private static func databaseFilter(_ databases: [Int64]?) -> String {
        databases.map { "f.database_id IN (" + $0.map(String.init).joined(separator: ",") + ")" } ?? "1"
    }

    /// Files not listened to yet, in an order that spreads them over the whole database: the first ones give an idea of all of it.
    func filesWithoutFeatures(in databases: [Int64]?, excluding skipped: Set<Int64>, limit: Int) throws -> [Int64] {
        try searcher.query("""
            SELECT f.id FROM files f LEFT JOIN features x ON x.file_id = f.id
            WHERE \(Self.databaseFilter(databases)) AND \(Self.staleFeatures) AND f.id NOT IN (SELECT value FROM json_each(?2))
            ORDER BY (f.id * 2654435761) % 4294967291 LIMIT \(limit)
            """, [.int(SoundFeatures.version), .text(Self.jsonList(skipped))]) { $0.int(0) }
    }

    /// The files of these databases (nil: all of them), and how many have been listened to.
    func featureProgress(in databases: [Int64]?) throws -> (done: Int, total: Int) {
        try searcher.query("""
            SELECT COUNT(*), COUNT(*) - SUM(\(Self.staleFeatures)) FROM files f LEFT JOIN features x ON x.file_id = f.id
            WHERE \(Self.databaseFilter(databases))
            """, [.int(SoundFeatures.version)]) { (done: Int($0.int(1)), total: Int($0.int(0))) }[0]
    }

    /// The features of the sounds that have them, with their category. `only`: just these files.
    func featureSet(in databases: [Int64]?, only ids: [Int64]? = nil) throws -> FeatureSet {
        var set = FeatureSet()
        let only = ids == nil ? "" : " AND f.id IN (SELECT value FROM json_each(?2))"
        _ = try searcher.query("""
            SELECT f.id, f.category_id, x.data FROM features x JOIN files f ON f.id = x.file_id
            WHERE \(Self.databaseFilter(databases)) AND x.version = ?1 AND x.size = f.size AND x.modified = f.modified
            AND length(x.data) > 0\(only)
            """, [.int(SoundFeatures.version)] + (ids.map { [.text(Self.jsonList($0))] } ?? [])) { row -> Void in
            guard let data = row.blob(2), let features = SoundFeatures(data: data) else { return }
            set.append(id: row.int(0), category: row.isNull(1) ? nil : row.int(1), values: features.values)
        }
        return set
    }

    /// Every file's category, for the colors of the universe.
    func categoryIDs(in databases: [Int64]?) throws -> [Int64: Int64] {
        let rows = try searcher.query("""
            SELECT f.id, f.category_id FROM files f WHERE \(Self.databaseFilter(databases)) AND f.category_id IS NOT NULL
            """) { ($0.int(0), $0.int(1)) }
        return Dictionary(rows, uniquingKeysWith: { a, _ in a })
    }

    /// nil: nothing could be heard in it. Tied to the file's size and date as they are now.
    func saveFeatures(_ features: SoundFeatures?, for id: Int64) throws {
        try writer.run("""
            INSERT OR REPLACE INTO features(file_id, version, size, modified, data) SELECT id, ?, size, modified, ? FROM files WHERE id = ?
            """, .int(SoundFeatures.version), .blob(features?.data ?? Data()), .int(id))
    }

    // MARK: Indexing

    struct KnownFile: Sendable { let id: Int64, size: Int64, modified: Double }

    func knownFiles(in database: Int64) throws -> [String: KnownFile] {
        let rows = try searcher.query("""
            SELECT p.path, f.name, f.id, f.size, f.modified FROM files f JOIN folders p ON p.id = f.folder_id WHERE f.database_id = ?
            """, [.int(database)]) {
            ($0.text(0).isEmpty ? $0.text(1) : $0.text(0) + "/" + $0.text(1), KnownFile(id: $0.int(2), size: $0.int(3), modified: $0.double(4)))
        }
        return Dictionary(rows, uniquingKeysWith: { a, _ in a })
    }

    struct ScannedFile: Sendable {
        let path: String
        let size: Int64
        let modified: Double
        let metadata: AudioMetadata
    }

    /// Returns the id of each file, in order.
    @discardableResult
    func save(_ files: [ScannedFile], in database: Int64) throws -> [Int64] {
        var ids: [Int64] = []
        try writer.transaction {
            // The database was removed while it was being scanned.
            guard try !writer.query("SELECT 1 FROM databases WHERE id = ?", [.int(database)], { _ in 1 }).isEmpty else { throw CancellationError() }
            var folderIDs: [String: Int64] = [:]
            for file in files {
                let (folder, name) = Self.split(file.path)
                let folderID = try self.folderID(folder, in: database, cache: &folderIDs)
                let m = file.metadata
                let id = try writer.query("""
                    INSERT INTO files(database_id, folder_id, name, size, modified, duration, channels, sample_rate, bit_depth, description, library)
                    VALUES(?,?,?,?,?,?,?,?,?,?,?)
                    ON CONFLICT(folder_id, name) DO UPDATE SET size = excluded.size, modified = excluded.modified,
                        duration = excluded.duration, channels = excluded.channels, sample_rate = excluded.sample_rate,
                        bit_depth = excluded.bit_depth, description = excluded.description, library = excluded.library, peaks_state = 0
                    RETURNING id
                    """, [.int(database), .int(folderID), .text(name), .int(file.size), .double(file.modified), .double(m.duration),
                          .int(Int64(m.channels)), .double(m.sampleRate), .int(Int64(m.bitDepth)), .text(m.description),
                          .text(m.library)]) { $0.int(0) }[0]
                try writer.run("DELETE FROM peaks WHERE file_id = ?", .int(id))
                try writer.run("DELETE FROM details WHERE file_id = ?", .int(id))
                try updateSearch(id)
                ids.append(id)
            }
        }
        return ids
    }

    /// Those left without any sound, deepest first.
    private func removeEmptyFolders(of database: Int64) throws {
        try writer.run("""
            DELETE FROM folders WHERE database_id = ? AND path <> '' AND NOT EXISTS(
                SELECT 1 FROM folders d JOIN files f ON f.folder_id = d.id WHERE d.database_id = folders.database_id
                AND (d.path = folders.path OR (d.path > folders.path || '/' AND d.path < folders.path || '0')))
            """, .int(database))
    }

    func finishScan(of database: Int64, removing missing: [Int64]) throws {
        try writer.transaction {
            for id in missing {
                try writer.run("DELETE FROM files_search WHERE rowid = ?", .int(id))
                try writer.run("DELETE FROM files WHERE id = ?", .int(id))
            }
            if !missing.isEmpty { try removeEmptyFolders(of: database) }
            try writer.run("UPDATE databases SET indexed = ? WHERE id = ?", .double(Date.now.timeIntervalSince1970), .int(database))
        }
    }

    /// Files scanned before the library was read from their metadata (version 10), with their path.
    func filesWithoutLibrary(in database: Int64, limit: Int) throws -> [(id: Int64, path: String)] {
        try searcher.query("""
            SELECT f.id, d.root, p.path, f.name FROM files f JOIN databases d ON d.id = f.database_id JOIN folders p ON p.id = f.folder_id
            WHERE f.database_id = ? AND f.library IS NULL LIMIT \(limit)
            """, [.int(database)]) {
            let folder = $0.text(2).isEmpty ? $0.text(1) : Self.join($0.text(1), $0.text(2))
            return (id: $0.int(0), path: Self.join(folder, $0.text(3)))
        }
    }

    /// "" for a file whose metadata names none, or that couldn't be read: it isn't read again until it changes.
    func setLibraries(_ libraries: [(id: Int64, library: String)]) throws {
        try writer.transaction {
            for (id, library) in libraries {
                try writer.run("UPDATE files SET library = ? WHERE id = ?", .text(library), .int(id))
            }
        }
    }

    /// The next files whose details weren't read, by their id.
    func filesWithoutDetails(in databases: [Int64], after id: Int64, limit: Int) throws -> [Int64] {
        try searcher.query("""
            SELECT f.id FROM files f LEFT JOIN details x ON x.file_id = f.id AND x.version = ?1
            WHERE f.id > ?2 AND x.file_id IS NULL AND f.database_id IN (SELECT value FROM json_each(?3)) ORDER BY f.id LIMIT \(limit)
            """, [.int(FileDetails.version), .int(id), .text(Self.jsonList(databases))]) { $0.int(0) }
    }

    func saveDetails(_ values: [MetadataField: String], for id: Int64) throws {
        try writer.run("INSERT OR REPLACE INTO details(file_id, version, data) SELECT id, ?, ? FROM files WHERE id = ?", .int(FileDetails.version), .text(FileDetails.json(values)), .int(id))
    }

    /// The next files of a database without a waveform, by their id.
    func pendingPeaks(in database: Int64, after id: Int64, limit: Int) throws -> [Int64] {
        try searcher.query("SELECT id FROM files WHERE peaks_state = 0 AND database_id = ? AND id > ? ORDER BY id LIMIT \(limit)", [.int(database), .int(id)]) { $0.int(0) }
    }

    /// How many files still have no waveform, in every database.
    func pendingPeaksCount() throws -> Int { try searcher.query("SELECT COUNT(*) FROM files WHERE peaks_state = 0") { Int($0.int(0)) }[0] }

    /// Only until the app is closed: the file still waits for one that is kept.
    func saveSessionPeaks(_ thumbnail: Thumbnail, for file: Int64) throws {
        try reader.run("INSERT OR REPLACE INTO temp.session_peaks(file_id, size, modified, data) SELECT id, size, modified, ? FROM files WHERE id = ?", .blob(thumbnail.data), .int(file))
    }

    func savePeaks(_ thumbnail: Thumbnail?, for file: Int64) throws {
        try writer.transaction {
            let state: SoundFile.PeaksState = thumbnail == nil ? .failed : .ready
            let updated = try writer.query("UPDATE files SET peaks_state = ? WHERE id = ? RETURNING id", [.int(state.rawValue), .int(file)]) { $0.int(0) }
            if let thumbnail, !updated.isEmpty {
                try writer.run("INSERT OR REPLACE INTO peaks(file_id, data) VALUES(?, ?)", .int(file), .blob(thumbnail.data))
            }
        }
    }

    private func folderID(_ path: String, in database: Int64, cache: inout [String: Int64]) throws -> Int64 {
        if let id = cache[path] { return id }
        if let id = try writer.query("SELECT id FROM folders WHERE database_id = ? AND path = ?", [.int(database), .text(path)], { $0.int(0) }).first {
            cache[path] = id
            return id
        }
        let (parent, name) = Self.split(path)
        let parentID: SQLValue = path.isEmpty ? .null : .int(try folderID(parent, in: database, cache: &cache))
        let id = try writer.run("INSERT INTO folders(database_id, parent_id, name, path) VALUES(?,?,?,?)",
                                .int(database), parentID, .text(name), .text(path))
        cache[path] = id
        return id
    }

    private static func split(_ path: String) -> (folder: String, name: String) {
        guard let slash = path.lastIndex(of: "/") else { return ("", path) }
        return (String(path[..<slash]), String(path[path.index(after: slash)...]))
    }

    /// "DoorWoodClose01" → "Door Wood Close 01", so that "wood" finds it.
    static func splitCamelCase(_ text: String) -> String {
        var result = ""
        var previous: Character?
        for character in text {
            if let previous, (previous.isLowercase && character.isUppercase) || (previous.isLetter && character.isNumber) || (previous.isNumber && character.isLetter) {
                result.append(" ")
            }
            result.append(character)
            previous = character
        }
        return result
    }
}
