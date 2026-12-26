import XCTest
@testable import Portify

final class ProjectStoreTests: XCTestCase {

    private var store: ProjectStore!
    private var dbURL: URL!

    override func setUp() async throws {
        dbURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("portify-test-\(UUID().uuidString).db")
        store = try ProjectStore(url: dbURL)
    }

    override func tearDown() async throws {
        store = nil
        try? FileManager.default.removeItem(at: dbURL)
        let walURL = dbURL.appendingPathExtension("wal")
        let shmURL = dbURL.appendingPathExtension("shm")
        try? FileManager.default.removeItem(at: walURL)
        try? FileManager.default.removeItem(at: shmURL)
    }

    private func makeProject(
        name: String = "Test",
        domain: String = "test.localhost",
        port: Int = 3000
    ) -> Project {
        Project(name: name, domain: domain, port: port)
    }

    // MARK: - Add & Retrieve

    func testAddAndGetAll() async throws {
        let project = makeProject()
        try await store.add(project)

        let all = try await store.getAll()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.name, "Test")
    }

    func testAddAndGetById() async throws {
        let project = makeProject()
        try await store.add(project)

        let fetched = try await store.getById(project.id)
        XCTAssertEqual(fetched.id, project.id)
        XCTAssertEqual(fetched.name, project.name)
        XCTAssertEqual(fetched.port, project.port)
    }

    func testGetByIdNotFound() async {
        do {
            _ = try await store.getById(UUID())
            XCTFail("Expected notFound error")
        } catch let error as ProjectStoreError {
            if case .notFound = error {} else {
                XCTFail("Expected .notFound, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - Update

    func testUpdate() async throws {
        var project = makeProject()
        try await store.add(project)

        project.name = "Updated"
        project.port = 8080
        try await store.update(project)

        let fetched = try await store.getById(project.id)
        XCTAssertEqual(fetched.name, "Updated")
        XCTAssertEqual(fetched.port, 8080)
    }

    func testUpdateNonExistent() async {
        let project = makeProject()
        do {
            try await store.update(project)
            XCTFail("Expected notFound error")
        } catch let error as ProjectStoreError {
            if case .notFound = error {} else {
                XCTFail("Expected .notFound, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - Delete

    func testDelete() async throws {
        let project = makeProject()
        try await store.add(project)
        try await store.delete(id: project.id)

        let all = try await store.getAll()
        XCTAssertTrue(all.isEmpty)
    }

    func testDeleteNonExistent() async {
        do {
            try await store.delete(id: UUID())
            XCTFail("Expected notFound error")
        } catch let error as ProjectStoreError {
            if case .notFound = error {} else {
                XCTFail("Expected .notFound, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - Search

    func testSearchByName() async throws {
        try await store.add(makeProject(name: "Frontend", domain: "fe.localhost"))
        try await store.add(makeProject(name: "Backend", domain: "be.localhost"))

        let results = try await store.search(query: "front")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.name, "Frontend")
    }

    func testSearchByDomain() async throws {
        try await store.add(makeProject(name: "App", domain: "myapp.localhost"))
        try await store.add(makeProject(name: "API", domain: "api.localhost"))

        let results = try await store.search(query: "myapp")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.domain, "myapp.localhost")
    }

    func testSearchNoResults() async throws {
        try await store.add(makeProject())
        let results = try await store.search(query: "nonexistent")
        XCTAssertTrue(results.isEmpty)
    }

    // MARK: - Enable / Disable

    func testSetEnabled() async throws {
        let project = makeProject()
        try await store.add(project)

        try await store.setEnabled(id: project.id, enabled: false)
        let disabled = try await store.getById(project.id)
        XCTAssertFalse(disabled.isEnabled)

        try await store.setEnabled(id: project.id, enabled: true)
        let enabled = try await store.getById(project.id)
        XCTAssertTrue(enabled.isEnabled)
    }

    // MARK: - Duplicate Domain

    func testDuplicateDomainOnAdd() async throws {
        try await store.add(makeProject(name: "First", domain: "dup.localhost"))
        do {
            try await store.add(makeProject(name: "Second", domain: "dup.localhost"))
            XCTFail("Expected duplicateDomain error")
        } catch let error as ProjectStoreError {
            if case .duplicateDomain = error {} else {
                XCTFail("Expected .duplicateDomain, got \(error)")
            }
        }
    }

    func testDuplicateDomainOnUpdate() async throws {
        let a = makeProject(name: "A", domain: "a.localhost")
        var b = makeProject(name: "B", domain: "b.localhost")
        try await store.add(a)
        try await store.add(b)

        b.domain = "a.localhost"
        do {
            try await store.update(b)
            XCTFail("Expected duplicateDomain error")
        } catch let error as ProjectStoreError {
            if case .duplicateDomain = error {} else {
                XCTFail("Expected .duplicateDomain, got \(error)")
            }
        }
    }

    func testIsDomainTaken() async throws {
        try await store.add(makeProject(domain: "taken.localhost"))
        let taken = try await store.isDomainTaken("taken.localhost", excludingId: nil)
        XCTAssertTrue(taken)

        let free = try await store.isDomainTaken("free.localhost", excludingId: nil)
        XCTAssertFalse(free)
    }

    func testDomainCaseInsensitive() async throws {
        try await store.add(makeProject(domain: "App.Localhost"))
        let taken = try await store.isDomainTaken("app.localhost", excludingId: nil)
        XCTAssertTrue(taken)
    }

    // MARK: - Export / Import

    func testExportImportRoundTrip() async throws {
        let p1 = makeProject(name: "One", domain: "one.localhost", port: 3001)
        let p2 = makeProject(name: "Two", domain: "two.localhost", port: 3002)
        try await store.add(p1)
        try await store.add(p2)

        let json = try await store.exportJSON()
        XCTAssertFalse(json.isEmpty)

        let newDBURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("portify-import-\(UUID().uuidString).db")
        defer {
            try? FileManager.default.removeItem(at: newDBURL)
            try? FileManager.default.removeItem(at: newDBURL.appendingPathExtension("wal"))
            try? FileManager.default.removeItem(at: newDBURL.appendingPathExtension("shm"))
        }

        let newStore = try ProjectStore(url: newDBURL)
        try await newStore.importJSON(json)

        let imported = try await newStore.getAll()
        XCTAssertEqual(imported.count, 2)

        let names = Set(imported.map(\.name))
        XCTAssertTrue(names.contains("One"))
        XCTAssertTrue(names.contains("Two"))
    }

    // MARK: - Multiple Projects

    func testMultipleProjects() async throws {
        for i in 1...5 {
            try await store.add(makeProject(name: "P\(i)", domain: "p\(i).localhost", port: 3000 + i))
        }
        let all = try await store.getAll()
        XCTAssertEqual(all.count, 5)
    }
}
