import Darwin
import Foundation
import SQLite3

struct ApplicationSupportPath: DatabasePathProvider {
    var root: URL? = nil

    func databaseURL() throws -> URL {
        let files = FileManager.default
        let support = try root ?? files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true)
        let directory = support.appending(path: "Cadence", directoryHint: .isDirectory)
        let target = directory.appending(path: "cadence.sqlite")
        let legacy = support.appending(path: "OrderBoard/orderboard.sqlite")
        if try exists(target) || !exists(legacy) { return target }

        // The app and CLI may both be starting for the first time.
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let lock = open(directory.path, O_RDONLY | O_EXLOCK | O_CLOEXEC)
        guard lock >= 0 else { throw BoardError("无法锁定 Cadence 数据目录") }
        defer { close(lock) }
        if try exists(target) { return target }

        let staging = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let copy = staging.appending(path: target.lastPathComponent)
        let busy = BoardError("旧数据库正在更改或尚未完成恢复，请退出旧版后重试。")
        if try exists(URL(fileURLWithPath: legacy.path + "-journal")) { throw busy }
        try files.copyItem(at: legacy, to: copy)
        for suffix in ["-wal", "-shm"] {
            let source = URL(fileURLWithPath: legacy.path + suffix)
            if try exists(source) {
                try files.copyItem(atPath: source.path, toPath: copy.path + suffix)
            }
        }

        // Check the snapshot without opening or checkpointing the original database.
        for suffix in ["", "-wal"] {
            let source = URL(fileURLWithPath: legacy.path + suffix)
            let staged = URL(fileURLWithPath: copy.path + suffix)
            if try exists(source) || exists(staged) {
                guard files.contentsEqual(atPath: source.path, andPath: staged.path) else { throw busy }
            }
        }
        if try exists(URL(fileURLWithPath: legacy.path + "-journal")) { throw busy }
        try validate(copy)

        // Publish the main file last. A failed attempt can be retried on next launch.
        for suffix in ["-wal", "-shm", ""] {
            let staged = URL(fileURLWithPath: copy.path + suffix)
            let destination = URL(fileURLWithPath: target.path + suffix)
            if try exists(staged) {
                guard Darwin.rename(staged.path, destination.path) == 0 else {
                    throw BoardError("无法迁移 \(destination.lastPathComponent)")
                }
            } else if try exists(destination) {
                try files.removeItem(at: destination)
            }
        }
        return target
    }

    // A permissions error must never be treated as a new installation.
    private func exists(_ url: URL) throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) == 0 { return true }
        if errno == ENOENT { return false }
        throw BoardError("无法访问 \(url.path)")
    }

    private func validate(_ url: URL) throws {
        var db: OpaquePointer?
        var statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(db)
        }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "PRAGMA quick_check", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              let result = sqlite3_column_text(statement, 0), String(cString: result) == "ok" else {
            throw BoardError("旧数据库副本校验失败，已停止迁移。")
        }
    }
}
