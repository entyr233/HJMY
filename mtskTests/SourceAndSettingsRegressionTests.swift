import Foundation
import XCTest
@testable import mtsk

final class SourceAndSettingsRegressionTests: XCTestCase {
    func testSharedURLMutationsStayWithTheSelectedID() async throws {
        let filename = "source-actions-\(UUID().uuidString).sqlite"
        let directory = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
            .appendingPathComponent("mtsk")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(filename + suffix))
            }
        }
        let database = Database(filename: filename)
        let repository = SQLiteSourceRepository(database: database)
        let url = "https://same.example"
        for id in [url, "aliasA", "aliasB"] {
            try await database.execute(
                """
                INSERT INTO sources (id, alias, book_source_url, source_name, source_url,
                    enable, weight, raw_json, normalized_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, 1, 0, '{}', '{}', 0, 0)
                """,
                bindings: [.text(id), .text(id), .text(id == url ? url : ""), .text(id), .text(url)]
            )
        }
        let target = try await repository.sourceIDForLegadoAction(url)
        XCTAssertEqual(target, url)
        try await repository.setSourceEnabled(target, enabled: false)
        let disabled = try await database.query("SELECT id FROM sources WHERE enable = 0")
        XCTAssertEqual(disabled.map { $0.string("id") }, [url])
        try await repository.deleteSource(target)
        let remaining = try await database.query("SELECT id FROM sources ORDER BY id")
        XCTAssertEqual(remaining.map { $0.string("id") }, ["aliasA", "aliasB"])
        do {
            _ = try await repository.sourceIDForLegadoAction(url)
            XCTFail("A removed Legado source must not resolve to an XBS source")
        } catch ReaderError.invalidSource { }
    }
}
