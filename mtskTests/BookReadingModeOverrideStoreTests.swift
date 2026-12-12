import Foundation
import XCTest
@testable import mtsk

final class BookReadingModeOverrideStoreTests: XCTestCase {
    @MainActor
    func testSaveReadPersistAndResetToAuto() throws {
        let suiteName = "reading-mode-override-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BookReadingModeOverrideStore(defaults: defaults)
        let sourceID = "src-alpha"
        let detailURL = "https://Example.COM/book/1001/"
        let bookID = "\(sourceID)::\(detailURL)"

        XCTAssertEqual(store.mode(sourceID: sourceID, bookID: bookID, urls: [detailURL]), .auto)
        XCTAssertNil(store.overrideSourceType(sourceID: sourceID, bookID: bookID, urls: [detailURL]))

        for mode in [BookReadingModeOverride.text, .comic, .video, .audio] {
            store.set(mode, sourceID: sourceID, bookID: bookID, urls: [detailURL])
            XCTAssertEqual(store.mode(sourceID: sourceID, bookID: bookID), mode)
            XCTAssertEqual(
                store.mode(sourceID: sourceID, urls: ["https://example.com/book/1001"]),
                mode,
                "Normalized detailURL should match canonical (sourceID, bookID) key"
            )
            XCTAssertEqual(store.overrideSourceType(sourceID: sourceID, bookID: bookID), mode.sourceTypeValue)
        }

        // 模拟重启 App：新建 store 实例仍可读取持久化模式
        let restartedStore = BookReadingModeOverrideStore(defaults: defaults)
        XCTAssertEqual(restartedStore.mode(sourceID: sourceID, bookID: bookID), .audio)

        // 恢复自动识别后清空覆盖
        restartedStore.set(.auto, sourceID: sourceID, bookID: bookID, urls: [detailURL])
        XCTAssertEqual(restartedStore.mode(sourceID: sourceID, bookID: bookID, urls: [detailURL]), .auto)
        XCTAssertNil(restartedStore.overrideSourceType(sourceID: sourceID, bookID: bookID, urls: [detailURL]))
    }

    @MainActor
    func testManualOverrideHasHighestPriorityOverRuntimeKindAndSourceDefault() throws {
        let suiteName = "reading-mode-priority-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let overrideStore = BookReadingModeOverrideStore(defaults: defaults)
        let runtimeStore = BookRuntimeKindStore(defaults: defaults, overrideStore: overrideStore)

        let sourceID = "agg-source"
        let detailURL = "https://example.com/books/42"
        let bookID = "\(sourceID)::\(detailURL)"

        // 脚本运行时记录为音频，书源默认为漫画
        runtimeStore.record(sourceType: "audio", sourceID: sourceID, urls: [detailURL])
        XCTAssertEqual(
            runtimeStore.resolvedDestinationKind(
                sourceID: sourceID,
                bookID: bookID,
                urls: [detailURL],
                fallbackSourceType: "comic"
            ),
            .audio
        )

        // 手动指定为文本：优先于脚本运行时记录（audio）与书源默认类型（comic）
        overrideStore.set(.text, sourceID: sourceID, bookID: bookID, urls: [detailURL])
        XCTAssertEqual(
            runtimeStore.resolvedDestinationKind(
                sourceID: sourceID,
                bookID: bookID,
                urls: [detailURL],
                fallbackSourceType: "comic"
            ),
            .text
        )

        // 手动指定为视频：最高优先级
        overrideStore.set(.video, sourceID: sourceID, bookID: bookID, urls: [detailURL])
        XCTAssertEqual(
            runtimeStore.resolvedDestinationKind(
                sourceID: sourceID,
                bookID: bookID,
                urls: [detailURL],
                fallbackSourceType: "text"
            ),
            .video
        )

        // 恢复自动识别后回落到运行时记录（audio）
        overrideStore.set(.auto, sourceID: sourceID, bookID: bookID, urls: [detailURL])
        XCTAssertEqual(
            runtimeStore.resolvedDestinationKind(
                sourceID: sourceID,
                bookID: bookID,
                urls: [detailURL],
                fallbackSourceType: "comic"
            ),
            .audio
        )
    }

    @MainActor
    func testBackupCollectAndRestoreRoundTrip() throws {
        let suiteName = "reading-mode-backup-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BookReadingModeOverrideStore(defaults: defaults)
        store.set(.comic, sourceID: "src-1", bookID: "src-1::https://a.example/1")
        store.set(.video, sourceID: "src-2", bookID: "src-2::https://b.example/2")

        let records = try MeViewModel.collectBackupSettings(userDefaults: defaults)
        let encoded = try JSONEncoder().encode(records)

        defaults.removePersistentDomain(forName: suiteName)
        XCTAssertEqual(store.mode(sourceID: "src-1", bookID: "src-1::https://a.example/1"), .auto)

        let decoded = try JSONDecoder().decode([BackupSettingRecord].self, from: encoded)
        try MeViewModel.applyBackupSettings(BackupPackage.validatedSettings(decoded), userDefaults: defaults)

        XCTAssertEqual(store.mode(sourceID: "src-1", bookID: "src-1::https://a.example/1"), .comic)
        XCTAssertEqual(store.mode(sourceID: "src-2", bookID: "src-2::https://b.example/2"), .video)
    }

    func testBackupJSONValidationRejectsInvalidModes() {
        XCTAssertTrue(BookReadingModeOverrideStore.isValidBackupJSON("{\"src\\u001fbook\":\"comic\"}"))
        XCTAssertFalse(BookReadingModeOverrideStore.isValidBackupJSON("{\"src\\u001fbook\":\"auto\"}"))
        XCTAssertFalse(BookReadingModeOverrideStore.isValidBackupJSON("{\"src\\u001fbook\":\"unknown\"}"))
        XCTAssertFalse(BookReadingModeOverrideStore.isValidBackupJSON("not-json"))
    }

    func testUserFacingMessageSanitizerFiltersDebugReportsAndPreservesNecessaryNotices() {
        XCTAssertTrue(SourceUserFacingMessage.isTechnicalDiagnostic("pages=1"))
        XCTAssertTrue(SourceUserFacingMessage.isTechnicalDiagnostic("legado.search page=1 items=20"))
        XCTAssertTrue(
            SourceUserFacingMessage.isTechnicalDiagnostic(
                "legado.bookWorld category=all, nodes=0, items=0, parseFailureKind=emptyNodes"
            )
        )
        XCTAssertEqual(
            SourceUserFacingMessage.sanitize("page=1 items=0", fallback: "加载失败"),
            "加载失败"
        )

        let loginNotice = "该站点需要登录后才能访问，请先完成登录验证。"
        XCTAssertFalse(SourceUserFacingMessage.isTechnicalDiagnostic(loginNotice))
        XCTAssertEqual(
            SourceUserFacingMessage.sanitize(loginNotice, fallback: "加载失败"),
            loginNotice
        )

        let networkNotice = "网络连接超时，请检查网络后重试。"
        XCTAssertFalse(SourceUserFacingMessage.isTechnicalDiagnostic(networkNotice))
        XCTAssertEqual(
            SourceUserFacingMessage.sanitize(networkNotice, fallback: "加载失败"),
            networkNotice
        )
    }
}
