import AppKit
import SQLite3
@testable import QuickshotCore

// Faults are injected at the real SQLite boundary, using disposable fixtures.
func historySQL(_ url: URL, _ sql: String) throws {
    var db: OpaquePointer?
    guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw CheckFailure() }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CheckFailure() }
}
func privateHistoryDirectory() throws -> URL {
    let url = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("quickshot-history-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return url
}

extension QuickshotCoreTests {
    func testHistoryInterruptedTransactionRecovers() throws {
        let root = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        var store: HistoryStore? = try HistoryStore(directory: root)
        let doc = Document(cgImage: image())
        doc.add(Annotation(tool: .arrow, start: CGPoint(x: 20, y: 30), end: CGPoint(x: 70, y: 60), ink: .blue))
        let record = try store!.create(doc), database = store!.databaseURL
        store = nil
        let child = Process(); child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--interrupt-history", database.path]
        try child.run(); child.waitUntilExit()
        expectEqual(child.terminationStatus, 9)
        expectTrue(FileManager.default.fileExists(atPath: database.path + "-journal"))
        let recovered = try HistoryStore(directory: root)
        expectEqual(try recovered.list().records, [record])
        expectEqual(try recovered.load(record.id).annotations, doc.annotations)
        if FileManager.default.fileExists(atPath: database.path + "-journal") {
            let attrs = try FileManager.default.attributesOfItem(atPath: database.path + "-journal")
            expectEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
        _ = try recovered.update(record.id, document: doc)
        expectEqual(try recovered.load(record.id).annotations, doc.annotations)
    }
    func testHistoryPersistenceContractAndRestart() throws {
        let root = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let doc = Document(cgImage: image())
        let original = try Renderer.png(doc)
        let mark = Annotation(tool: .text, start: CGPoint(x: 20, y: 25), end: .zero, ink: .orange, width: 5, fontSize: 31, text: "Synthetic editable text")
        doc.add(mark)
        let built = try HistoryRecord.build(doc)
        expectEqual(built.originalPNG, original)
        expectEqual(built.record.annotations, [mark])
        expectEqual(built.record.imageDigest, HistoryRecord.digest(original))
        expectEqual(try JSONDecoder().decode(HistoryRecord.self, from: JSONEncoder().encode(built.record)), built.record)
        var store: HistoryStore? = try HistoryStore(directory: root)
        let first = try store!.create(doc, createdAt: Date(timeIntervalSince1970: 100))
        let second = try store!.create(Document(cgImage: image()), createdAt: Date(timeIntervalSince1970: 200))
        expectEqual(try store!.list().records.map(\.id), [second.id, first.id])
        var changed = mark; changed.ink = .blue; changed.fontSize = 48; changed.start.x += 10
        doc.update(changed)
        let updated = try store!.update(first.id, document: doc)
        expectEqual(updated.id, first.id); expectEqual(updated.createdAt, first.createdAt)
        store = nil
        let restarted = try HistoryStore(directory: root)
        let restored = try restarted.load(first.id)
        expectEqual(restored.annotations, [changed]); expectFalse(restored.history.canUndo)
        let restoredPixels = try bitmap(Renderer.png(restored)), expectedPixels = try bitmap(Renderer.png(doc))
        expectEqual(restoredPixels.pixelsWide, expectedPixels.pixelsWide)
        expectEqual(Data(bytes: restoredPixels.bitmapData!, count: restoredPixels.bytesPerRow * restoredPixels.pixelsHigh), Data(bytes: expectedPixels.bitmapData!, count: expectedPixels.bytesPerRow * expectedPixels.pixelsHigh))
        let attrs = try FileManager.default.attributesOfItem(atPath: root.path)
        let dbAttrs = try FileManager.default.attributesOfItem(atPath: restarted.databaseURL.path)
        expectEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        expectEqual((dbAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let wrong = Fixture.document()
        expectThrows(try restarted.update(first.id, document: wrong)) { expectEqual(($0 as? QuickshotError)?.code, .historyWriteFailed) }
        expectEqual(try restarted.load(first.id).annotations, [changed])
        let thumbnail = try Renderer.thumbnail(restored, maximumSize: CGSize(width: 60, height: 40))
        expectEqual(thumbnail.size, CGSize(width: 60, height: 40))
    }

    func testHistoryRollbackRetryAndDeleteBoundary() throws {
        let root = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = Diagnostics()
        let store = try HistoryStore(directory: root, diagnostics: diagnostics)
        let doc = Document(cgImage: image()); let first = try store.create(doc)
        let second = try store.create(Document(cgImage: image()))
        doc.add(Annotation(tool: .box, start: CGPoint(x: 30, y: 30), end: CGPoint(x: 80, y: 60), ink: .red))
        try historySQL(store.databaseURL, "CREATE TRIGGER fail_update BEFORE UPDATE ON screenshots BEGIN SELECT RAISE(ABORT,'fixture'); END")
        for _ in 0..<3 {
            expectThrows(try store.update(first.id, document: doc)) { expectEqual(($0 as? QuickshotError)?.code, .historyWriteFailed) }
            expectTrue(try store.load(first.id).annotations.isEmpty)
        }
        expectTrue(diagnostics.needsAttention)
        _ = try store.list(); expectTrue(diagnostics.needsAttention)
        try historySQL(store.databaseURL, "DROP TRIGGER fail_update")
        _ = try store.update(first.id, document: doc)
        expectFalse(diagnostics.needsAttention)
        expectEqual(try store.load(first.id).annotations, doc.annotations)
        try historySQL(store.databaseURL, "CREATE TRIGGER fail_delete BEFORE DELETE ON screenshots BEGIN SELECT RAISE(ABORT,'fixture'); END")
        expectThrows(try store.delete(first.id)) { expectEqual(($0 as? QuickshotError)?.code, .historyDeleteFailed) }
        expectThrows(try store.clear()) { expectEqual(($0 as? QuickshotError)?.code, .historyClearFailed) }
        expectEqual(try store.list().records.count, 2)
        try historySQL(store.databaseURL, "DROP TRIGGER fail_delete")
        try store.delete(first.id)
        expectEqual(try store.list().records.map(\.id), [second.id])
        expectThrows(try store.load(first.id)) { expectEqual(($0 as? QuickshotError)?.code, .historyImageUnreadable) }
        let unrelated = root.appendingPathComponent("unrelated.txt")
        try Data("Keep".utf8).write(to: unrelated)
        try store.clear(); expectTrue(try store.list().records.isEmpty)
        expectEqual(try Data(contentsOf: unrelated), Data("Keep".utf8))
    }

    func testHistoryCorruptionAndUnknownSchema() throws {
        let root = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try HistoryStore(directory: root)
        let good = try store.create(Document(cgImage: image()))
        let damaged = try store.create(Document(cgImage: image()))
        try historySQL(store.databaseURL, "UPDATE screenshots SET record=X'00' WHERE id='\(damaged.id.uuidString)'")
        let listing = try store.list()
        expectEqual(listing.records.map(\.id), [good.id]); expectEqual(listing.unreadableCount, 1)
        try historySQL(store.databaseURL, "UPDATE screenshots SET original_png=X'00' WHERE id='\(good.id.uuidString)'")
        expectThrows(try store.load(good.id)) { expectEqual(($0 as? QuickshotError)?.code, .historyImageUnreadable) }
        let future = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: future) }
        var futureStore: HistoryStore? = try HistoryStore(directory: future)
        let path = futureStore!.databaseURL; futureStore = nil
        try historySQL(path, "PRAGMA user_version=9")
        let before = try Data(contentsOf: path)
        expectThrows(try HistoryStore(directory: future)) { expectEqual(($0 as? QuickshotError)?.code, .historyReadFailed) }
        expectEqual(try Data(contentsOf: path), before)
        let linked = try privateHistoryDirectory(); defer { try? FileManager.default.removeItem(at: linked) }
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("history.sqlite"), withDestinationURL: path)
        expectThrows(try HistoryStore(directory: linked)) { expectEqual(($0 as? QuickshotError)?.code, .historyReadFailed) }
        expectEqual(try Data(contentsOf: path), before)
    }
}
