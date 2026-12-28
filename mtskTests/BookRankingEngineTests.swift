import XCTest
@testable import mtsk

final class BookRankingEngineTests: XCTestCase {
    private func makeItem(
        _ index: Int,
        category: String,
        weight: Int = 10,
        sourceID: String = "test-source",
        bookName: String? = nil,
        author: String? = nil,
        cover: String? = nil,
        desc: String? = nil,
        status: String? = "连载",
        wordCount: String? = nil
    ) -> SearchBookItem {
        SearchBookItem(
            sourceID: sourceID,
            sourceName: "测试书源",
            sourceType: "text",
            weight: weight,
            bookName: bookName ?? "测试书 \(index)",
            author: author ?? "作者 \(index % 3)",
            detailUrl: "https://example.test/book/\(index)",
            url: nil,
            cover: cover,
            desc: desc,
            category: category,
            status: status,
            lastChapterTitle: nil,
            wordCount: wordCount
        )
    }

    /// 单题材全源搜索即使命中大量候选，也不能因多样性打散而只展示前 2 本。
    func testSingleGenreDoesNotTruncateByDiversity() {
        let candidates = (0..<20).map { makeItem($0, category: "玄幻", weight: 50 - $0) }
        var profile = UserTasteProfile()
        profile.genreWeights = ["玄幻": 5.0]
        profile.representativeTitles = ["已读书"]

        let result = BookRankingEngine.rank(
            candidates: candidates,
            profile: profile,
            excludedTitles: [],
            dismissedIDs: [],
            limit: 60
        )
        XCTAssertEqual(result.count, 20)
        XCTAssertEqual(Set(result.map(\.item.id)).count, 20)
    }

    /// 跨题材时同题材连续不超过 2 本，且保留全部候选不重复。
    func testCrossGenreDiversityCapsConsecutiveAtTwo() {
        let candidates = (0..<6).map { makeItem($0, category: "玄幻", weight: 80 - $0) }
            + (6..<12).map { makeItem($0, category: "科幻", weight: 70 - ($0 - 6)) }
        var profile = UserTasteProfile()
        profile.genreWeights = ["玄幻": 6.0, "科幻": 2.0]
        profile.representativeTitles = ["已读书"]

        let result = BookRankingEngine.rank(
            candidates: candidates,
            profile: profile,
            excludedTitles: [],
            dismissedIDs: [],
            limit: 60
        )
        XCTAssertEqual(result.count, 12)
        XCTAssertEqual(Set(result.map(\.item.id)).count, 12)
        var streak = 0
        var lastGenre: String?
        for entry in result {
            if entry.genre == lastGenre { streak += 1 } else { streak = 1; lastGenre = entry.genre }
            XCTAssertLessThanOrEqual(streak, 2, "同题材连续超过 2 本：\(entry.item.bookName)")
        }
    }

    /// 无画像时退化为稳定的热度榜单排序。
    func testNoProfileFallsBackToHotRanking() {
        let candidates = [
            makeItem(0, category: "玄幻", weight: 10),
            makeItem(1, category: "科幻", weight: 99),
            makeItem(2, category: "历史", weight: 50)
        ]
        let result = BookRankingEngine.rank(
            candidates: candidates,
            profile: nil,
            excludedTitles: [],
            dismissedIDs: [],
            limit: 10
        )
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.first?.item.bookName, "测试书 1")
        XCTAssertEqual(result.last?.item.bookName, "测试书 0")
    }

    /// 曝光多次未点击的书被衰减，点击过的不罚，冷却后恢复。
    func testExposureDecayAndCooldown() {
        let now = Date()
        let stale = makeItem(0, category: "玄幻", weight: 60, bookName: "常曝光", author: "甲")
        let fresh = makeItem(1, category: "科幻", weight: 50, bookName: "新面孔", author: "乙")
        var feedback = RecommendationFeedback.empty
        feedback.exposures[BookRankingEngine.feedbackKey(for: stale)] =
            RecommendationExposure(count: 5, lastExposedAt: now, clicked: false)

        let decayed = BookRankingEngine.rank(
            candidates: [stale, fresh], profile: nil, excludedTitles: [], dismissedIDs: [],
            limit: 10, feedback: feedback, now: now
        )
        XCTAssertEqual(decayed.first?.item.bookName, "新面孔")

        feedback.exposures[BookRankingEngine.feedbackKey(for: stale)]?.clicked = true
        let clicked = BookRankingEngine.rank(
            candidates: [stale, fresh], profile: nil, excludedTitles: [], dismissedIDs: [],
            limit: 10, feedback: feedback, now: now
        )
        XCTAssertEqual(clicked.first?.item.bookName, "常曝光")

        feedback.exposures[BookRankingEngine.feedbackKey(for: stale)] =
            RecommendationExposure(count: 5, lastExposedAt: now.addingTimeInterval(-60 * 86_400), clicked: false)
        let cooled = BookRankingEngine.rank(
            candidates: [stale, fresh], profile: nil, excludedTitles: [], dismissedIDs: [],
            limit: 10, feedback: feedback, now: now
        )
        let staleScore = cooled.first { $0.item.bookName == "常曝光" }?.score ?? 0
        let freshScore = cooled.first { $0.item.bookName == "新面孔" }?.score ?? 0
        XCTAssertEqual(staleScore, freshScore, accuracy: 0.1)
    }

    /// 不感兴趣产生作者 / 题材级负权重，30 天后疲劳消退。
    func testNegativeFeedbackFatigue() {
        let now = Date()
        var profile = UserTasteProfile()
        profile.genreWeights = ["玄幻": 5.0]
        profile.representativeTitles = ["已读书"]
        let disliked = makeItem(0, category: "玄幻", weight: 50, bookName: "同作者新书", author: "讨厌的作者")
        let other = makeItem(1, category: "玄幻", weight: 50, bookName: "别人新书", author: "其他作者")
        var feedback = RecommendationFeedback.empty
        feedback.negativeAuthors["讨厌的作者"] = now

        let result = BookRankingEngine.rank(
            candidates: [disliked, other], profile: profile, excludedTitles: [], dismissedIDs: [],
            limit: 10, feedback: feedback, now: now
        )
        XCTAssertEqual(result.first?.item.bookName, "别人新书")

        feedback.negativeAuthors["讨厌的作者"] = now.addingTimeInterval(-31 * 86_400)
        let recovered = BookRankingEngine.rank(
            candidates: [disliked, other], profile: profile, excludedTitles: [], dismissedIDs: [],
            limit: 10, feedback: feedback, now: now
        )
        let dislikedScore = recovered.first { $0.item.bookName == "同作者新书" }?.score ?? 0
        let otherScore = recovered.first { $0.item.bookName == "别人新书" }?.score ?? 0
        XCTAssertEqual(dislikedScore, otherScore, accuracy: 0.3)
    }

    /// 同书跨源去重：只保留一条，合并 origins 并标注多源可读，优先完整元数据。
    func testCrossSourceDeduplication() {
        let poor = makeItem(0, category: "玄幻", weight: 90, sourceID: "src-a", bookName: "同名书", author: "作者甲")
        let rich = makeItem(
            1, category: "玄幻", weight: 10, sourceID: "src-b", bookName: "同名书", author: "作者甲",
            cover: "https://example.test/cover.jpg", desc: "完整简介"
        )
        let result = BookRankingEngine.rank(
            candidates: [poor, rich], profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.item.sourceID, "src-b")
        XCTAssertEqual(result.first?.item.originCount, 2)
        XCTAssertTrue(result.first?.reason.contains("2 个书源可读") ?? false)
    }

    /// 质量与新鲜度：完整元数据 + 完结 + 字数适中者排在裸条目之前。
    func testQualityAndFreshnessBoost() {
        let bare = makeItem(0, category: "玄幻", weight: 50, bookName: "裸条目", author: "甲", status: "暂停更新")
        let rich = makeItem(
            1, category: "科幻", weight: 50, bookName: "完整条目", author: "乙",
            cover: "https://example.test/c.jpg", desc: "简介", status: "已完结", wordCount: "200万字"
        )
        let result = BookRankingEngine.rank(
            candidates: [bare, rich], profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10
        )
        XCTAssertEqual(result.first?.item.bookName, "完整条目")
    }

    /// 作者多样性衰减：同作者霸榜时其他作者的书被提前。
    func testAuthorDiversityDecay() {
        let prolific = (0..<4).map {
            makeItem($0, category: "玄幻", weight: 100 - $0, sourceID: "src-\($0)", bookName: "高产书 \($0)", author: "高产作者")
        }
        let other = makeItem(9, category: "科幻", weight: 60, sourceID: "src-x", bookName: "他人书", author: "其他作者")
        let result = BookRankingEngine.rank(
            candidates: prolific + [other], profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10
        )
        XCTAssertEqual(result.count, 5)
        let otherIndex = result.firstIndex { $0.item.bookName == "他人书" } ?? 99
        XCTAssertLessThanOrEqual(otherIndex, 2, "同作者衰减未生效，他人书位置 \(otherIndex)")
    }

    /// 配额混排：个性化占一半、探索位有标注且不被个性化挤掉。
    func testQuotaMixReservesExploreSlots() {
        let personalized = (0..<10).map {
            makeItem($0, category: "玄幻", weight: 100 - $0, sourceID: "p-\($0)", bookName: "个性书 \($0)", author: "作者P\($0)")
        }
        let popular = (10..<16).map {
            makeItem($0, category: "都市", weight: 60, sourceID: "h-\($0)", bookName: "热门书 \($0)", author: "作者H\($0)")
        }
        let explore = (20..<24).map {
            makeItem($0, category: "军事", weight: 10, sourceID: "e-\($0)", bookName: "探索书 \($0)", author: "作者E\($0)")
        }
        var lanes: [String: RecommendationLane] = [:]
        personalized.forEach { lanes[$0.id] = .personalized }
        popular.forEach { lanes[$0.id] = .popular }
        explore.forEach { lanes[$0.id] = .explore }
        let result = BookRankingEngine.rank(
            candidates: personalized + popular + explore,
            profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10, lanes: lanes
        )
        XCTAssertEqual(result.count, 10)
        let exploreInResult = result.filter { lanes[$0.item.id] == .explore }
        XCTAssertEqual(exploreInResult.count, 2, "探索位应占 20%")
        XCTAssertTrue(exploreInResult.allSatisfy { $0.reason.hasPrefix("换个口味") })
        XCTAssertEqual(result.filter { lanes[$0.item.id] == .personalized }.count, 5)
    }

    /// 配额补位：探索为空时其余通道补足到 limit，不提前结束。
    func testQuotaMixFillsWhenExploreEmpty() {
        let personalized = (0..<8).map {
            makeItem($0, category: "玄幻", weight: 100 - $0, sourceID: "p-\($0)", bookName: "个性书 \($0)", author: "作者P\($0)")
        }
        let popular = (10..<18).map {
            makeItem($0, category: "都市", weight: 60, sourceID: "h-\($0)", bookName: "热门书 \($0)", author: "作者H\($0)")
        }
        var lanes: [String: RecommendationLane] = [:]
        personalized.forEach { lanes[$0.id] = .personalized }
        popular.forEach { lanes[$0.id] = .popular }
        let result = BookRankingEngine.rank(
            candidates: personalized + popular,
            profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10, lanes: lanes
        )
        XCTAssertEqual(result.count, 10)
        XCTAssertEqual(Set(result.map(\.item.id)).count, 10)
    }

    /// 配额补位：探索只有 1 本时仍补足到 limit，且探索位保留。
    func testQuotaMixFillsWhenExploreShort() {
        let personalized = (0..<8).map {
            makeItem($0, category: "玄幻", weight: 100 - $0, sourceID: "p-\($0)", bookName: "个性书 \($0)", author: "作者P\($0)")
        }
        let popular = (10..<18).map {
            makeItem($0, category: "都市", weight: 60, sourceID: "h-\($0)", bookName: "热门书 \($0)", author: "作者H\($0)")
        }
        let explore = [makeItem(20, category: "军事", weight: 10, sourceID: "e-0", bookName: "探索书 0", author: "作者E0")]
        var lanes: [String: RecommendationLane] = [:]
        personalized.forEach { lanes[$0.id] = .personalized }
        popular.forEach { lanes[$0.id] = .popular }
        explore.forEach { lanes[$0.id] = .explore }
        let result = BookRankingEngine.rank(
            candidates: personalized + popular + explore,
            profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10, lanes: lanes
        )
        XCTAssertEqual(result.count, 10)
        XCTAssertEqual(result.filter { lanes[$0.item.id] == .explore }.count, 1)
    }

    /// 缺桶场景：只有个性化一路时也补足到 limit；池不足时返回全部。
    func testQuotaMixSingleLaneFillsToLimit() {
        let personalized = (0..<12).map {
            makeItem($0, category: "玄幻", weight: 100 - $0, sourceID: "p-\($0)", bookName: "个性书 \($0)", author: "作者P\($0)")
        }
        var lanes: [String: RecommendationLane] = [:]
        personalized.forEach { lanes[$0.id] = .personalized }
        let result = BookRankingEngine.rank(
            candidates: personalized,
            profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10, lanes: lanes
        )
        XCTAssertEqual(result.count, 10)
        let short = BookRankingEngine.rank(
            candidates: Array(personalized.prefix(4)),
            profile: nil, excludedTitles: [], dismissedIDs: [], limit: 10, lanes: lanes
        )
        XCTAssertEqual(short.count, 4)
    }

    /// 题材打散不丢候选：6 本 A + 6 本 B、limit=12 时全部保留且同题材连续不超过 2 本。
    func testScatterKeepsAllCandidates() {
        let candidates = (0..<6).map {
            makeItem($0, category: "玄幻", weight: 100 - $0, sourceID: "a-\($0)", bookName: "玄幻书 \($0)", author: "作者A\($0)")
        } + (6..<12).map {
            makeItem($0, category: "科幻", weight: 90 - ($0 - 6), sourceID: "b-\($0)", bookName: "科幻书 \($0)", author: "作者B\($0)")
        }
        let result = BookRankingEngine.rank(
            candidates: candidates, profile: nil, excludedTitles: [], dismissedIDs: [], limit: 12
        )
        XCTAssertEqual(result.count, 12)
        XCTAssertEqual(Set(result.map(\.item.id)).count, 12)
        var streak = 0
        var lastGenre: String?
        for entry in result {
            if entry.genre == lastGenre { streak += 1 } else { streak = 1; lastGenre = entry.genre }
            XCTAssertLessThanOrEqual(streak, 2, "同题材连续超过 2 本：\(entry.item.bookName)")
        }
    }

    /// 固定顺序回归（复审意见）：排序后候选为 AAAAAABBBBBB 时，前段贪心会把 A
    /// 耗尽、尾部连续 4 本 B；带剩余量前瞻的选择应输出连续不超过 2 本。
    /// 直接构造排序后候选，绕开热度 / jitter，保证顺序固定。
    func testScatterLookaheadAvoidsTailStreak() {
        let genres = Array(repeating: "玄幻", count: 6) + Array(repeating: "科幻", count: 6)
        let sorted = genres.enumerated().map { index, genre in
            RecommendedBook(
                item: makeItem(index, category: genre, sourceID: "s-\(index)", bookName: "书 \(index)", author: "作者\(index)"),
                score: Double(100 - index),
                reason: "测试",
                genre: genre,
                mediaKind: .text
            )
        }
        let result = BookRankingEngine.selectScattered(sorted, limit: 12)
        XCTAssertEqual(result.count, 12)
        XCTAssertEqual(Set(result.map(\.item.id)).count, 12)
        // A=玄幻、B=科幻：期望 AABAABABBABB，尾部不再连续 4 本 B。
        let pattern = result.map { $0.genre == "玄幻" ? "A" : "B" }.joined()
        XCTAssertEqual(pattern, "AABAABABBABB")
    }

    /// 配额混排后连续检查：交错输出尾部同题材连续 3 本、但保留配额与数量
    /// 存在可行重排时，最终输出应修正为连续不超过 2 本且配额不变。
    func testQuotaMixFinalOutputScattered() {
        // 排序后顺序（权重递减固定）：P/H/E 三路交错取书后尾部为 AAA。
        // 通道内顺序：个性化 AAAAA、热门 BBAA、探索 BBB（A=玄幻、B=科幻），
        // 交错输出 ABBABBAABAAA 尾部连续 3 本 A，总量 A7/B5 存在可行重排。
        let layout: [(lane: RecommendationLane, category: String)] = [
            (.personalized, "玄幻"), (.popular, "科幻"), (.explore, "科幻"),
            (.personalized, "玄幻"), (.popular, "科幻"), (.explore, "科幻"),
            (.personalized, "玄幻"), (.popular, "玄幻"), (.explore, "科幻"),
            (.personalized, "玄幻"), (.popular, "玄幻"), (.personalized, "玄幻")
        ]
        var lanes: [String: RecommendationLane] = [:]
        let candidates = layout.enumerated().map { index, entry in
            let item = makeItem(
                index, category: entry.category, weight: 200 - index * 10,
                sourceID: "q-\(index)", bookName: "配额书 \(index)", author: "作者Q\(index)"
            )
            lanes[item.id] = entry.lane
            return item
        }
        // 只保留热度信号且无 jitter，排序顺序由权重固定。
        var weights = BookRankingWeights()
        weights.genre = 0
        weights.author = 0
        weights.media = 0
        weights.heat = 1
        weights.originCount = 0
        weights.jitterPersonalized = 0
        weights.jitterPlain = 0
        weights.quality = 0
        weights.freshness = 0
        let result = BookRankingEngine.rank(
            candidates: candidates, profile: nil, excludedTitles: [], dismissedIDs: [],
            limit: 12, weights: weights, lanes: lanes
        )
        XCTAssertEqual(result.count, 12)
        XCTAssertEqual(Set(result.map(\.item.id)).count, 12)
        // 配额不变：个性化 5 / 热门 4 / 探索 3。
        XCTAssertEqual(result.filter { lanes[$0.item.id] == .personalized }.count, 5)
        XCTAssertEqual(result.filter { lanes[$0.item.id] == .popular }.count, 4)
        XCTAssertEqual(result.filter { lanes[$0.item.id] == .explore }.count, 3)
        var streak = 0
        var lastGenre: String?
        for entry in result {
            if entry.genre == lastGenre { streak += 1 } else { streak = 1; lastGenre = entry.genre }
            XCTAssertLessThanOrEqual(streak, 2, "配额混排后同题材连续超过 2 本：\(entry.item.bookName)")
        }
    }

    /// 冷启动分层：无历史走热门+探索，少量历史种子扩展，丰富历史个性化两路。
    func testColdStartTiersAndRoutes() {
        let cold = RecommendationKeywordPlanner.planRoutes(
            profile: nil, historyKeywords: [], historyCount: 0, rotation: 0
        )
        XCTAssertFalse(cold.contains { $0.lane == .personalized })
        XCTAssertTrue(cold.contains { $0.lane == .explore })

        var profile = UserTasteProfile()
        profile.genreWeights = ["玄幻": 5.0]
        profile.authorWeights = ["某作者": 3.0]
        profile.representativeTitles = ["种子书"]
        let seed = RecommendationKeywordPlanner.planRoutes(
            profile: profile, historyKeywords: [], historyCount: 2, rotation: 0
        )
        XCTAssertTrue(seed.contains { $0.lane == .personalized && $0.keyword == "种子书" })

        let full = RecommendationKeywordPlanner.planRoutes(
            profile: profile, historyKeywords: [], historyCount: 30, rotation: 0
        )
        XCTAssertEqual(full.filter { $0.lane == .personalized }.count, 2)
        XCTAssertTrue(full.contains { $0.keyword == "某作者" })
        // 探索题材不得是画像已有题材。
        XCTAssertFalse(full.contains { $0.lane == .explore && $0.keyword == "玄幻" })
    }

    /// 多标签置信度：分类命中强于简介命中，单字关键词不再误判。
    func testGenreMultiLabelConfidence() {
        let matches = BookRecommendationGenre.match(category: "玄幻修真", description: "都市背景的爱情故事")
        XCTAssertEqual(matches.first?.name, "玄幻")
        XCTAssertEqual(matches.first?.confidence ?? 0, 1.0, accuracy: 0.001)
        // 简介弱命中置信度低于分类命中。
        let urban = matches.first { $0.name == "都市" }
        XCTAssertNotNil(urban)
        XCTAssertLessThan(urban?.confidence ?? 1, 1.0)
        // 单字「道/唐」不再误判仙侠/历史。
        XCTAssertNil(BookRecommendationGenre.match(category: "道德经解读", description: nil).first?.name)
        XCTAssertNil(BookRecommendationGenre.match(category: "唐诗三百首", description: nil).first?.name)
        XCTAssertEqual(BookRecommendationGenre.match(category: "唐朝历史", description: nil).first?.name, "历史")
    }

    /// 本地分类画像：无候选池时也能靠本地分类建题材权重（反查仅作兜底）。
    func testLocalCategoryProfileWithoutCandidates() async {
        // 画像构建依赖统计与历史仓库，此处以引擎侧等价路径验证：
        // 本地分类经多标签匹配后应产生可打分的题材权重。
        let matches = BookRecommendationGenre.match(category: "仙侠修真")
        XCTAssertTrue(matches.contains { $0.name == "仙侠" && $0.confidence >= 0.9 })
        var profile = UserTasteProfile()
        for match in matches {
            profile.genreWeights[match.name, default: 0] += 4.0 * match.confidence
        }
        let item = makeItem(0, category: "仙侠", weight: 10, bookName: "同类书", author: "乙")
        let other = makeItem(1, category: "军事", weight: 10, bookName: "异类书", author: "丙")
        let result = BookRankingEngine.rank(
            candidates: [other, item], profile: profile, excludedTitles: [], dismissedIDs: [], limit: 10
        )
        XCTAssertEqual(result.first?.item.bookName, "同类书")
    }
}
