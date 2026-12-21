import Foundation
import SQLite3
import CryptoKit

enum SpectrumHistoryError: Error {
    case sqlite(String), invalidRecord(String), invalidBackup, unsupportedVersion, tooLarge
}

enum SpectrumValue {
    case text(String), number(Double), int(Int), blob(Data)
}

/// All access, including migration and restore, runs on the same serial executor.
/// The player submits immutable batches in transport order and never waits on disk.
final class SpectrumStatistics: @unchecked Sendable {
    static let shared = SpectrumStatistics()
    static let didChange = Notification.Name("SpectrumStatistics.didChange")
    static let filename = "SpectrumStatistics.sqlite"
    private let queue = DispatchQueue(label: "music.statistics", qos: .utility)
    private let location: URL?
    private var connection: SpectrumDB?
    private var backlog: [(SpectrumTimeline, [SpectrumEvent])] = []
    // Audio callbacks may enqueue an old checkpoint while SQLite is replacing
    // the database. Discard those batches only after a successful commit.
    private var databaseGeneration = 0
    @MainActor private(set) var playbackGeneration = 0
    private struct WeakListener { weak var value: SpectrumListener? }
    @MainActor private var listeners: [WeakListener] = []

    @MainActor func register(_ listener: SpectrumListener) {
        listeners.removeAll { $0.value == nil }
        listeners.append(WeakListener(value: listener))
    }

    init(location: URL? = nil) { self.location = location }

    private func database() throws -> SpectrumDB {
        if let connection { return connection }
        let url: URL
        if let location { url = location }
        else {
            let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            url = folder.appendingPathComponent(Self.filename)
        }
        let db = try SpectrumDB(url)
        try db.migrate()
        connection = db
        return db
    }

    private func notify() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }

    func record(_ timeline: SpectrumTimeline, events: [SpectrumEvent], generation: Int? = nil) {
        guard !events.isEmpty else { return }
        queue.async {
            if let generation, generation != self.databaseGeneration { return }
            self.backlog.append((timeline, events))
            do { try self.flush(self.database()) }
            catch {
                // Retry a bounded batch on the next checkpoint (e.g. data protection,
                // transient storage pressure). Playback must remain independent of it.
                if self.backlog.count > 256 { self.backlog.removeFirst() }
                NSLog("Spectrum statistics write deferred: %@", String(describing: error))
            }
        }
    }

    private func flush(_ db: SpectrumDB) throws {
        guard !backlog.isEmpty else { return }
        // Keep each transport observation atomic. A malformed record must not
        // prevent the next play, a read, or a backup from reaching the database.
        while let (play, events) = backlog.first {
            do { try db.transaction { try db.store(play, events) } }
            catch SpectrumHistoryError.invalidRecord(let reason) {
                NSLog("Spectrum statistics rejected invalid observation: %@", reason)
            } catch is EncodingError {
                NSLog("Spectrum statistics rejected invalid media")
            }
            backlog.removeFirst()
        }
        notify()
    }

    func access<T>(_ work: @escaping (SpectrumDB) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let db = try self.database()
                    try self.flush(db)
                    continuation.resume(returning: try work(db))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func exportBackup() async throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let copy = directory.appendingPathComponent(Self.filename)
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            try await access { try $0.snapshot(to: copy) }
            return try SpectrumBackup.write(copy)
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }

    func importBackup(_ url: URL, replace: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = try SpectrumBackup.extract(url, into: directory)
        try Task.checkCancellation()
        let generation = try await access { db in
            try db.restore(snapshot, replace: replace)
            if replace { self.databaseGeneration += 1 }
            return self.databaseGeneration
        }
        if replace {
            await MainActor.run {
                guard generation > self.playbackGeneration else { return }
                self.playbackGeneration = generation
                for listener in self.listeners { listener.value?.restartAfterReplacement() }
            }
        }
        notify()
    }
}

final class SpectrumDB {
    static let version = 3
    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ url: URL) throws {
        var pointer: OpaquePointer?
        let code = sqlite3_open_v2(url.path, &pointer, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil)
        guard code == SQLITE_OK, let pointer else {
            sqlite3_close(pointer)
            throw SpectrumHistoryError.sqlite("open \(code)")
        }
        handle = pointer
        sqlite3_busy_timeout(handle, 2000)
        sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, 2 << 20)
        try execute("PRAGMA trusted_schema = OFF")
        try execute("PRAGMA foreign_keys = ON")
    }

    deinit { sqlite3_close(handle) }

    private var failure: SpectrumHistoryError {
        let message = String(cString: sqlite3_errmsg(handle))
        switch sqlite3_errcode(handle) {
        case SQLITE_CONSTRAINT, SQLITE_TOOBIG: return .invalidRecord(message)
        default: return .sqlite(message)
        }
    }

    static func text(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let value = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: value)
    }

    static func data(_ statement: OpaquePointer, _ index: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, index) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, index)))
    }

    func execute(_ sql: String, _ values: [SpectrumValue] = [],
                 row: ((OpaquePointer) throws -> Void)? = nil) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK,
              let statement = prepared else { throw failure }
        defer { sqlite3_finalize(statement) }
        for (i, argument) in values.enumerated() {
            let index = Int32(i + 1)
            let result: Int32
            switch argument {
            case .int(let value): result = sqlite3_bind_int64(statement, index, Int64(value))
            case .number(let value): result = sqlite3_bind_double(statement, index, value)
            case .text(let value): result = sqlite3_bind_text(statement, index, value, -1, Self.transient)
            case .blob(let value):
                result = value.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), Self.transient)
                }
            }
            guard result == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row?(statement)
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }

    func scalar(_ sql: String) throws -> String? {
        var result: String?
        try execute(sql) { result = Self.text($0, 0) }
        return result
    }

    func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try work(); try execute("COMMIT") }
        catch { try? execute("ROLLBACK"); throw error }
    }

    // Version 1 stores the source of truth. Version 2 adds indexed local-date
    // queries without rewriting events, including databases restored from v1.
    static let tables = [
        """
        CREATE TABLE media(
          digest TEXT PRIMARY KEY, payload BLOB NOT NULL CHECK(length(payload) BETWEEN 1 AND 1048576)
        ) WITHOUT ROWID
        """,
        """
        CREATE TABLE plays(
          id INTEGER PRIMARY KEY, uuid TEXT UNIQUE NOT NULL CHECK(length(uuid)=36),
          digest TEXT NOT NULL REFERENCES media(digest), started REAL NOT NULL,
          source TEXT NOT NULL CHECK(length(source) BETWEEN 1 AND 1024)
        )
        """,
        """
        CREATE TABLE events(
          play INTEGER NOT NULL REFERENCES plays(id), seq INTEGER NOT NULL CHECK(seq>0),
          kind TEXT NOT NULL CHECK(kind IN ('start','listen','pause','resume','seek','next','previous','selection','natural','stop','failure','transition')),
          stamp REAL NOT NULL, day INTEGER NOT NULL CHECK(day BETWEEN -100000 AND 1000000),
          hour INTEGER NOT NULL CHECK(hour BETWEEN 0 AND 23),
          zone TEXT NOT NULL CHECK(length(zone) BETWEEN 1 AND 128),
          offset INTEGER NOT NULL CHECK(offset BETWEEN -86400 AND 86400),
          position REAL NOT NULL CHECK(position BETWEEN 0 AND 1000000000),
          seconds REAL NOT NULL CHECK(seconds BETWEEN 0 AND 86400),
          heard REAL NOT NULL CHECK(heard BETWEEN 0 AND 1000000000),
          percent REAL NOT NULL CHECK(percent BETWEEN 0 AND 100),
          PRIMARY KEY(play,seq)
        ) WITHOUT ROWID
        """
    ]
    static let indexes = ["CREATE INDEX events_by_day ON events(day,hour)"]
    // Version 3 keeps the event schema intact, including its validated set
    // of transport actions. Most sessions never need a row in this table.
    static let reasons = """
        CREATE TABLE skip_reasons(
          play INTEGER NOT NULL, seq INTEGER NOT NULL,
          reason TEXT NOT NULL CHECK(reason IN ('dislike','later','tired')),
          PRIMARY KEY(play,seq),
          FOREIGN KEY(play,seq) REFERENCES events(play,seq) ON DELETE CASCADE
        ) WITHOUT ROWID
        """

    func migrate() throws {
        guard let value = try scalar("PRAGMA user_version"), let version = Int(value),
              (0...Self.version).contains(version) else { throw SpectrumHistoryError.unsupportedVersion }
        guard try scalar("PRAGMA journal_mode=WAL") == "wal" else { throw failure }
        try execute("PRAGMA synchronous=FULL")
        try execute("PRAGMA journal_size_limit=1048576")
        guard version < Self.version else { return }
        try transaction {
            if version == 0 { for sql in Self.tables { try execute(sql) } }
            if version < 2 { for sql in Self.indexes { try execute(sql) } }
            if version < 3 { try execute(Self.reasons) }
            try execute("PRAGMA user_version=\(Self.version)")
        }
    }

    private static let coalesce = """
        ON CONFLICT(play,seq) DO UPDATE SET stamp=excluded.stamp,position=excluded.position,
        seconds=excluded.seconds,heard=excluded.heard,percent=excluded.percent
        WHERE excluded.kind='listen' AND events.kind='listen' AND excluded.seconds>events.seconds
        """

    func store(_ play: SpectrumTimeline, _ events: [SpectrumEvent]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var payload = try encoder.encode(play.media)
        if payload.count > 1_048_576 {
            // Only exceptionally large tags need truncation. Seven text fields,
            // at most 12 JSON bytes per Unicode scalar including escape pairs.
            func bounded(_ value: String) -> String { String(value.unicodeScalars.prefix(12_000)) }
            let m = play.media
            let compact = SpectrumMedia(trackID: m.trackID, fingerprint: bounded(m.fingerprint),
                                        title: bounded(m.title), artist: bounded(m.artist), album: bounded(m.album),
                                        duration: m.duration, year: bounded(m.year), genre: bounded(m.genre),
                                        bpm: m.bpm, origin: m.origin.map(bounded), hasArtwork: m.hasArtwork)
            payload = try encoder.encode(compact)
        }
        let key = SpectrumBackup.digest(payload)
        try execute("INSERT INTO media VALUES(?,?) ON CONFLICT DO NOTHING", [.text(key), .blob(payload)])
        try execute("""
            INSERT INTO plays(uuid,digest,started,source) VALUES(?,?,?,?)
            ON CONFLICT(uuid) DO UPDATE SET digest=excluded.digest WHERE digest<>excluded.digest
            """, [.text(play.id.uuidString), .text(key), .number(play.started.timeIntervalSince1970), .text(play.source)])
        for event in events {
            try execute("""
                INSERT INTO events VALUES((SELECT id FROM plays WHERE uuid=?),?,?,?,?,?,?,?,?,?,?,?)
                \(Self.coalesce)
                """, [.text(play.id.uuidString), .int(event.sequence), .text(event.kind.transport.rawValue),
                      .number(event.time.timeIntervalSince1970), .int(event.day), .int(event.hour),
                      .text(event.zone), .int(event.offset), .number(event.position),
                      .number(event.seconds), .number(event.heard), .number(event.percent)])
            if event.kind != event.kind.transport {
                try execute("""
                    INSERT INTO skip_reasons VALUES((SELECT id FROM plays WHERE uuid=?),?,?)
                    ON CONFLICT(play,seq) DO NOTHING
                    """, [.text(play.id.uuidString), .int(event.sequence), .text(event.kind.rawValue)])
            }
        }
    }

    /// The online backup API reads a single committed image including WAL pages.
    /// No copying of live -shm/-wal files or journaling-mode switch on the source.
    func snapshot(to url: URL) throws {
        let copy = try SpectrumDB(url)
        guard let job = sqlite3_backup_init(copy.handle, "main", handle, "main") else { throw copy.failure }
        let step = sqlite3_backup_step(job, -1)
        let result = sqlite3_backup_finish(job)
        guard step == SQLITE_DONE, result == SQLITE_OK else { throw copy.failure }
        try copy.execute("PRAGMA journal_mode=DELETE")
    }

    func restore(_ url: URL, replace: Bool) throws {
        try execute("ATTACH DATABASE ? AS incoming", [.text(url.path)])
        defer { try? execute("DETACH DATABASE incoming") }
        guard let raw = try scalar("PRAGMA incoming.user_version"), let version = Int(raw),
              (1...Self.version).contains(version) else { throw SpectrumHistoryError.unsupportedVersion }
        var schema = [String]()
        try execute("SELECT sql FROM incoming.sqlite_master WHERE sql IS NOT NULL") {
            schema.append(Self.text($0, 0))
        }
        var expected = Self.tables
        if version >= 2 { expected += Self.indexes }
        if version >= 3 { expected.append(Self.reasons) }
        guard schema.sorted() == expected.sorted(), try scalar("PRAGMA incoming.integrity_check") == "ok",
              try scalar("PRAGMA incoming.foreign_key_check") == nil else { throw SpectrumHistoryError.invalidBackup }
        if version >= 3 {
            guard try scalar("""
                SELECT 1 FROM incoming.skip_reasons r JOIN incoming.events e USING(play,seq)
                WHERE e.kind <> CASE r.reason WHEN 'dislike' THEN 'next' ELSE 'selection' END LIMIT 1
                """) == nil else { throw SpectrumHistoryError.invalidBackup }
        }
        try execute("SELECT digest,payload FROM incoming.media") { row in
            let payload = Self.data(row, 1)
            guard SpectrumBackup.digest(payload) == Self.text(row, 0),
                  let media = try? JSONDecoder().decode(SpectrumMedia.self, from: payload),
                  (0...1_000_000_000).contains(media.duration) else { throw SpectrumHistoryError.invalidBackup }
        }
        try transaction {
            if replace {
                try execute("DELETE FROM main.events")
                try execute("DELETE FROM main.plays")
                try execute("DELETE FROM main.media")
            }
            try execute("INSERT INTO main.media SELECT * FROM incoming.media WHERE 1 ON CONFLICT DO NOTHING")
            try execute("""
                INSERT INTO main.plays(uuid,digest,started,source)
                SELECT uuid,digest,started,source FROM incoming.plays WHERE 1
                ON CONFLICT(uuid) DO UPDATE SET digest=excluded.digest
                WHERE plays.digest<>excluded.digest AND (
                    NOT EXISTS (SELECT 1 FROM main.events WHERE play=plays.id)
                    OR (SELECT e.seq,e.seconds FROM incoming.events e
                        JOIN incoming.plays i ON i.id=e.play WHERE i.uuid=excluded.uuid
                        ORDER BY e.seq DESC LIMIT 1)
                       > (SELECT seq,seconds FROM main.events WHERE play=plays.id ORDER BY seq DESC LIMIT 1)
                )
                """)
            // Re-map local integer keys through the immutable sync identity.
            try execute("""
                INSERT INTO main.events
                SELECT p.id,e.seq,e.kind,e.stamp,e.day,e.hour,e.zone,e.offset,e.position,e.seconds,e.heard,e.percent
                FROM incoming.events e JOIN incoming.plays i ON i.id=e.play
                JOIN main.plays p ON p.uuid=i.uuid WHERE 1
                \(Self.coalesce)
                """)
            if version >= 3 {
                try execute("""
                    INSERT INTO main.skip_reasons
                    SELECT p.id,r.seq,r.reason FROM incoming.skip_reasons r
                    JOIN incoming.plays i ON i.id=r.play
                    JOIN main.plays p ON p.uuid=i.uuid WHERE 1
                    ON CONFLICT(play,seq) DO NOTHING
                    """)
            }
        }
    }
}
