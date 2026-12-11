import AppKit
import CryptoKit
import SQLite3
import Darwin

public struct HistoryRecord: Codable, Equatable, Identifiable {
    public let version: Int
    public let id: UUID
    public let createdAt: Date
    public let width: Int
    public let height: Int
    public let imageDigest: String
    public var annotations: [Annotation]

    private init(document: Document, originalPNG: Data, id: UUID, createdAt: Date) throws {
        version = 1; self.id = id; self.createdAt = createdAt
        width = Int(document.pixelSize.width); height = Int(document.pixelSize.height)
        imageDigest = Self.digest(originalPNG); annotations = document.annotations
        try validate()
    }
    public static func build(_ document: Document, id: UUID = UUID(), createdAt: Date = Date()) throws -> (record: HistoryRecord, originalPNG: Data) {
        let original = try Renderer.png(Document(cgImage: document.cgImage))
        return (try HistoryRecord(document: document, originalPNG: original, id: id, createdAt: createdAt), original)
    }
    public static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    public func validate() throws {
        guard version == 1, width > 0, height > 0, createdAt.timeIntervalSince1970.isFinite,
              imageDigest.count == 64, imageDigest.allSatisfy({ "0123456789abcdef".contains($0) }),
              Set(annotations.map(\.id)).count == annotations.count,
              annotations.allSatisfy({ a in
                  a.tool != .select && a.start.x.isFinite && a.start.y.isFinite && a.end.x.isFinite && a.end.y.isFinite &&
                  a.width.isFinite && a.width > 0 && a.fontSize.isFinite && (8...288).contains(a.fontSize) &&
                  (a.tool != .text || !a.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              }) else { throw QuickshotError(.historyImageUnreadable) }
    }
}

public struct HistoryListing {
    public let records: [HistoryRecord]
    public let unreadableCount: Int
}

// Image bytes and editable metadata share a native SQLite transaction. No
// external service, screenshot paths or annotation data enter diagnostics.
public final class HistoryStore {
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Quickshot/History", isDirectory: true)
    }
    public let directory: URL
    public let databaseURL: URL
    private var database: OpaquePointer?
    private let diagnostics: Diagnostics
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let schema = "CREATE TABLE screenshots (id TEXT PRIMARY KEY NOT NULL, record BLOB NOT NULL, original_png BLOB NOT NULL)"
    private final class Source {
        weak var document: Document?
        let digest: String
        init(_ document: Document, digest: String) { self.document = document; self.digest = digest }
    }
    private var sources: [UUID: Source] = [:]

    public init(directory: URL = HistoryStore.defaultDirectory, diagnostics: Diagnostics = .shared) throws {
        // Foundation standardization can rewrite /private/tmp to its /tmp
        // symlink. Preserve the supplied path for SQLite's no-follow open.
        self.directory = directory
        databaseURL = self.directory.appendingPathComponent("history.sqlite")
        self.diagnostics = diagnostics
        let attempt = diagnostics.begin("history_open")
        var stage = "private_storage"
        do {
            try prepareStorage()
            stage = "open_database"
            try check(sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil), error: .historyReadFailed)
            sqlite3_busy_timeout(database, 1500)
            stage = "schema"
            let version = try integer("PRAGMA user_version")
            if version == 0 {
                guard try integer("SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'") == 0 else { throw QuickshotError(.historyReadFailed) }
                try transaction { try execute(Self.schema); try execute("PRAGMA user_version=1") }
            } else { guard version == 1 else { throw QuickshotError(.historyReadFailed) } }
            guard try integer("SELECT count(*) FROM sqlite_master WHERE type IN ('table','view','trigger')") == 1,
                  try string("SELECT sql FROM sqlite_master WHERE type='table' AND name='screenshots'") == Self.schema else { throw QuickshotError(.historyReadFailed) }
            stage = "journal_configuration"
            try execute("PRAGMA journal_mode=DELETE"); try execute("PRAGMA synchronous=FULL"); try execute("PRAGMA secure_delete=ON")
            diagnostics.finish("history_open", attempt, outcome: .success)
        } catch {
            sqlite3_close(database); database = nil
            let code = (error as? QuickshotError)?.code ?? .historyReadFailed
            diagnostics.finish("history_open", attempt, outcome: code == .historyBusy ? .rejected : .failure, code: code, stage: stage)
            throw QuickshotError(code)
        }
    }
    deinit { sqlite3_close(database) }

    private func prepareStorage() throws {
        let files = FileManager.default
        guard directory.isFileURL else { throw QuickshotError(.historyReadFailed) }
        // Reject links instead of following a replaced application data folder.
        for url in [directory.deletingLastPathComponent(), directory] {
            if let attributes = try? files.attributesOfItem(atPath: url.path), attributes[.type] as? FileAttributeType == .typeSymbolicLink { throw QuickshotError(.historyReadFailed) }
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let folder = try files.attributesOfItem(atPath: directory.path)
        guard folder[.type] as? FileAttributeType == .typeDirectory,
              (folder[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              ((folder[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0 else { throw QuickshotError(.historyReadFailed) }
        if !files.fileExists(atPath: databaseURL.path) {
            let descriptor = Darwin.open(databaseURL.path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { throw QuickshotError(.historyReadFailed) }
            Darwin.close(descriptor)
        }
        let file = try files.attributesOfItem(atPath: databaseURL.path)
        guard file[.type] as? FileAttributeType == .typeRegular,
              (file[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
              (file[.referenceCount] as? NSNumber)?.intValue == 1,
              ((file[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0 else { throw QuickshotError(.historyReadFailed) }
    }
    private func check(_ code: Int32, error: ErrorCode = .historyWriteFailed) throws {
        if code == SQLITE_BUSY || code == SQLITE_LOCKED { throw QuickshotError(.historyBusy) }
        guard code == SQLITE_OK || code == SQLITE_DONE || code == SQLITE_ROW else { throw QuickshotError(error) }
    }
    private func execute(_ sql: String) throws { try check(sqlite3_exec(database, sql, nil, nil, nil)) }
    private func statement(_ sql: String) throws -> OpaquePointer {
        var result: OpaquePointer?
        try check(sqlite3_prepare_v2(database, sql, -1, &result, nil))
        guard let result else { throw QuickshotError(.historyReadFailed) }; return result
    }
    private func integer(_ sql: String) throws -> Int {
        let query = try statement(sql); defer { sqlite3_finalize(query) }
        let result = sqlite3_step(query); try check(result, error: .historyReadFailed)
        guard result == SQLITE_ROW else { throw QuickshotError(.historyReadFailed) }
        return Int(sqlite3_column_int(query, 0))
    }
    private func string(_ sql: String) throws -> String {
        let query = try statement(sql); defer { sqlite3_finalize(query) }
        let result = sqlite3_step(query); try check(result, error: .historyReadFailed)
        guard result == SQLITE_ROW, let value = sqlite3_column_text(query, 0) else { throw QuickshotError(.historyReadFailed) }
        return String(cString: value)
    }
    private func bind(_ id: UUID, to query: OpaquePointer, index: Int32 = 1) throws { try check(sqlite3_bind_text(query, index, id.uuidString, -1, transient)) }
    private func bind(_ data: Data, to query: OpaquePointer, index: Int32) throws {
        guard data.count <= Int(Int32.max) else { throw QuickshotError(.historyWriteFailed) }
        try data.withUnsafeBytes { bytes in try check(sqlite3_bind_blob(query, index, bytes.baseAddress, Int32(data.count), transient)) }
    }
    private func blob(_ query: OpaquePointer, column: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(query, column))
        guard count > 0, let pointer = sqlite3_column_blob(query, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }
    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do { let result = try body(); try execute("COMMIT"); return result }
        catch { try? execute("ROLLBACK"); throw error }
    }
    private func operation<T>(_ name: String, error fallback: ErrorCode, _ body: (inout String) throws -> T) throws -> T {
        let attempt = diagnostics.begin(name); var stage = "prepare"
        do { let result = try body(&stage); diagnostics.finish(name, attempt, outcome: .success); return result }
        catch {
            let code: ErrorCode = (error as? QuickshotError)?.code == .historyBusy ? .historyBusy : fallback
            diagnostics.finish(name, attempt, outcome: code == .historyBusy ? .rejected : .failure, code: code, stage: stage)
            throw QuickshotError(code)
        }
    }
    private func decodeRecord(_ data: Data, expectedID: UUID) throws -> HistoryRecord {
        let record = try JSONDecoder().decode(HistoryRecord.self, from: data)
        try record.validate(); guard record.id == expectedID else { throw QuickshotError(.historyImageUnreadable) }
        return record
    }
    private func row(_ id: UUID) throws -> (HistoryRecord, Data) {
        let query = try statement("SELECT record,original_png FROM screenshots WHERE id=?"); defer { sqlite3_finalize(query) }
        try bind(id, to: query)
        let result = sqlite3_step(query); try check(result, error: .historyImageUnreadable)
        guard result == SQLITE_ROW else { throw QuickshotError(.historyImageUnreadable) }
        return (try decodeRecord(blob(query, column: 0), expectedID: id), blob(query, column: 1))
    }
    public func create(_ document: Document, createdAt: Date = Date()) throws -> HistoryRecord {
        try operation("history_create", error: .historyWriteFailed) { stage in
            stage = "encode_original"
            let (record, original) = try HistoryRecord.build(document, createdAt: createdAt)
            stage = "build_record"
            let encoded = try JSONEncoder().encode(record)
            stage = "insert_commit"
            try transaction {
                let query = try statement("INSERT INTO screenshots(id,record,original_png) VALUES(?,?,?)"); defer { sqlite3_finalize(query) }
                try bind(record.id, to: query); try bind(encoded, to: query, index: 2); try bind(original, to: query, index: 3)
                try check(sqlite3_step(query))
            }
            sources = sources.filter { $0.value.document != nil }
            sources[record.id] = Source(document, digest: record.imageDigest); return record
        }
    }
    public func update(_ id: UUID, document: Document) throws -> HistoryRecord {
        try operation("history_update", error: .historyWriteFailed) { stage in
            stage = "update_commit"
            return try transaction {
                var (record, original) = try row(id)
                guard record.width == Int(document.pixelSize.width), record.height == Int(document.pixelSize.height), HistoryRecord.digest(original) == record.imageDigest else { throw QuickshotError(.historyWriteFailed) }
                // Normal editor updates keep the immutable CGImage. A different
                // programmatic source must match the saved original exactly.
                if sources[id]?.document?.cgImage !== document.cgImage || sources[id]?.digest != record.imageDigest {
                    guard try Renderer.png(Document(cgImage: document.cgImage)) == original else { throw QuickshotError(.historyWriteFailed) }
                }
                record.annotations = document.annotations; try record.validate()
                let query = try statement("UPDATE screenshots SET record=? WHERE id=?"); defer { sqlite3_finalize(query) }
                try bind(JSONEncoder().encode(record), to: query, index: 1); try bind(id, to: query, index: 2)
                try check(sqlite3_step(query)); sources[id] = Source(document, digest: record.imageDigest); return record
            }
        }
    }
    public func list() throws -> HistoryListing {
        try operation("history_list", error: .historyReadFailed) { stage in
            stage = "read_catalog"
            let query = try statement("SELECT id,record FROM screenshots"); defer { sqlite3_finalize(query) }
            var records: [HistoryRecord] = []; var unreadable = 0
            while true {
                let result = sqlite3_step(query); if result == SQLITE_DONE { break }; try check(result, error: .historyReadFailed)
                let attempt = diagnostics.begin("history_entry_read")
                do {
                    guard let value = sqlite3_column_text(query, 0), let id = UUID(uuidString: String(cString: value)) else { throw QuickshotError(.historyImageUnreadable) }
                    records.append(try decodeRecord(blob(query, column: 1), expectedID: id))
                    diagnostics.finish("history_entry_read", attempt, outcome: .success)
                } catch {
                    unreadable += 1; diagnostics.finish("history_entry_read", attempt, outcome: .failure, code: .historyImageUnreadable, stage: "decode_record")
                }
            }
            records.sort { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt }
            return HistoryListing(records: records, unreadableCount: unreadable)
        }
    }
    public func load(_ id: UUID) throws -> Document {
        try operation("history_load", error: .historyImageUnreadable) { stage in
            stage = "read_image"
            let (record, original) = try row(id)
            guard HistoryRecord.digest(original) == record.imageDigest else { throw QuickshotError(.historyImageUnreadable) }
            let document = try Document(data: original)
            guard Int(document.pixelSize.width) == record.width, Int(document.pixelSize.height) == record.height else { throw QuickshotError(.historyImageUnreadable) }
            document.replace(record.annotations, action: "Restore annotations"); document.history.removeAllActions()
            sources = sources.filter { $0.value.document != nil }
            if sources[id] == nil { sources[id] = Source(document, digest: record.imageDigest) }; return document
        }
    }
    public func delete(_ id: UUID) throws {
        try operation("history_delete", error: .historyDeleteFailed) { stage in
            stage = "delete_commit"
            try transaction { let query = try statement("DELETE FROM screenshots WHERE id=?"); defer { sqlite3_finalize(query) }; try bind(id, to: query); try check(sqlite3_step(query)) }
            sources[id] = nil
        }
    }
    public func clear() throws {
        try operation("history_clear", error: .historyClearFailed) { stage in stage = "clear_commit"; try transaction { try execute("DELETE FROM screenshots") }; sources.removeAll() }
    }
}
