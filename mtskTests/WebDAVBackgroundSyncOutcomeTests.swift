import Foundation
import XCTest
@testable import mtsk

final class WebDAVBackgroundSyncOutcomeTests: XCTestCase {
    private static let lastAutoSyncAtKey = "webdav.lastAutoSyncAt"
    private static let testConfiguration = WebDAVBackupConfiguration(
        endpoint: "https://webdav.example.com/backups/",
        username: "tester",
        password: "secret"
    )

    func testBackgroundTaskCompletionMapping() {
        XCTAssertTrue(MeViewModel.WebDAVAutoSyncOutcome.uploaded.backgroundTaskSucceeded)
        XCTAssertTrue(MeViewModel.WebDAVAutoSyncOutcome.skipped.backgroundTaskSucceeded)
        XCTAssertFalse(MeViewModel.WebDAVAutoSyncOutcome.failed.backgroundTaskSucceeded)
    }

    @MainActor
    func testAutoSyncCancelledDuringPruneRecordsTimestampAndReportsFailure() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)
        let uploadCounter = UploadCounter()
        let pruneEntered = AsyncSignal()

        let fixture = try await makeFixture(
            now: { fixedNow },
            webDAVOperations: MeViewModel.WebDAVOperations(
                upload: { _, filename, _ in
                    await uploadCounter.increment()
                    return WebDAVBackupUploadResult(
                        finalURL: Self.remoteBackupURL(filename: filename),
                        statusCode: 201
                    )
                },
                listBackups: { _ in
                    await pruneEntered.signal()
                    try await Task.sleep(nanoseconds: 10_000_000_000)
                    return []
                },
                delete: { _, _ in
                    XCTFail("Delete should not be invoked when prune is cancelled during listing")
                }
            )
        )
        defer { fixture.cleanup() }

        let syncTask = Task { @MainActor in
            await fixture.viewModel.performWebDAVAutoSyncIfNeeded(
                configuration: Self.testConfiguration,
                enabled: true,
                intervalHours: 6
            )
        }

        await pruneEntered.wait()
        XCTAssertEqual(
            fixture.defaults.double(forKey: Self.lastAutoSyncAtKey),
            fixedNow.timeIntervalSince1970,
            accuracy: 0.001
        )

        syncTask.cancel()
        let outcome = await syncTask.value

        XCTAssertEqual(outcome, .failed)
        XCTAssertFalse(outcome.backgroundTaskSucceeded)
        XCTAssertEqual(
            fixture.defaults.double(forKey: Self.lastAutoSyncAtKey),
            fixedNow.timeIntervalSince1970,
            accuracy: 0.001
        )
        let uploadsAfterFirstRun = await uploadCounter.count
        XCTAssertEqual(uploadsAfterFirstRun, 1)

        // Immediately invoking auto-sync again within intervalHours must skip without duplicate PUT.
        let nextOutcome = await fixture.viewModel.performWebDAVAutoSyncIfNeeded(
            configuration: Self.testConfiguration,
            enabled: true,
            intervalHours: 6
        )
        XCTAssertEqual(nextOutcome, .skipped)
        XCTAssertTrue(nextOutcome.backgroundTaskSucceeded)
        let uploadsAfterSecondRun = await uploadCounter.count
        XCTAssertEqual(uploadsAfterSecondRun, 1)
    }

    @MainActor
    func testAutoSyncPutFailureDoesNotUpdateTimestampAndReportsFailure() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)
        let uploadCounter = UploadCounter()

        let fixture = try await makeFixture(
            now: { fixedNow },
            webDAVOperations: MeViewModel.WebDAVOperations(
                upload: { _, _, _ in
                    await uploadCounter.increment()
                    throw WebDAVBackupError.uploadFailed(500, "Internal Server Error")
                },
                listBackups: { _ in [] },
                delete: { _, _ in }
            )
        )
        defer { fixture.cleanup() }

        let outcome = await fixture.viewModel.performWebDAVAutoSyncIfNeeded(
            configuration: Self.testConfiguration,
            enabled: true,
            intervalHours: 6
        )

        XCTAssertEqual(outcome, .failed)
        XCTAssertFalse(outcome.backgroundTaskSucceeded)
        XCTAssertNil(fixture.defaults.object(forKey: Self.lastAutoSyncAtKey))
        let uploads = await uploadCounter.count
        XCTAssertEqual(uploads, 1)
    }

    @MainActor
    func testManualUploadDoesNotModifyLastAutoSyncTimestamp() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)
        let uploadCounter = UploadCounter()

        let fixture = try await makeFixture(
            now: { fixedNow },
            webDAVOperations: MeViewModel.WebDAVOperations(
                upload: { _, filename, _ in
                    await uploadCounter.increment()
                    return WebDAVBackupUploadResult(
                        finalURL: Self.remoteBackupURL(filename: filename),
                        statusCode: 201
                    )
                },
                listBackups: { _ in [] },
                delete: { _, _ in }
            )
        )
        defer { fixture.cleanup() }

        let firstUploadSucceeded = await fixture.viewModel.uploadBackupToWebDAV(
            configuration: Self.testConfiguration
        )
        XCTAssertTrue(firstUploadSucceeded)
        XCTAssertNil(fixture.defaults.object(forKey: Self.lastAutoSyncAtKey))

        let previousTimestamp: Double = 1_700_000_000
        fixture.defaults.set(previousTimestamp, forKey: Self.lastAutoSyncAtKey)

        let secondUploadSucceeded = await fixture.viewModel.uploadBackupToWebDAV(
            configuration: Self.testConfiguration
        )
        XCTAssertTrue(secondUploadSucceeded)
        XCTAssertEqual(
            fixture.defaults.double(forKey: Self.lastAutoSyncAtKey),
            previousTimestamp,
            accuracy: 0.001
        )
        let uploads = await uploadCounter.count
        XCTAssertEqual(uploads, 2)
    }

    @MainActor
    func testAutoSyncWithinIntervalAfterSuccessfulUploadSkipsSecondUpload() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)
        let uploadCounter = UploadCounter()

        let fixture = try await makeFixture(
            now: { fixedNow },
            webDAVOperations: MeViewModel.WebDAVOperations(
                upload: { _, filename, _ in
                    await uploadCounter.increment()
                    return WebDAVBackupUploadResult(
                        finalURL: Self.remoteBackupURL(filename: filename),
                        statusCode: 201
                    )
                },
                listBackups: { _ in [] },
                delete: { _, _ in }
            )
        )
        defer { fixture.cleanup() }

        let firstOutcome = await fixture.viewModel.performWebDAVAutoSyncIfNeeded(
            configuration: Self.testConfiguration,
            enabled: true,
            intervalHours: 6
        )
        XCTAssertEqual(firstOutcome, .uploaded)
        XCTAssertTrue(firstOutcome.backgroundTaskSucceeded)
        XCTAssertEqual(
            fixture.defaults.double(forKey: Self.lastAutoSyncAtKey),
            fixedNow.timeIntervalSince1970,
            accuracy: 0.001
        )
        let uploadsAfterFirst = await uploadCounter.count
        XCTAssertEqual(uploadsAfterFirst, 1)

        let secondOutcome = await fixture.viewModel.performWebDAVAutoSyncIfNeeded(
            configuration: Self.testConfiguration,
            enabled: true,
            intervalHours: 6
        )
        XCTAssertEqual(secondOutcome, .skipped)
        XCTAssertTrue(secondOutcome.backgroundTaskSucceeded)
        let uploadsAfterSecond = await uploadCounter.count
        XCTAssertEqual(uploadsAfterSecond, 1)
    }

    // MARK: - Helpers

    private static func remoteBackupURL(filename: String) -> URL {
        URL(string: "https://webdav.example.com/backups/\(filename)")
            ?? URL(string: "https://webdav.example.com/backups/mtsk-backup.mtskbackup")!
    }

    @MainActor
    private struct TestFixture {
        let viewModel: MeViewModel
        let defaults: UserDefaults
        let cleanup: () -> Void
    }

    @MainActor
    private func makeFixture(
        now: @escaping () -> Date,
        webDAVOperations: MeViewModel.WebDAVOperations
    ) async throws -> TestFixture {
        let token = UUID().uuidString
        let suiteName = "webdav-bg-sync-\(token)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)

        let dbFilename = "webdav-bg-sync-\(token).sqlite"
        let appSupportDirectory = try XCTUnwrap(
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ).appendingPathComponent("mtsk", isDirectory: true)
        let coverDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("webdav-bg-sync-covers-\(token)", isDirectory: true)

        let database = Database(filename: dbFilename)
        let sourceRepository = SQLiteSourceRepository(database: database)
        let cacheRepository = SQLiteCacheRepository(database: database)
        let progressRepository = SQLiteProgressRepository(database: database)
        let coverStore = CoverStore(directoryURL: coverDirectory)

        // Seed one bookshelf entry so local backup data is non-empty and auto-sync proceeds to PUT.
        let seededDate = now()
        try await progressRepository.save(
            ReadingProgressEntry(
                bookID: "source::https://example.com/book/1",
                bookTitle: "Sample Book",
                author: "Sample Author",
                coverURL: "",
                coverLocalPath: "",
                chapterURL: "https://example.com/book/1/chapter-1",
                chapterTitle: "Chapter 1",
                offset: 0,
                createdAt: seededDate,
                updatedAt: seededDate,
                isInBookshelf: true
            )
        )

        let entitlementStore = EntitlementStore(
            client: UnlockedPremiumStoreClient(),
            buildPolicy: .storeKit
        )
        await entitlementStore.refreshEntitlements()
        let premiumGate = PremiumGate(entitlements: entitlementStore, defaults: defaults)

        let runner = UnusedSourceActionRunner()
        let viewModel = MeViewModel(
            sourceRepository: sourceRepository,
            cacheRepository: cacheRepository,
            progressRepository: progressRepository,
            coverStore: coverStore,
            fetchSearchHistoryUseCase: FetchSearchHistoryUseCase(defaults: defaults),
            saveSearchHistoryUseCase: SaveSearchHistoryUseCase(defaults: defaults),
            fetchBookDetailUseCase: FetchBookDetailUseCase(
                sourceRepository: sourceRepository,
                runner: runner
            ),
            fetchChapterListUseCase: FetchChapterListUseCase(
                sourceRepository: sourceRepository,
                cacheRepository: cacheRepository,
                runner: runner
            ),
            fetchChapterContentUseCase: FetchChapterContentUseCase(
                environment: .current,
                sourceRepository: sourceRepository,
                cacheRepository: cacheRepository,
                runner: runner,
                contentCleaner: ContentCleaner()
            ),
            userDefaults: defaults,
            premiumGate: premiumGate,
            webDAVOperations: webDAVOperations,
            now: now
        )

        let cleanup = {
            defaults.removePersistentDomain(forName: suiteName)
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(
                    at: appSupportDirectory.appendingPathComponent(dbFilename + suffix)
                )
            }
            try? FileManager.default.removeItem(at: coverDirectory)
        }

        return TestFixture(viewModel: viewModel, defaults: defaults, cleanup: cleanup)
    }
}

private actor UploadCounter {
    private(set) var count = 0

    func increment() {
        count += 1
    }
}

private actor AsyncSignal {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        signaled = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    func wait() async {
        if signaled { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}

private struct UnlockedPremiumStoreClient: PremiumStoreClient {
    func loadProducts(ids: [String]) async throws -> [PremiumProductInfo] { [] }

    func currentEntitlements() async -> [PremiumTransactionSnapshot] {
        [PremiumTransactionSnapshot(productID: PremiumProduct.proLifetime.rawValue)]
    }

    func purchase(productID: String) async throws -> PremiumPurchaseOutcome { .cancelled }

    func sync() async throws {}

    func transactionUpdates() -> AsyncStream<PremiumTransactionDelivery> {
        AsyncStream { $0.finish() }
    }
}

private struct UnusedSourceActionRunner: SourceActionRunning {
    private static func unusedError() -> Error {
        ReaderError.storageFailure("unused in WebDAV sync test")
    }

    func runSearch(
        source: NormalizedBookSource,
        keyword: String,
        page: Int
    ) async throws -> ([SearchBookItem], SourceRunReport) {
        throw Self.unusedError()
    }

    func runBookWorld(
        source: NormalizedBookSource,
        category: String,
        filterKey: String?,
        filterValue: String?,
        extraFilters: [String: String],
        actionOverride: NormalizedSourceAction?,
        pageIndex: Int
    ) async throws -> ([SearchBookItem], SourceRunReport) {
        throw Self.unusedError()
    }

    func runBookDetail(
        source: NormalizedBookSource,
        inputURL: String,
        book: [String: String]
    ) async throws -> (BookDetailModel, SourceRunReport) {
        throw Self.unusedError()
    }

    func runChapterList(
        source: NormalizedBookSource,
        inputURL: String,
        book: [String: String],
        runPreUpdateJs: Bool
    ) async throws -> ([ChapterItem], SourceRunReport) {
        throw Self.unusedError()
    }

    func runChapterContent(
        source: NormalizedBookSource,
        inputURL: String,
        maxPageCount: Int,
        nextChapterURL: String?,
        chapterTitle: String?,
        book: [String: String]
    ) async throws -> (ChapterContentModel, SourceRunReport) {
        throw Self.unusedError()
    }

    func runChapterReviews(
        source: NormalizedBookSource,
        chapterURL: String,
        title: String?,
        nextChapterURL: String?
    ) async throws -> ([LegadoChapterReviewItem], SourceRunReport) {
        throw Self.unusedError()
    }
}
