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

    func testComicPreferencesDoNotChangeTextReaderActions() throws {
        let name = "gesture-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        ReaderPopGestureMode.migrateComicPopGestureIfNeeded(defaults: defaults)
        defaults.set(2, forKey: ReaderPopGestureMode.comicPopGestureKey)
        XCTAssertEqual(ReaderSwipeGestureConfiguration.current(defaults: defaults).right, .none)

        defaults.removePersistentDomain(forName: name)
        defaults.set(2, forKey: "r_popGestureType")
        defaults.set("openCatalog", forKey: ReaderSwipeDirection.right.storageKey)
        ReaderPopGestureMode.migrateComicPopGestureIfNeeded(defaults: defaults)
        XCTAssertEqual(defaults.integer(forKey: ReaderPopGestureMode.comicPopGestureKey), 2)
        XCTAssertEqual(ReaderSwipeGestureConfiguration.current(defaults: defaults).right, .openCatalog)
    }

    @MainActor
    func testLegacyComicSettingDoesNotAssignRightSwipeOnUpgradeOrRestore() throws {
        let name = "legacy-gestures-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(2, forKey: "r_popGestureType")
        ReaderPopGestureMode.migrateComicPopGestureIfNeeded(defaults: defaults)
        XCTAssertEqual(ReaderSwipeGestureConfiguration.current(defaults: defaults).right, .none)
        defaults.removePersistentDomain(forName: name)
        try MeViewModel.applyBackupSettings(
            [BackupSettingRecord(key: "r_popGestureType", kind: .int, value: "2")], userDefaults: defaults
        )
        XCTAssertEqual(defaults.integer(forKey: ReaderPopGestureMode.comicPopGestureKey), 2)
        XCTAssertEqual(ReaderSwipeGestureConfiguration.current(defaults: defaults).right, .none)
    }

    func testToolbarSwipesRespectConfiguredDirectionAndAction() {
        let right = CGPoint(x: 100, y: 0)
        let down = CGPoint(x: 0, y: 100)
        for translation in [right, down] {
            XCTAssertNil(ReaderSwipeGesturePolicy.resolvedAction(
                translation: translation, velocity: .zero, configuration: .init()
            ))
        }
        let actions = ReaderSwipeGestureConfiguration(down: .exitReader, right: .openCatalog)
        XCTAssertEqual(ReaderSwipeGesturePolicy.resolvedAction(
            translation: right, velocity: .zero, configuration: actions
        )?.1, .openCatalog)
        XCTAssertEqual(ReaderSwipeGesturePolicy.resolvedAction(
            translation: down, velocity: .zero, configuration: actions
        )?.1, .exitReader)
    }

    @MainActor
    func testBackupRestoresGesturesStatsAndNotifications() throws {
        let name = "settings-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for direction in ReaderSwipeDirection.allCases {
            defaults.set("toggleMenu", forKey: direction.storageKey)
        }
        defaults.set(2, forKey: ReaderPopGestureMode.comicPopGestureKey)
        defaults.set(false, forKey: ReadingStatsHomePreference.key)
        defaults.set(true, forKey: "bs_notifyOnUpdate")
        let records = try MeViewModel.collectBackupSettings(userDefaults: defaults)
        let encoded = try JSONEncoder().encode(records)
        defaults.removePersistentDomain(forName: name)
        let decoded = try JSONDecoder().decode([BackupSettingRecord].self, from: encoded)
        try MeViewModel.applyBackupSettings(BackupPackage.validatedSettings(decoded), userDefaults: defaults)
        for direction in ReaderSwipeDirection.allCases {
            XCTAssertEqual(defaults.string(forKey: direction.storageKey), "toggleMenu")
        }
        XCTAssertEqual(defaults.integer(forKey: ReaderPopGestureMode.comicPopGestureKey), 2)
        XCTAssertEqual(defaults.object(forKey: ReadingStatsHomePreference.key) as? Bool, false)
        XCTAssertTrue(defaults.bool(forKey: "bs_notifyOnUpdate"))
    }
}
