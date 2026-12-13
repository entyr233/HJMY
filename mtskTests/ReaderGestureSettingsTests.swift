import Foundation
import XCTest
@testable import mtsk

final class ReaderGestureSettingsTests: XCTestCase {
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
    func testBackupRestoresReaderGestures() throws {
        let name = "settings-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for direction in ReaderSwipeDirection.allCases {
            defaults.set("toggleMenu", forKey: direction.storageKey)
        }
        defaults.set(2, forKey: ReaderPopGestureMode.comicPopGestureKey)
        let records = try MeViewModel.collectBackupSettings(userDefaults: defaults)
        let encoded = try JSONEncoder().encode(records)
        defaults.removePersistentDomain(forName: name)
        let decoded = try JSONDecoder().decode([BackupSettingRecord].self, from: encoded)
        try MeViewModel.applyBackupSettings(BackupPackage.validatedSettings(decoded), userDefaults: defaults)
        for direction in ReaderSwipeDirection.allCases {
            XCTAssertEqual(defaults.string(forKey: direction.storageKey), "toggleMenu")
        }
        XCTAssertEqual(defaults.integer(forKey: ReaderPopGestureMode.comicPopGestureKey), 2)
    }
}
