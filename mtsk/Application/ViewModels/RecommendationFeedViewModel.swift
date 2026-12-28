import Foundation
import Combine

extension SearchBookItem {
    /// 刮削到的元数据合并回条目：只补缺失字段，不覆盖已有值。
    func mergingScrapedMetadata(
        cover: String?,
        desc: String?,
        category: String?,
        status: String?,
        lastChapterTitle: String?
    ) -> SearchBookItem {
        SearchBookItem(
            sourceID: sourceID,
            sourceName: sourceName,
            sourceType: sourceType,
            weight: weight,
            bookName: bookName,
            author: author,
            detailUrl: detailUrl,
            detailRequestUrl: detailRequestUrl,
            url: url,
            cover: Self.nonEmpty(cover) ?? self.cover,
            desc: Self.nonEmpty(desc) ?? self.desc,
            category: Self.nonEmpty(category) ?? self.category,
            status: Self.nonEmpty(status) ?? self.status,
            lastChapterTitle: Self.nonEmpty(lastChapterTitle) ?? self.lastChapterTitle,
            wordCount: wordCount,
            origins: origins,
            infoHtml: infoHtml
        )
    }

    /// 替换封面（用于把缩略图地址升级为超清大图）。
    func withCover(_ newCover: String?) -> SearchBookItem {
        SearchBookItem(
            sourceID: sourceID,
            sourceName: sourceName,
            sourceType: sourceType,
            weight: weight,
            bookName: bookName,
            author: author,
            detailUrl: detailUrl,
            detailRequestUrl: detailRequestUrl,
            url: url,
            cover: newCover ?? cover,
            desc: desc,
            category: category,
            status: status,
            lastChapterTitle: lastChapterTitle,
            wordCount: wordCount,
            origins: origins,
            infoHtml: infoHtml
        )
    }

    func mergingMissingMetadata(from other: SearchBookItem) -> SearchBookItem {
        mergingScrapedMetadata(
            cover: other.cover,
            desc: other.desc,
            category: other.category,
            status: other.status,
            lastChapterTitle: other.lastChapterTitle
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}

/// 全源搜索推荐页的数据编排：画像 → 关键词规划 → 全源聚合搜索（流式）→ 端侧排序 → 元数据刮削。
/// 所有计算都在本机完成；画像与不感兴趣记录只写 UserDefaults，不上传。
@MainActor
final class RecommendationFeedViewModel: ObservableObject {
    @Published private(set) var feed: [RecommendedBook] = []
    @Published private(set) var isWorking = false
    @Published private(set) var statusText = ""
    @Published private(set) var progressText = ""
    @Published private(set) var lastError: String?
    @Published private(set) var scrapedIDs: Set<String> = []
    @Published private(set) var scrapingDone = 0
    @Published private(set) var scrapingTotal = 0
    @Published private(set) var profile: UserTasteProfile?
    @Published private(set) var activeKeywords: [String] = []
    @Published private(set) var searchedSourceCount = 0
    @Published var enabled: Bool = BookRecommendationPreference.isEnabled
    @Published var hasSeenConsent: Bool = BookRecommendationPreference.hasSeenConsent
    @Published private(set) var dismissedIDs: Set<String> = BookRecommendationPreference.dismissedBookIDs

    @Published var mediaFilter: RecommendationMediaFilter = .all {
        didSet {
            guard oldValue != mediaFilter else { return }
            publishFeed()
        }
    }

    private let searchBooksUseCase: SearchBooksUseCase
    private let fetchBookDetailUseCase: FetchBookDetailUseCase
    private let fetchSearchHistoryUseCase: FetchSearchHistoryUseCase
    private let readingStatsRepository: any ReadingStatsRepositoryProtocol
    private let logger: AppLogger
    private let sourceRepository: SourceRepositoryProtocol
    private let fetchChapterListUseCase: FetchChapterListUseCase
    private let historyViewModel: ReadingHistoryViewModel
    private let bookmarkRepository: (any BookmarkRepositoryProtocol)?
    private let annotationRepository: (any BookAnnotationRepositoryProtocol)?
    private let categoryRepository: (any BookCategoryRepositoryProtocol)?

    private var candidates: [String: SearchBookItem] = [:]
    /// 候选的召回通道（个性化优先于热门/探索），供配额混排与探索理由标注。
    private var candidateLanes: [String: RecommendationLane] = [:]
    private var runtimeKinds: [String: String] = [:]
    private var batchSeed = 0
    private var keywordRotation = 0
    private var targetSourceCount = 0
    private var completedSourceCount = 0
    private var loadedOnce = false
    private var runID = 0
    private var activeTask: Task<Void, Never>?
    private var primaryLane: RecommendationLane = .popular

    /// 由装配层显式注入所需依赖，避免 ViewModel 直接依赖整个 DependencyContainer（M02 模块边界）。
    init(
        searchBooksUseCase: SearchBooksUseCase,
        fetchBookDetailUseCase: FetchBookDetailUseCase,
        fetchSearchHistoryUseCase: FetchSearchHistoryUseCase,
        readingStatsRepository: any ReadingStatsRepositoryProtocol,
        logger: AppLogger,
        sourceRepository: SourceRepositoryProtocol,
        fetchChapterListUseCase: FetchChapterListUseCase,
        progressRepository: ReadingHistoryRepositoryProtocol,
        localBookLibrary: LocalBookLibrary,
        bookmarkRepository: (any BookmarkRepositoryProtocol)? = nil,
        annotationRepository: (any BookAnnotationRepositoryProtocol)? = nil,
        categoryRepository: (any BookCategoryRepositoryProtocol)? = nil
    ) {
        self.searchBooksUseCase = searchBooksUseCase
        self.fetchBookDetailUseCase = fetchBookDetailUseCase
        self.fetchSearchHistoryUseCase = fetchSearchHistoryUseCase
        self.readingStatsRepository = readingStatsRepository
        self.logger = logger
        self.sourceRepository = sourceRepository
        self.fetchChapterListUseCase = fetchChapterListUseCase
        self.bookmarkRepository = bookmarkRepository
        self.annotationRepository = annotationRepository
        self.categoryRepository = categoryRepository
        self.historyViewModel = ReadingHistoryViewModel(
            progressRepository: progressRepository,
            sourceRepository: sourceRepository,
            localBookLibrary: localBookLibrary
        )
    }

    // MARK: - 生命周期与用户操作

    func onAppear() {
        guard !loadedOnce else { return }
        loadedOnce = true
        reload(advanceKeyword: false)
    }

    func refresh() {
        reload(advanceKeyword: false)
    }

    func nextBatch() {
        reload(advanceKeyword: true)
    }

    func enablePersonalization() {
        BookRecommendationPreference.hasSeenConsent = true
        BookRecommendationPreference.isEnabled = true
        hasSeenConsent = true
        enabled = true
        keywordRotation = 0
        reload(advanceKeyword: false)
    }

    func declinePersonalization() {
        BookRecommendationPreference.hasSeenConsent = true
        BookRecommendationPreference.isEnabled = false
        hasSeenConsent = true
        enabled = false
        reload(advanceKeyword: false)
    }

    func clearProfile() {
        BookRecommendationPreference.clearProfile()
        // 本地分类缓存一并清空（经仓库层异步执行，不阻塞清除与回退榜单）。
        if let categoryRepository {
            Task { try? await categoryRepository.clearAll() }
        }
        enabled = false
        profile = nil
        dismissedIDs = []
        keywordRotation = 0
        reload(advanceKeyword: false)
    }

    func dismiss(_ entry: RecommendedBook) {
        BookRecommendationPreference.dismiss(entry.item.id)
        BookRecommendationPreference.dismiss(entry.item.searchResultID)
        BookRecommendationPreference.dismiss(BookRankingEngine.normalized(entry.item.bookName))
        dismissedIDs = BookRecommendationPreference.dismissedBookIDs
        // 负反馈升级：同作者 / 同题材 30 天疲劳降权（与画像同一授权，未开启不记录）。
        if enabled {
            RecommendationFeedbackStore.recordNegative(author: entry.item.author, genre: entry.genre)
        }
        publishFeed()
    }

    /// 本次会话已计曝光的书，避免流式重排反复计数；换一批 / 刷新后重新计。
    private var exposedKeysThisSession: Set<String> = []

    /// 页面曝光回流：仅授权个性化时记录，曝光多次未点将在后续排序中衰减。
    func recordExposures(_ entries: [RecommendedBook]) {
        guard enabled else { return }
        let keys = entries.map { BookRankingEngine.feedbackKey(for: $0.item) }
            .filter { !exposedKeysThisSession.contains($0) }
        guard !keys.isEmpty else { return }
        exposedKeysThisSession.formUnion(keys)
        RecommendationFeedbackStore.recordExposures(keys: keys)
    }

    /// 点击回流：点过的书不再受曝光衰减惩罚。
    func recordClick(_ entry: RecommendedBook) {
        guard enabled else { return }
        RecommendationFeedbackStore.recordClick(key: BookRankingEngine.feedbackKey(for: entry.item))
    }

    /// 推荐页视口日志：用于定位宽度溢出类布局问题。
    func logViewport(width: CGFloat, height: CGFloat, topInset: CGFloat) {
        logger.log("[recommend] viewport width=\(Int(width)) height=\(Int(height)) topInset=\(Int(topInset)) enabled=\(enabled) filter=\(mediaFilter.rawValue) feed=\(feed.count)", category: "page")
    }

    // MARK: - 搜索进度回调（由观察者转发）

    func handleSearchStarted(targetSourceCount: Int, runID: Int) {
        guard runID == self.runID else { return }
        self.targetSourceCount = targetSourceCount
        completedSourceCount = 0
        searchedSourceCount = max(searchedSourceCount, targetSourceCount)
        progressText = String(localized: "已搜索 0/\(targetSourceCount) 个书源")
    }

    func handleSearchProgress(items: [SearchBookItem], completed: Int, runID: Int) {
        guard runID == self.runID else { return }
        completedSourceCount = max(completedSourceCount, completed)
        merge(items, lane: primaryLane)
        publishFeed()
        let total = max(targetSourceCount, completedSourceCount)
        progressText = String(localized: "已搜索 \(completedSourceCount)/\(total) 个书源 · 已发现 \(feed.count) 本")
    }

    // MARK: - 主流程

    private func reload(advanceKeyword: Bool) {
        exposedKeysThisSession = []
        activeTask?.cancel()
        if advanceKeyword {
            keywordRotation += 1
            batchSeed += 1
        }
        runID += 1
        let id = runID
        activeTask = Task { [weak self] in
            await self?.runPipeline(id: id)
        }
    }

    private func runPipeline(id: Int) async {
        isWorking = true
        lastError = nil
        scrapedIDs = []
        scrapingDone = 0
        scrapingTotal = 0
        completedSourceCount = 0
        targetSourceCount = 0
        progressText = ""
        defer {
            if id == runID {
                isWorking = false
                statusText = ""
            }
        }

        if historyViewModel.items.isEmpty {
            await historyViewModel.load(limit: 200)
        }
        guard id == runID, !Task.isCancelled else { return }

        // 1. 端侧画像（只在用户开启个性化后构建）
        if enabled {
            let built = await BookTasteProfileBuilder.build(
                stats: readingStatsRepository,
                history: historyViewModel,
                candidates: Array(candidates.values),
                engagement: await engagementSignals(),
                localCategories: await loadLocalCategories()
            )
            guard id == runID, !Task.isCancelled else { return }
            profile = built
        } else {
            profile = nil
        }

        // 2. 多路召回规划：个性化 / 热门 / 换口味三通道，冷启动分层决定配比
        let historyKeywords = fetchSearchHistoryUseCase.execute().map(\.keyword)
        let routes = RecommendationKeywordPlanner.planRoutes(
            profile: enabled ? profile : nil,
            historyKeywords: historyKeywords,
            historyCount: enabled ? historyViewModel.items.count : 0,
            rotation: keywordRotation
        )
        let keywords = routes.map(\.keyword)
        activeKeywords = keywords
        logger.log("[recommend] pipeline routes=\(routes.map { "\($0.lane.rawValue):\($0.keyword)" }.joined(separator: "|")) personalized=\(enabled) candidates=\(candidates.count)", category: "diagnostic")
        guard let primaryRoute = routes.first else {
            lastError = String(localized: "暂无可用的推荐关键词")
            publishFeed()
            return
        }

        // 3. 主关键词：全源聚合搜索（流式，边搜边出）
        let primary = primaryRoute.keyword
        primaryLane = primaryRoute.lane
        statusText = String(localized: "正在全源搜索「\(primary)」…")
        let observer = RecommendationSearchObserver(owner: self, runID: id)
        let searchStartedAt = ProcessInfo.processInfo.systemUptime
        do {
            let response = try await searchBooksUseCase.execute(
                keyword: primary,
                scope: .all,
                resultFilter: .noFilter,
                page: 1,
                observer: observer
            )
            guard id == runID, !Task.isCancelled else { return }
            merge(response.items, lane: primaryRoute.lane)
            publishFeed()
            let ms = Int((ProcessInfo.processInfo.systemUptime - searchStartedAt) * 1000)
            logger.log("[recommend] search keyword=\(primary) targets=\(response.targetSourceCount) items=\(response.items.count) feed=\(feed.count) ms=\(ms)", category: "diagnostic")
            logFeedSnapshot(tag: "primary")
            progressText = String(localized: "已搜索 \(max(completedSourceCount, response.sourceReports.count))/\(max(targetSourceCount, response.targetSourceCount)) 个书源 · 已发现 \(feed.count) 本")
        } catch is CancellationError {
            return
        } catch {
            guard id == runID else { return }
            if feed.isEmpty { lastError = error.localizedDescription }
        }

        // 4. 补充关键词：串行补量，结果到了就并入重排
        for route in routes.dropFirst() {
            let keyword = route.keyword
            guard id == runID, !Task.isCancelled else { return }
            statusText = String(localized: "正在全源补充搜索「\(keyword)」…")
            let supplementStartedAt = ProcessInfo.processInfo.systemUptime
            if let response = try? await searchBooksUseCase.execute(
                keyword: keyword,
                scope: .all,
                resultFilter: .noFilter,
                page: 1
            ) {
                guard id == runID, !Task.isCancelled else { return }
                merge(response.items, lane: route.lane)
                publishFeed()
                let ms = Int((ProcessInfo.processInfo.systemUptime - supplementStartedAt) * 1000)
                logger.log("[recommend] search keyword=\(keyword) items=\(response.items.count) feed=\(feed.count) ms=\(ms)", category: "diagnostic")
            }
        }

        // 5. 元数据刮削：给轮播与首屏卡片补封面 / 简介 / 分类 / 状态
        guard id == runID, !Task.isCancelled else { return }
        await scrapeMissingMetadata(id: id)
        guard id == runID else { return }
        logFeedSnapshot(tag: "final")
    }

    /// 本地分类读取（仅授权个性化时参与画像）；失败回退空表走候选池反查。
    private func loadLocalCategories() async -> [String: String] {
        guard let categoryRepository else { return [:] }
        return (try? await categoryRepository.fetchAll()) ?? [:]
    }

    /// 分类回填：搜索/刮削拿到分类即写入本地表，下次画像构建免候选池反查。
    /// 仅授权个性化时记录，与画像同一授权；写入失败静默（下次再回填）。
    private func backfillLocalCategory(_ item: SearchBookItem) {
        guard enabled, let categoryRepository,
              let category = item.category?.trimmingCharacters(in: .whitespacesAndNewlines),
              !category.isEmpty else { return }
        let key = BookRankingEngine.feedbackKey(for: item)
        Task { try? await categoryRepository.save(bookKey: key, category: category) }
    }

    /// 强正信号聚合（仅授权个性化时调用）：笔记 > 书签 > 划线 > 阅读进度，按成本分级封顶。
    /// 键为归一化书名，与画像构建对齐；书架分组无历史条目字段可达，未纳入。
    private func engagementSignals() async -> [String: Double] {
        var signals: [String: Double] = [:]
        func add(_ title: String, _ value: Double, cap: Double) {
            let key = BookRankingEngine.normalized(title)
            guard !key.isEmpty else { return }
            signals[key] = min(cap, (signals[key] ?? 0) + value)
        }
        if let bookmarkRepository, let bookmarks = try? await bookmarkRepository.fetchAll() {
            for bookmark in bookmarks { add(bookmark.bookTitle, 0.15, cap: 0.6) }
        }
        if let annotationRepository, let annotations = try? await annotationRepository.fetchAll() {
            let titleByBookID = Dictionary(
                historyViewModel.items.compactMap { item in item.onlineBookID.map { ($0, item.title) } },
                uniquingKeysWith: { first, _ in first }
            )
            for annotation in annotations {
                guard let title = titleByBookID[annotation.bookID] else { continue }
                let hasNote = !(annotation.noteText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                add(title, hasNote ? 0.3 : 0.1, cap: 0.9)
            }
        }
        for item in historyViewModel.items {
            // 阅读进度摘要形如「已读 45%」时按进度小幅加权，读得越深信号越强。
            if let percent = Self.progressPercent(item.progressSummary), percent > 0 {
                add(item.title, 0.3 * percent, cap: 1.2)
            }
        }
        return signals
    }

    private static func progressPercent(_ summary: String) -> Double? {
        guard let range = summary.range(of: "%") else { return nil }
        let digits = summary[..<range.lowerBound].reversed().prefix(while: { $0.isNumber || $0 == "." })
        guard let value = Double(String(digits.reversed())), value > 0 else { return nil }
        return min(1.0, value / 100.0)
    }

    /// 推荐结果快照日志：条数、媒介分布、封面来源与可解释理由，便于线上定位文案 / 封面问题。
    private func logFeedSnapshot(tag: String) {
        let kinds = Dictionary(grouping: feed, by: \.mediaKind).mapValues(\.count)
        let kindText = kinds.map { "\($0.key.rawValue):\($0.value)" }.sorted().joined(separator: ",")
        let withCover = feed.filter { !($0.item.cover ?? "").isEmpty }.count
        let withDesc = feed.filter { !($0.item.desc ?? "").isEmpty }.count
        logger.log("[recommend] snapshot tag=\(tag) feed=\(feed.count) kinds=\(kindText) withCover=\(withCover) withDesc=\(withDesc) scraped=\(scrapedIDs.count)", category: "diagnostic")
        for entry in feed.prefix(3) {
            logger.log("[recommend] top title=\(entry.item.bookName) kind=\(entry.mediaKind.rawValue) source=\(entry.item.sourceName) reason=\(entry.reason) cover=\(entry.item.cover ?? "nil")", category: "diagnostic")
        }
    }

    // MARK: - 候选合并与排序

    private func merge(_ items: [SearchBookItem], lane: RecommendationLane = .popular) {
        for raw in items {
            let item = raw.withCover(RecommendationCoverURL.upscale(raw.cover))
            // 通道归属：个性化路命中的书不被后续热门/探索路降级。
            if candidateLanes[item.id] != .personalized {
                candidateLanes[item.id] = lane
            }
            backfillLocalCategory(item)
            if let existing = candidates[item.id] {
                candidates[item.id] = existing.mergingMissingMetadata(from: item)
            } else {
                candidates[item.id] = item
            }
            recordRuntimeKind(for: item)
        }
    }

    private func recordRuntimeKind(for item: SearchBookItem, extraURLs: [String?] = []) {
        let urls: [String?] = [item.detailUrl, item.detailRequestUrl, item.url] + extraURLs
        guard let kind = BookRuntimeKindStore.shared.sourceType(
            sourceID: item.sourceID,
            bookID: nil,
            urls: urls
        ), !kind.isEmpty else { return }
        runtimeKinds[item.id] = kind
    }

    private func publishFeed() {
        var excluded = Set(profile?.recentBookTitles ?? [])
        for item in historyViewModel.items {
            excluded.insert(BookRankingEngine.normalized(item.title))
        }
        // 反馈快照仅在授权个性化时参与排序；书源评分来自既有换源评分存储。
        var feedback = RecommendationFeedback.empty
        if enabled {
            feedback = RecommendationFeedbackStore.load()
            for sourceID in Set(candidates.values.map(\.sourceID)) {
                let score = SourceScoreStore.shared.sourceScore(origin: sourceID)
                if score != 0 { feedback.sourceScores[sourceID] = score }
            }
        }
        feed = BookRankingEngine.rank(
            candidates: Array(candidates.values),
            profile: enabled ? profile : nil,
            excludedTitles: excluded,
            dismissedIDs: dismissedIDs,
            mediaFilter: mediaFilter,
            seed: batchSeed,
            limit: 60,
            runtimeKinds: runtimeKinds,
            feedback: feedback,
            lanes: candidateLanes
        )
    }

    // MARK: - 元数据刮削

    private func scrapeMissingMetadata(id: Int) async {
        let pending = feed.prefix(12).filter { entry in
            let item = entry.item
            let lacksCover = (item.cover ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let lacksDesc = (item.desc ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let lacksCategory = (item.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return (lacksCover || lacksDesc || lacksCategory) && !scrapedIDs.contains(item.id)
        }
        guard !pending.isEmpty else {
            logger.log("[recommend] scrape skipped pending=0 scraped=\(scrapedIDs.count)", category: "diagnostic")
            return
        }
        logger.log("[recommend] scrape begin pending=\(pending.count)", category: "diagnostic")
        scrapingTotal = pending.count
        scrapingDone = 0
        statusText = String(localized: "正在补全高清封面与简介…")

        let batchSize = 3
        var index = 0
        while index < pending.count {
            guard id == runID, !Task.isCancelled else { return }
            let slice = pending[index..<min(index + batchSize, pending.count)].map(\.item)
            let enriched = await withTaskGroup(of: SearchBookItem?.self) { group -> [SearchBookItem] in
                for item in slice {
                    group.addTask { [weak self] in
                        guard let self else { return nil }
                        return await self.scrape(item)
                    }
                }
                var results: [SearchBookItem] = []
                for await result in group {
                    if let result { results.append(result) }
                }
                return results
            }
            guard id == runID, !Task.isCancelled else { return }
            for item in enriched {
                candidates[item.id] = item
                backfillLocalCategory(item)
                scrapedIDs.insert(item.id)
                recordRuntimeKind(for: item)
            }
            scrapingDone = min(pending.count, index + slice.count)
            if !enriched.isEmpty {
                publishFeed()
            }
            index += batchSize
        }
        logger.log("[recommend] scrape done success=\(scrapedIDs.count) total=\(pending.count)", category: "diagnostic")
    }

    /// 单本刮削：抓详情页补封面 / 简介 / 分类 / 状态；8 秒超时放弃，不拖慢整页。
    private func scrape(_ item: SearchBookItem) async -> SearchBookItem? {
        await withTaskGroup(of: SearchBookItem?.self) { group in
            group.addTask { @MainActor [weak self] in
                guard let self else { return nil }
                guard let output = try? await self.fetchBookDetailUseCase.execute(
                    sourceID: item.sourceID,
                    detailURL: item.detailUrl,
                    book: SourceProbeBookContext.search(item)
                ) else { return nil }
                let detail = output.0
                let tocURL = (detail.chapterListUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                // 聚合源（书山 / 晴天 / 知秋等）的听书、漫画按书在目录脚本里改写 book.type：
                // 只有目录规则写了 book.type 的源才会补跑一次开头探测，把类型记进 BookRuntimeKindStore。
                if !tocURL.isEmpty {
                    let searchContext = SourceProbeBookContext.search(item)
                    let bookContext = SourceProbeBookContext.catalog(searchContext, detail: detail, chapterListURL: tocURL)
                    let urls: [String?] = [detail.chapterListUrl, detail.url, item.detailUrl, item.url, item.detailRequestUrl]
                    await BookMediaTypeAutoResolver(
                        sourceRepository: self.sourceRepository,
                        fetchChapterListUseCase: self.fetchChapterListUseCase
                    ).detectScriptDeclaredTypeIfNeeded(
                        sourceID: item.sourceID,
                        bookID: nil,
                        urls: urls,
                        chapterListURL: tocURL,
                        bookContext: bookContext
                    )
                    self.recordRuntimeKind(for: item, extraURLs: [detail.url, detail.chapterListUrl])
                }
                let merged = item.mergingScrapedMetadata(
                    cover: RecommendationCoverURL.upscale(detail.cover),
                    desc: detail.desc,
                    category: detail.category,
                    status: detail.status,
                    lastChapterTitle: detail.lastChapterTitle
                )
                return merged == item ? nil : merged
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// 把 SearchBooksUseCase 的进度回调转发回 @MainActor 的视图模型；带 runID 过滤过期会话。
private final class RecommendationSearchObserver: SearchProgressObserver, @unchecked Sendable {
    private weak var owner: RecommendationFeedViewModel?
    private let runID: Int

    init(owner: RecommendationFeedViewModel, runID: Int) {
        self.owner = owner
        self.runID = runID
    }

    func searchStarted(targetSourceCount: Int) async {
        let owner = self.owner
        let runID = self.runID
        await owner?.handleSearchStarted(targetSourceCount: targetSourceCount, runID: runID)
    }

    func searchProgressUpdated(_ items: [SearchBookItem], reports: [SourceRunReport]) async {
        let owner = self.owner
        let runID = self.runID
        await owner?.handleSearchProgress(items: items, completed: reports.count, runID: runID)
    }

    func searchProgressUpdated(_ items: [SearchBookItem], rawItems: [SearchBookItem], reports: [SourceRunReport]) async {
        let owner = self.owner
        let runID = self.runID
        await owner?.handleSearchProgress(items: items, completed: reports.count, runID: runID)
    }

    func searchFinished(isEmpty: Bool, hasMore: Bool) async {}
    func searchCancelled(reason: String?) async {}
}
