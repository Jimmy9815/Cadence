import Foundation
import SQLite3
import Testing
@testable import Cadence

private struct LegacyPath: DatabasePathProvider {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    func databaseURL() -> URL { root.appending(path: "OrderBoard/orderboard.sqlite") }
}

@Test func migratesDatabaseOnceAndPreservesOriginal() throws {
    let legacy = LegacyPath()
    defer { try? FileManager.default.removeItem(at: legacy.root) }
    let current = ApplicationSupportPath(root: legacy.root)
    let target = legacy.root.appending(path: "Cadence/cadence.sqlite")
    #expect(try current.databaseURL() == target)
    let original = try Database(legacy).snapshot()
    let bytes = try Data(contentsOf: legacy.databaseURL())
    #expect(try current.databaseURL() == target)
    #expect(try Data(contentsOf: target) == bytes)
    let db = try Database(current)
    let board = try #require(db.snapshot().boards.first)
    #expect(board.id == original.boards.first?.id)
    try db.rename(board, to: "新版修改")
    #expect(try Database(current).snapshot().boards.first?.name == "新版修改")
    #expect(try Data(contentsOf: legacy.databaseURL()) == bytes)
}

@Test func migratesCommittedWALWithSharedMemory() throws {
    let legacy = LegacyPath()
    defer { try? FileManager.default.removeItem(at: legacy.root) }
    _ = try Database(legacy)
    let source = legacy.databaseURL().path
    var writer: OpaquePointer?
    try #require(sqlite3_open(source, &writer) == SQLITE_OK)
    defer { sqlite3_close(writer) }
    let sql = "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; UPDATE boards SET name='待写回';"
    try #require(sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK)
    let current = ApplicationSupportPath(root: legacy.root)
    let target = try current.databaseURL().path
    for suffix in ["", "-wal", "-shm"] {
        #expect(FileManager.default.fileExists(atPath: source + suffix))
        #expect(FileManager.default.fileExists(atPath: target + suffix))
    }
    #expect(try Database(current).snapshot().boards.first?.name == "待写回")
}

@Test func invalidLegacyDatabaseDoesNotPublishEmptyReplacement() throws {
    let legacy = LegacyPath()
    defer { try? FileManager.default.removeItem(at: legacy.root) }
    try FileManager.default.createDirectory(at: legacy.databaseURL().deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    let bytes = Data("invalid database".utf8)
    try bytes.write(to: legacy.databaseURL())
    let current = ApplicationSupportPath(root: legacy.root)
    #expect(throws: BoardError.self) { try current.databaseURL() }
    #expect(!FileManager.default.fileExists(atPath: legacy.root.appending(path: "Cadence/cadence.sqlite").path))
    #expect(try Data(contentsOf: legacy.databaseURL()) == bytes)
}

@MainActor @Test func importsOnlyMissingPreferencesOnce() throws {
    let old = UUID().uuidString
    let new = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: new))
    defer {
        defaults.removePersistentDomain(forName: old)
        defaults.removePersistentDomain(forName: new)
    }
    defaults.setPersistentDomain(["appearance": "dark", "showMenuBarExtra": false,
                                  "sidebarVisible": false, "stage.123.sort": "title",
                                  "unrelated": true], forName: old)
    defaults.set("light", forKey: "appearance")
    let prefs = AppPreferences(defaults: defaults, legacySuite: old)
    #expect(prefs.appearance == .light)
    #expect(!prefs.showMenuBarExtra)
    #expect(defaults.object(forKey: "sidebarVisible") as? Bool == false)
    #expect(defaults.string(forKey: "stage.123.sort") == "title")
    #expect(defaults.object(forKey: "unrelated") == nil)
    defaults.removeObject(forKey: "showMenuBarExtra")
    #expect(AppPreferences(defaults: defaults, legacySuite: old).showMenuBarExtra)
}
