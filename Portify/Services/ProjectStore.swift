import Foundation
import SQLite3

enum ProjectStoreError: LocalizedError, Sendable {
    case databaseOpenFailed(String)
    case prepareFailed(String)
    case insertFailed(String)
    case updateFailed(String)
    case deleteFailed(String)
    case notFound
    case duplicateDomain(String)
    case migrationFailed(String)
    case exportFailed(String)
    case importFailed(String)

    var errorDescription: String? {
        switch self {
        case .databaseOpenFailed(let msg): "Failed to open database: \(msg)"
        case .prepareFailed(let msg): "Failed to prepare statement: \(msg)"
        case .insertFailed(let msg): "Failed to insert project: \(msg)"
        case .updateFailed(let msg): "Failed to update project: \(msg)"
        case .deleteFailed(let msg): "Failed to delete project: \(msg)"
        case .notFound: "Project not found"
        case .duplicateDomain(let domain): "Domain '\(domain)' is already in use"
        case .migrationFailed(let msg): "Database migration failed: \(msg)"
        case .exportFailed(let msg): "Export failed: \(msg)"
        case .importFailed(let msg): "Import failed: \(msg)"
        }
    }
}

actor ProjectStore {
    private var db: OpaquePointer?

    private static var databaseURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Portify", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("portify.db")
    }

    init(url: URL? = nil) throws {
        let path = (url ?? Self.databaseURL).path
        var dbPointer: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &dbPointer, flags, nil) == SQLITE_OK else {
            let msg = dbPointer.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(dbPointer)
            throw ProjectStoreError.databaseOpenFailed(msg)
        }
        self.db = dbPointer
        sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil)
        sqlite3_exec(db, "PRAGMA foreign_keys=ON;", nil, nil, nil)
        let createSQL = """
        CREATE TABLE IF NOT EXISTS projects (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            domain TEXT NOT NULL UNIQUE,
            host TEXT NOT NULL DEFAULT '127.0.0.1',
            port INTEGER NOT NULL,
            protocol_type TEXT NOT NULL DEFAULT 'http',
            description TEXT,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            created_at REAL NOT NULL
        );
        """
        guard sqlite3_exec(db, createSQL, nil, nil, nil) == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            throw ProjectStoreError.migrationFailed(msg)
        }
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - CRUD

    func add(_ project: Project) throws {
        if try domainExists(project.domain, excludingId: project.id) {
            throw ProjectStoreError.duplicateDomain(project.domain)
        }

        let sql = """
        INSERT INTO projects (id, name, domain, host, port, protocol_type, description, is_enabled, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, project.id.uuidString)
        bind(stmt, 2, project.name)
        bind(stmt, 3, project.domain.lowercased())
        bind(stmt, 4, project.host)
        bind(stmt, 5, project.port)
        bind(stmt, 6, project.protocolType)
        bind(stmt, 7, project.description)
        bind(stmt, 8, project.isEnabled ? 1 : 0)
        bind(stmt, 9, project.createdAt.timeIntervalSince1970)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw ProjectStoreError.insertFailed(errorMessage)
        }
    }

    func update(_ project: Project) throws {
        if try domainExists(project.domain, excludingId: project.id) {
            throw ProjectStoreError.duplicateDomain(project.domain)
        }

        let sql = """
        UPDATE projects SET name=?, domain=?, host=?, port=?, protocol_type=?, description=?, is_enabled=?
        WHERE id=?;
        """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, project.name)
        bind(stmt, 2, project.domain.lowercased())
        bind(stmt, 3, project.host)
        bind(stmt, 4, project.port)
        bind(stmt, 5, project.protocolType)
        bind(stmt, 6, project.description)
        bind(stmt, 7, project.isEnabled ? 1 : 0)
        bind(stmt, 8, project.id.uuidString)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw ProjectStoreError.updateFailed(errorMessage)
        }
        guard sqlite3_changes(db) > 0 else {
            throw ProjectStoreError.notFound
        }
    }

    func delete(id: UUID) throws {
        let sql = "DELETE FROM projects WHERE id=?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, id.uuidString)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw ProjectStoreError.deleteFailed(errorMessage)
        }
        guard sqlite3_changes(db) > 0 else {
            throw ProjectStoreError.notFound
        }
    }

    func getAll() throws -> [Project] {
        let sql = "SELECT * FROM projects ORDER BY created_at DESC;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        var projects: [Project] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            projects.append(readProject(stmt))
        }
        return projects
    }

    func getById(_ id: UUID) throws -> Project {
        let sql = "SELECT * FROM projects WHERE id=?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, id.uuidString)

        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw ProjectStoreError.notFound
        }
        return readProject(stmt)
    }

    func search(query: String) throws -> [Project] {
        let sql = "SELECT * FROM projects WHERE name LIKE ? OR domain LIKE ? ORDER BY created_at DESC;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        let pattern = "%\(query)%"
        bind(stmt, 1, pattern)
        bind(stmt, 2, pattern)

        var projects: [Project] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            projects.append(readProject(stmt))
        }
        return projects
    }

    func setEnabled(id: UUID, enabled: Bool) throws {
        let sql = "UPDATE projects SET is_enabled=? WHERE id=?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, enabled ? 1 : 0)
        bind(stmt, 2, id.uuidString)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw ProjectStoreError.updateFailed(errorMessage)
        }
        guard sqlite3_changes(db) > 0 else {
            throw ProjectStoreError.notFound
        }
    }

    // MARK: - Export / Import

    func exportJSON() throws -> Data {
        let projects = try getAll()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            return try encoder.encode(projects)
        } catch {
            throw ProjectStoreError.exportFailed(error.localizedDescription)
        }
    }

    func importJSON(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let projects: [Project]
        do {
            projects = try decoder.decode([Project].self, from: data)
        } catch {
            throw ProjectStoreError.importFailed(error.localizedDescription)
        }

        for project in projects {
            if (try? getById(project.id)) != nil {
                try update(project)
            } else {
                try add(project)
            }
        }
    }

    func isDomainTaken(_ domain: String, excludingId: UUID?) throws -> Bool {
        let id = excludingId ?? UUID()
        return try domainExists(domain, excludingId: id)
    }

    // MARK: - Helpers

    private func domainExists(_ domain: String, excludingId: UUID) throws -> Bool {
        let sql = "SELECT COUNT(*) FROM projects WHERE domain=? AND id!=?;"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bind(stmt, 1, domain.lowercased())
        bind(stmt, 2, excludingId.uuidString)

        guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
        return sqlite3_column_int(stmt, 0) > 0
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            throw ProjectStoreError.prepareFailed(errorMessage)
        }
        return s
    }

    private func bind(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bind(_ stmt: OpaquePointer, _ index: Int32, _ value: Int) {
        sqlite3_bind_int(stmt, index, Int32(value))
    }

    private func bind(_ stmt: OpaquePointer, _ index: Int32, _ value: Double) {
        sqlite3_bind_double(stmt, index, value)
    }

    private var errorMessage: String {
        db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
    }

    private func readProject(_ stmt: OpaquePointer) -> Project {
        Project(
            id: UUID(uuidString: columnText(stmt, 0)) ?? UUID(),
            name: columnText(stmt, 1),
            domain: columnText(stmt, 2),
            host: columnText(stmt, 3),
            port: Int(sqlite3_column_int(stmt, 4)),
            protocolType: columnText(stmt, 5),
            description: columnOptionalText(stmt, 6),
            isEnabled: sqlite3_column_int(stmt, 7) != 0,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        )
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(stmt, index).flatMap { String(cString: $0) } ?? ""
    }

    private func columnOptionalText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_text(stmt, index).flatMap { String(cString: $0) }
    }
}
