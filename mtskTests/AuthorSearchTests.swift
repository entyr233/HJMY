import Foundation
import XCTest
@testable import mtsk

final class AuthorSearchTests: XCTestCase {
    func testSearchableAuthorQueryNormalizationAndInvalidAuthors() {
        let invalidInputs: [String?] = [
            nil, "", "   \n ", "未知", "未知作者", "佚名", "无", "unknown", "NONE", "作者：未知作者", "作者:  ", "---"
        ]
        for raw in invalidInputs {
            XCTAssertNil(SearchBooksUseCase.searchableAuthorQuery(raw), "Expected nil for \(String(describing: raw))")
        }

        XCTAssertEqual(SearchBooksUseCase.searchableAuthorQuery("  爱潜水的乌贼  "), "爱潜水的乌贼")
        XCTAssertEqual(SearchBooksUseCase.searchableAuthorQuery("作者： 爱潜水的乌贼 "), "爱潜水的乌贼")
        XCTAssertEqual(SearchBooksUseCase.searchableAuthorQuery(" 作 者 : J.K. Rowling "), "J.K. Rowling")
        XCTAssertEqual(SearchBooksUseCase.searchableAuthorQuery("白著"), "白著")
        XCTAssertEqual(SearchBooksUseCase.searchableAuthorQuery("A · B"), "A · B")
    }

    func testAuthorContainsSkipsXBSPrefilterInBatchAndSingleSourceRetry() async throws {
        let s1 = Self.makeSource(alias: "s1", name: "源一", sourceURL: "https://s1.example")
        let s2 = Self.makeSource(alias: "s2", name: "源二", sourceURL: "https://s2.example")
        let repo = AuthorSearchSourceRepo(sources: [s1, s2])
        let gate = AuthorSearchGate()
        let runner = AuthorSearchRunner(gate: gate)
        let useCase = SearchBooksUseCase(
            environment: .current,
            sourceRepository: repo,
            runner: runner,
            deduplicator: SearchResultDeduplicator()
        )

        await gate.configure("s1", items: [
            ("合作作品", "J.K. Rowling / Co-Author", "/coop"),
            ("同名干扰", "Someone Else", "/other")
        ])
        await gate.configure("s2", items: [
            ("代表作", "作者：J.K. Rowling", "/main"),
            ("合作作品", "J.K. Rowling / Co-Author", "/coop2")
        ])

        // 1. Batch search in .authorContains skips XBS keyword pre-filter while preserving exact raw keyword and ranking exact author first.
        let batchResponse = try await useCase.execute(
            keyword: "J.K. Rowling",
            scope: .all,
            resultFilter: .authorContains
        )
        let batchFlagS1 = await gate.observedFilterEnabled("s1")
        let batchFlagS2 = await gate.observedFilterEnabled("s2")
        let batchKeywordS1 = await gate.observedKeyword("s1")
        XCTAssertEqual(batchFlagS1, false)
        XCTAssertEqual(batchFlagS2, false)
        XCTAssertEqual(batchKeywordS1, "J.K. Rowling")
        XCTAssertTrue(batchResponse.hasMore)
        XCTAssertEqual(batchResponse.items.map(\.bookName), ["代表作", "合作作品"])

        // 2. Single-source retry in .authorContains also skips XBS pre-filter, while .containsKeyword and .exactMatch keep it enabled.
        _ = try await useCase.executeSingleSource(sourceID: "s1", keyword: "J.K. Rowling", resultFilter: .authorContains)
        let singleAuthorFlag = await gate.observedFilterEnabled("s1")
        XCTAssertEqual(singleAuthorFlag, false)

        _ = try await useCase.executeSingleSource(sourceID: "s1", keyword: "代表作", resultFilter: .noFilter)
        let singleNoFilterFlag = await gate.observedFilterEnabled("s1")
        XCTAssertEqual(singleNoFilterFlag, false)

        _ = try await useCase.executeSingleSource(sourceID: "s1", keyword: "代表作", resultFilter: .containsKeyword)
        let singleContainsFlag = await gate.observedFilterEnabled("s1")
        XCTAssertEqual(singleContainsFlag, true)

        _ = try await useCase.execute(keyword: "代表作", scope: .all, resultFilter: .exactMatch)
        let batchExactFlag = await gate.observedFilterEnabled("s2")
        XCTAssertEqual(batchExactFlag, true)
    }

    @MainActor
    func testTemporaryAuthorSearchSessionIsolatesPreferencesAndPreservesHistoryAndBookshelfKeys() async throws {
        let suite = "author-search-isolation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(SearchSourceTypeFilter.comic.rawValue, forKey: "search_filterSourceT")
        defaults.set(SearchResultFilterMode.exactMatch.rawValue, forKey: "search_filterResultT")

        let s1 = Self.makeSource(alias: "s1", name: "源一", sourceURL: "https://s1.example")
        let repo = AuthorSearchSourceRepo(sources: [s1])
        let gate = AuthorSearchGate()
        await gate.configure("s1", items: [
            ("诡秘之主", "爱潜水的乌贼", "/lotm"),
            ("宿命之环", "作者：爱潜水的乌贼", "/coi")
        ])
        let runner = AuthorSearchRunner(gate: gate)
        let useCase = SearchBooksUseCase(
            environment: .current,
            sourceRepository: repo,
            runner: runner,
            deduplicator: SearchResultDeduplicator(),
            userDefaults: defaults
        )
        let fetchHistory = FetchSearchHistoryUseCase(defaults: defaults)
        let saveHistory = SaveSearchHistoryUseCase(defaults: defaults)
        let logger = AppLogger()

        let parentVM = SearchViewModel(
            searchBooksUseCase: useCase,
            fetchSearchHistoryUseCase: fetchHistory,
            saveSearchHistoryUseCase: saveHistory,
            userDefaults: defaults,
            logger: logger,
            sessionMode: .standard
        )
        parentVM.keyword = "原有书名"

        let authorVM = SearchViewModel(
            searchBooksUseCase: useCase,
            fetchSearchHistoryUseCase: fetchHistory,
            saveSearchHistoryUseCase: saveHistory,
            userDefaults: defaults,
            logger: logger,
            sessionMode: .temporaryAuthor
        )

        // 1. Temporary session starts with all sources + authorContains, ignoring stored global prefs.
        XCTAssertEqual(authorVM.sourceTypeFilter, .all)
        XCTAssertEqual(authorVM.scope, .all)
        XCTAssertEqual(authorVM.resultFilterMode, .authorContains)
        XCTAssertFalse(authorVM.refreshFilterPreferences())

        // 2. Local edits inside temporary author session never overwrite UserDefaults or parent standard VM.
        authorVM.setSourceTypeFilter(.text)
        XCTAssertEqual(authorVM.sourceTypeFilter, .text)
        XCTAssertEqual(authorVM.scope, .type(.text))
        authorVM.setScope(.type(.audio))
        XCTAssertEqual(authorVM.scope, .type(.audio))
        authorVM.setScope(.all)
        XCTAssertEqual(authorVM.scope, .all)
        authorVM.setResultFilterMode(.noFilter)
        XCTAssertEqual(authorVM.resultFilterMode, .noFilter)

        XCTAssertEqual(defaults.string(forKey: "search_filterSourceT"), SearchSourceTypeFilter.comic.rawValue)
        XCTAssertEqual(defaults.string(forKey: "search_filterResultT"), SearchResultFilterMode.exactMatch.rawValue)
        XCTAssertEqual(parentVM.sourceTypeFilter, .comic)
        XCTAssertEqual(parentVM.scope, .type(.comic))
        XCTAssertEqual(parentVM.resultFilterMode, .exactMatch)

        // 3. Running author search updates authorVM, writes deduplicated history, marks bookshelf items, and leaves parentVM untouched.
        authorVM.setResultFilterMode(.authorContains)
        authorVM.keyword = "爱潜水的乌贼"
        await authorVM.search()

        XCTAssertEqual(authorVM.results.map(\.bookName), ["诡秘之主", "宿命之环"])
        XCTAssertEqual(parentVM.keyword, "原有书名")
        XCTAssertTrue(parentVM.results.isEmpty)
        XCTAssertTrue(parentVM.reports.isEmpty)
        XCTAssertEqual(fetchHistory.execute().map(\.keyword), ["爱潜水的乌贼"])

        let shelfItem = BookshelfItemViewData(
            bookID: "s1::/lotm",
            sourceID: "s1",
            sourceType: "text",
            detailURL: "https://s1.example/lotm",
            title: "诡秘之主",
            author: "爱潜水的乌贼",
            coverURL: nil,
            localCoverPath: nil,
            progressText: "",
            chapterURL: "",
            chapterTitle: "",
            chapterIndex: 0,
            cachedChapters: nil,
            isUpdatePaused: false,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        authorVM.updateBookshelfKeys(from: [shelfItem])
        let matched = try XCTUnwrap(authorVM.results.first(where: { $0.bookName == "诡秘之主" }))
        let unmatched = try XCTUnwrap(authorVM.results.first(where: { $0.bookName == "宿命之环" }))
        XCTAssertTrue(authorVM.isInBookshelf(matched))
        XCTAssertFalse(authorVM.isInBookshelf(unmatched))
    }
}

private actor AuthorSearchGate {
    private var behaviors: [String: [(title: String, author: String?, detailPath: String)]] = [:]
    private var filterFlags: [String: Bool] = [:]
    private var keywords: [String: String] = [:]

    func configure(_ sourceID: String, items: [(title: String, author: String?, detailPath: String)]) {
        behaviors[sourceID] = items
    }

    func observedFilterEnabled(_ sourceID: String) -> Bool? {
        filterFlags[sourceID]
    }

    func observedKeyword(_ sourceID: String) -> String? {
        keywords[sourceID]
    }

    func execute(source: NormalizedBookSource, keyword: String) -> ([SearchBookItem], SourceRunReport) {
        filterFlags[source.alias] = XBSSearchKeywordFilter.isEnabled
        keywords[source.alias] = keyword
        let rawItems = behaviors[source.alias] ?? []
        let items = rawItems.map { entry in
            SearchBookItem(
                sourceID: source.alias,
                sourceName: source.sourceName,
                sourceType: "text",
                weight: 0,
                bookName: entry.title,
                author: entry.author,
                detailUrl: "https://\(source.alias).example\(entry.detailPath)",
                url: "https://\(source.alias).example\(entry.detailPath)",
                cover: nil,
                desc: nil,
                category: nil,
                status: nil,
                lastChapterTitle: "最新章",
                wordCount: nil
            )
        }
        let report = SourceRunReport(
            sourceID: source.alias,
            sourceName: source.sourceName,
            actionID: "searchBook",
            success: true,
            runtimeEngine: "legado",
            requestURL: nil,
            message: nil,
            elapsedMs: 10
        )
        return (items, report)
    }
}

private struct AuthorSearchRunner: SourceActionRunning {
    let gate: AuthorSearchGate

    func runSearch(source: NormalizedBookSource, keyword: String, page: Int) async throws -> ([SearchBookItem], SourceRunReport) {
        await gate.execute(source: source, keyword: keyword)
    }

    func runBookWorld(source: NormalizedBookSource, category: String, filterKey: String?, filterValue: String?, extraFilters: [String: String], actionOverride: NormalizedSourceAction?, pageIndex: Int) async throws -> ([SearchBookItem], SourceRunReport) {
        throw ReaderError.storageFailure("unused")
    }

    func runBookDetail(source: NormalizedBookSource, inputURL: String, book: [String: String]) async throws -> (BookDetailModel, SourceRunReport) {
        throw ReaderError.storageFailure("unused")
    }

    func runChapterList(source: NormalizedBookSource, inputURL: String, book: [String: String], runPreUpdateJs: Bool) async throws -> ([ChapterItem], SourceRunReport) {
        throw ReaderError.storageFailure("unused")
    }

    func runChapterContent(source: NormalizedBookSource, inputURL: String, maxPageCount: Int, nextChapterURL: String?, chapterTitle: String?, book: [String: String]) async throws -> (ChapterContentModel, SourceRunReport) {
        throw ReaderError.storageFailure("unused")
    }

    func runChapterReviews(source: NormalizedBookSource, chapterURL: String, title: String?, nextChapterURL: String?) async throws -> ([LegadoChapterReviewItem], SourceRunReport) {
        throw ReaderError.storageFailure("unused")
    }
}

private actor AuthorSearchSourceRepo: SourceRepositoryProtocol {
    private let sources: [StoredSource]
    init(sources: [StoredSource]) { self.sources = sources }
    func upsert(_ storedSource: StoredSource) async throws -> Bool { true }
    func fetchAll() async throws -> [StoredSource] { sources }
    func fetchEnabled() async throws -> [StoredSource] { sources.filter(\.normalized.isEnabled) }
    func fetchEnabledForExecution() async throws -> [StoredSource] { sources.filter(\.normalized.isEnabled) }
    func fetchSource(alias: String) async throws -> StoredSource? { sources.first { $0.alias == alias } }
    func resolveExecutionSource(alias: String) async throws -> StoredSource? { sources.first { $0.alias == alias } }
    func disableSource(_ alias: String) async throws {}
    func deleteSource(_ alias: String) async throws {}
}

private extension AuthorSearchTests {
    static func makeSource(alias: String, name: String, sourceURL: String) -> StoredSource {
        let searchAction = SourceAction(
            actionID: "searchBook", parserID: "Legado", host: nil, httpHeaders: nil, validConfig: nil,
            responseFormatType: "json", responseDecryptType: nil, jsParser: nil, requestInfo: "",
            list: nil, bookName: nil, title: nil, detailUrl: nil, url: nil, author: nil, cover: nil,
            desc: nil, cat: nil, status: nil, lastChapterTitle: nil, updateTime: nil, chapterListUrl: nil,
            content: nil, nextPageUrl: nil, moreKeys: nil
        )
        let normSearch = NormalizedSourceAction(
            actionID: "searchBook", parserID: "Legado", host: "", httpHeaders: [:], validConfig: nil,
            responseFormatType: "json", responseDecryptType: nil, jsParser: nil, requestInfo: "",
            list: nil, bookName: nil, title: nil, detailUrl: nil, url: nil, author: nil, cover: nil,
            desc: nil, cat: nil, status: nil, lastChapterTitle: nil, updateTime: nil, chapterListUrl: nil,
            content: nil, nextPageUrl: nil, moreKeys: [:]
        )
        let bookSource = BookSource(
            sourceName: name, sourceUrl: sourceURL, sourceGroup: nil, sourceType: "text",
            enable: 1, weight: "0", miniAppVersion: nil, lastModifyTime: nil, httpHeaders: nil,
            searchBook: searchAction, bookDetail: searchAction, chapterList: searchAction,
            chapterContent: searchAction, bookWorld: nil, legadoSource: nil, loginUrl: nil
        )
        let normalized = NormalizedBookSource(
            alias: alias, sourceName: name, sourceUrl: sourceURL, sourceType: "text",
            isEnabled: true, weight: 0, miniAppVersion: nil, lastModifyTime: nil, httpHeaders: [:],
            searchBook: normSearch, bookDetail: normSearch, chapterList: normSearch,
            chapterContent: normSearch, bookWorld: [:], ruleEngine: "legado", legadoSource: nil
        )
        return StoredSource(
            alias: alias, rawJSON: "{}", importedAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000), source: bookSource, normalized: normalized
        )
    }
}
