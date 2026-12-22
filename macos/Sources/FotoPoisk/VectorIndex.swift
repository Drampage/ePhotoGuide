import Accelerate
import Foundation
import SQLite3

struct IndexEntry: Sendable {
    /// Секунда кадра в видео; nil у фото.
    let time: Double?
    let vector: [Float]
}

struct IndexHit: Sendable, Equatable {
    let id: String
    let score: Float
    let time: Double?
}

/// Векторы фото и кадров видео: копия в памяти для поиска и SQLite-файл на этом Mac.
/// Самих изображений в индексе нет. Формат описан в docs/index-format.md.
actor VectorIndex {
    static let dimension = 768
    /// Значение time у фото: в первичном ключе NULL не подходит.
    private static let photoTime = -1.0

    // Одна строка матрицы на фото или кадр. Кадры одного видео идут подряд, по возрастанию времени.
    private var rowIDs: [String] = []
    private var rowTimes: [Double] = []
    private var matrix: [Float] = []
    private var modified: [String: Double] = [:]
    private var db: OpaquePointer?

    /// - Parameter file: nil означает индекс только в памяти.
    init(file: URL?) throws {
        if let file {
            var directory = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        var handle: OpaquePointer?
        let status = sqlite3_open(file?.path ?? ":memory:", &handle)
        db = handle
        guard status == SQLITE_OK else { throw Self.error(handle) }
        // secure_delete: после очистки индекса его содержимое не должно оставаться в файле.
        try Self.execute(handle, """
            PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON;
            CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, modified REAL NOT NULL) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS vectors(
                id TEXT NOT NULL, time REAL NOT NULL, vector BLOB NOT NULL, PRIMARY KEY(id, time)) WITHOUT ROWID;
            """)

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, """
            SELECT v.id, v.time, v.vector, i.modified FROM vectors v JOIN items i ON i.id = v.id
            ORDER BY v.id, v.time
            """, -1, &statement, nil) == SQLITE_OK else { throw Self.error(handle) }
        while sqlite3_step(statement) == SQLITE_ROW {
            let size = Int(sqlite3_column_bytes(statement, 2))
            guard size == Self.dimension * MemoryLayout<Float16>.size,
                  let blob = sqlite3_column_blob(statement, 2),
                  let text = sqlite3_column_text(statement, 0) else { continue }
            let id = String(cString: text)
            rowIDs.append(id)
            rowTimes.append(sqlite3_column_double(statement, 1))
            modified[id] = sqlite3_column_double(statement, 3)
            matrix += UnsafeRawBufferPointer(start: blob, count: size).bindMemory(to: Float16.self).map(Float.init)
        }
    }

    deinit { sqlite3_close(db) }

    /// Сколько фото и видео в индексе.
    var count: Int { modified.count }

    /// Пользователь остановил индексацию или очистил индекс: сама она больше не начинается.
    var isPaused: Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &statement, nil)
        return sqlite3_step(statement) == SQLITE_ROW && sqlite3_column_int(statement, 0) == 1
    }

    func setPaused(_ paused: Bool) throws {
        try Self.execute(db, "PRAGMA user_version = \(paused ? 1 : 0)")
    }

    /// Удаляет из индекса то, чего больше нет в источнике, и возвращает то, что нужно посчитать.
    func sync(with items: [MediaItem]) throws -> [MediaItem] {
        let gone = Set(modified.keys).subtracting(items.map(\.id))
        if !gone.isEmpty {
            try transaction { for id in gone { try deleteRows(id) } }
            forget(gone)
        }
        return items.filter { modified[$0.id] != $0.modified }
    }

    /// Записывает фото или все кадры видео целиком: прерванная обработка не оставляет половину видео.
    func insert(_ item: MediaItem, entries: [IndexEntry]) throws {
        guard entries.allSatisfy({ $0.vector.count == Self.dimension }) else { throw AppError("Unexpected vector size") }
        try transaction {
            try deleteRows(item.id)
            try write("INSERT INTO items VALUES(?1, ?2)", id: item.id, number: item.modified)
            for entry in entries {
                try write("INSERT OR REPLACE INTO vectors VALUES(?1, ?2, ?3)", id: item.id,
                          number: entry.time ?? Self.photoTime, vector: entry.vector.map(Float16.init))
            }
        }
        if modified[item.id] != nil { forget([item.id]) }
        modified[item.id] = item.modified
        for entry in entries {
            rowIDs.append(item.id)
            rowTimes.append(entry.time ?? Self.photoTime)
            matrix += entry.vector
        }
    }

    func clear() throws {
        try Self.execute(db, "DELETE FROM vectors; DELETE FROM items; VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")
        rowIDs = []
        rowTimes = []
        matrix = []
        modified = [:]
    }

    /// Насколько соседний кадр может уступать лучшему, чтобы считаться той же сценой.
    private static let sameSceneRatio: Float = 0.8

    /// Ближайшие фото и видео. Видео оценивается по самому похожему кадру, а время указывает на начало его сцены.
    /// Векторы нормированы, поэтому скалярное произведение равно косинусу.
    func search(_ query: [Float], filter: MediaFilter = .all, limit: Int) -> [IndexHit] {
        guard !rowIDs.isEmpty, query.count == Self.dimension else { return [] }
        var scores = [Float](repeating: 0, count: rowIDs.count)
        vDSP_mmul(matrix, 1, query, 1, &scores, 1, vDSP_Length(rowIDs.count), 1, vDSP_Length(Self.dimension))
        var seen: Set<String> = []
        var hits: [IndexHit] = []
        for row in scores.indices.sorted(by: { scores[$0] > scores[$1] }) {
            let isVideo = rowTimes[row] >= 0
            guard filter.includes(isVideo: isVideo), seen.insert(rowIDs[row]).inserted else { continue }
            var start = row
            while start > 0, rowIDs[start - 1] == rowIDs[row], scores[start - 1] >= scores[row] * Self.sameSceneRatio {
                start -= 1
            }
            hits.append(IndexHit(id: rowIDs[row], score: scores[row], time: isVideo ? rowTimes[start] : nil))
            if hits.count == limit { break }
        }
        return hits
    }

    private func forget(_ ids: Set<String>) {
        let keep = rowIDs.indices.filter { !ids.contains(rowIDs[$0]) }
        var kept: [Float] = []
        kept.reserveCapacity(keep.count * Self.dimension)
        for row in keep { kept += matrix[row * Self.dimension..<(row + 1) * Self.dimension] }
        matrix = kept
        rowTimes = keep.map { rowTimes[$0] }
        rowIDs = keep.map { rowIDs[$0] }
        for id in ids { modified[id] = nil }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try Self.execute(db, "BEGIN")
        do {
            try body()
            try Self.execute(db, "COMMIT")
        } catch {
            try? Self.execute(db, "ROLLBACK")
            throw error
        }
    }

    private func deleteRows(_ id: String) throws {
        try write("DELETE FROM vectors WHERE id = ?1", id: id)
        try write("DELETE FROM items WHERE id = ?1", id: id)
    }

    private func write(_ sql: String, id: String, number: Double? = nil, vector: [Float16]? = nil) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Self.error(db) }
        sqlite3_bind_text(statement, 1, id, -1, transient)
        if let number { sqlite3_bind_double(statement, 2, number) }
        _ = vector?.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), transient) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw Self.error(db) }
    }

    private static func execute(_ db: OpaquePointer?, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error(db) }
    }

    private static func error(_ db: OpaquePointer?) -> AppError {
        let detail = String(cString: sqlite3_errmsg(db))
        return AppError(L("Ошибка индекса: \(detail)", "Index error: \(detail)"))
    }
}
