//
//  LocalBackupCoordinator.swift
//  mtsk
//
//  本地选择性备份与恢复协调器：
//  - 统计 21 项真实数量、体积与读取失败状态；
//  - 按需采集已勾选模块写入 `.mtskarchive` 单文件容器（读取失败立即终止，不生成残缺成功包）；
//  - 调用 `LocalBackupRestorePlanBuilder` 统一适配与预览三种备份格式；
//  - 调用 `LocalBackupModuleWriter` 执行单路径写入与部分失败报告。
//  纯 Foundation + CryptoKit，不依赖 SwiftUI / UIKit / DependencyContainer / LibArchiveKit。
//

import Foundation
import CryptoKit
import CoreFoundation

// MARK: - 数据与报告模型

struct LocalBackupExportInventory: Sendable {
    let descriptors: [LocalBackupItemDescriptor]
    let failedReasons: [String]

    init(descriptors: [LocalBackupItemDescriptor], failedReasons: [String] = []) {
        self.descriptors = descriptors
        self.failedReasons = failedReasons
    }

    var selectableIDs: Set<LocalBackupItemID> {
        Set(descriptors.filter(\.isSelectable).map(\.id))
    }

    var hasLoadFailures: Bool {
        !failedReasons.isEmpty
    }

    func descriptor(for id: LocalBackupItemID) -> LocalBackupItemDescriptor {
        descriptors.first(where: { $0.id == id })
            ?? LocalBackupItemDescriptor(id: id, isSelectable: false, unavailableReason: String(localized: "当前无可用数据"))
    }
}

enum LocalBackupSourceFormat: Equatable, Sendable {
    case archive
    case legacyBackup(category: BackupContentCategory?)
    case legacyLocalBooksZip

    var displayName: String {
        switch self {
        case .archive:
            return String(localized: "组合备份文件")
        case .legacyBackup(let category):
            if let category {
                return String(localized: "旧版\(category.title)备份")
            }
            return String(localized: "旧版完整备份")
        case .legacyLocalBooksZip:
            return String(localized: "旧版本地书库 ZIP")
        }
    }
}

enum LocalBackupSearchHistoryRestoreMode: Equatable, Sendable {
    case none
    case replace(count: Int)
    case clear
    case merge(count: Int)
}

/// 已通过完整性校验的恢复快照；关闭恢复流程后必须调用 `cleanup()` 释放临时目录。
final class PreparedLocalBackupRestore: Identifiable, @unchecked Sendable {
    let id = UUID()
    let fileName: String
    let exportedAt: Date
    let sourceFormat: LocalBackupSourceFormat
    let descriptors: [LocalBackupItemDescriptor]
    let normalized: NormalizedLocalBackupData
    let archive: ValidatedLocalBackupArchive?
    let legacyLocalBooksStagingURL: URL?
    private let stagingDirectoryToCleanup: URL?
    private let lock = NSLock()
    private var didCleanUp = false

    var searchHistoryMode: LocalBackupSearchHistoryRestoreMode {
        normalized.searchHistoryMode
    }

    var availableIDs: Set<LocalBackupItemID> {
        Set(descriptors.filter(\.isSelectable).map(\.id))
    }

    init(
        fileName: String,
        exportedAt: Date,
        sourceFormat: LocalBackupSourceFormat,
        descriptors: [LocalBackupItemDescriptor],
        normalized: NormalizedLocalBackupData,
        archive: ValidatedLocalBackupArchive? = nil,
        legacyLocalBooksStagingURL: URL? = nil,
        stagingDirectoryToCleanup: URL? = nil
    ) {
        self.fileName = fileName
        self.exportedAt = exportedAt
        self.sourceFormat = sourceFormat
        self.descriptors = descriptors
        self.normalized = normalized
        self.archive = archive
        self.legacyLocalBooksStagingURL = legacyLocalBooksStagingURL
        self.stagingDirectoryToCleanup = stagingDirectoryToCleanup
    }

    func cleanup() {
        lock.lock()
        let shouldClean = !didCleanUp
        didCleanUp = true
        lock.unlock()
        guard shouldClean else { return }
        archive?.cleanup()
        if let legacyLocalBooksStagingURL {
            try? FileManager.default.removeItem(at: legacyLocalBooksStagingURL)
        }
        if let stagingDirectoryToCleanup {
            try? FileManager.default.removeItem(at: stagingDirectoryToCleanup)
        }
    }

    deinit {
        cleanup()
    }
}

struct LocalBackupRestoreImpactItem: Identifiable, Equatable, Sendable {
    let id = UUID()
    let title: String
    let detail: String
    let isWarning: Bool

    init(title: String, detail: String, isWarning: Bool = false) {
        self.title = title
        self.detail = detail
        self.isWarning = isWarning
    }
}

struct LocalBackupRestoreImpactPreview: Equatable, Sendable {
    let selectedNames: [String]
    let impacts: [LocalBackupRestoreImpactItem]
}

struct LocalBackupRestoreReport: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case completed
        case partial
        case skipped
        case failed
    }

    var outcome: Outcome = .completed
    var writtenItemCount: Int = 0
    var skippedItemCount: Int = 0
    var summaryLines: [String] = []
    var warnings: [String] = []
    var missingFontNames: [String] = []
    var conflictingFontNames: [String] = []
    var skippedMissingBookItems: Int = 0
    var skippedMissingSubscriptionArticles: Int = 0
    var failedItems: [String] = []

    mutating func finalizeOutcome() {
        let hasIssues = !failedItems.isEmpty
            || !missingFontNames.isEmpty
            || !conflictingFontNames.isEmpty
            || skippedMissingBookItems > 0
            || skippedMissingSubscriptionArticles > 0
        if !failedItems.isEmpty && writtenItemCount == 0 {
            outcome = .failed
        } else if hasIssues {
            outcome = writtenItemCount > 0 ? .partial : .skipped
        } else if writtenItemCount == 0 {
            outcome = .skipped
        } else {
            outcome = .completed
        }
    }

    var headline: String {
        switch outcome {
        case .completed: return String(localized: "恢复完成")
        case .partial: return String(localized: "部分完成")
        case .skipped: return String(localized: "无需更新或已跳过")
        case .failed: return String(localized: "恢复未完成")
        }
    }

    var formattedMessage: String {
        var parts: [String] = []
        if !summaryLines.isEmpty {
            parts.append(summaryLines.joined(separator: "\n"))
        }
        if !warnings.isEmpty {
            parts.append(warnings.joined(separator: "\n"))
        }
        if !failedItems.isEmpty {
            parts.append(String(localized: "失败项：\(failedItems.joined(separator: "、"))"))
        }
        return parts.isEmpty ? headline : parts.joined(separator: "\n\n")
    }
}

// MARK: - 协调器

@MainActor
final class LocalBackupCoordinator {
    private let sourceRepository: any SourceRepositoryProtocol
    private let progressRepository: any ProgressRepositoryProtocol
    private let bookDataStore: BackupBookDataStore?
    private let fetchSearchHistoryUseCase: FetchSearchHistoryUseCase
    private let saveSearchHistoryUseCase: SaveSearchHistoryUseCase
    private let localLibrary: LocalBookLibrary?
    private let userDefaults: UserDefaults
    private let appearanceLibrary: ReaderAppearanceLibrary?
    private let premiumGate: PremiumGate?
    private let appLogger: AppLogger?
    private let rssStoreFactory: @MainActor (UserDefaults) -> RSSSubscriptionStore
    private let deviceClass: ReaderLayoutPreset.DeviceClass?

    init(
        sourceRepository: any SourceRepositoryProtocol,
        progressRepository: any ProgressRepositoryProtocol,
        bookDataStore: BackupBookDataStore?,
        fetchSearchHistoryUseCase: FetchSearchHistoryUseCase,
        saveSearchHistoryUseCase: SaveSearchHistoryUseCase,
        localLibrary: LocalBookLibrary?,
        userDefaults: UserDefaults = .standard,
        appearanceLibrary: ReaderAppearanceLibrary? = nil,
        premiumGate: PremiumGate? = nil,
        appLogger: AppLogger? = nil,
        rssStoreFactory: @escaping @MainActor (UserDefaults) -> RSSSubscriptionStore = { RSSSubscriptionStore(userDefaults: $0) },
        deviceClass: ReaderLayoutPreset.DeviceClass? = nil
    ) {
        self.sourceRepository = sourceRepository
        self.progressRepository = progressRepository
        self.bookDataStore = bookDataStore
        self.fetchSearchHistoryUseCase = fetchSearchHistoryUseCase
        self.saveSearchHistoryUseCase = saveSearchHistoryUseCase
        self.localLibrary = localLibrary
        self.userDefaults = userDefaults
        self.appearanceLibrary = appearanceLibrary ?? (userDefaults === UserDefaults.standard ? .shared : nil)
        self.premiumGate = premiumGate
        self.appLogger = appLogger
        self.rssStoreFactory = rssStoreFactory
        self.deviceClass = deviceClass
    }

    // MARK: - 1. 导出清单统计（区分真实空集与读取失败）

    func loadExportInventory() async throws -> LocalBackupExportInventory {
        var failedReasons: [String] = []

        func loadResult<T>(_ label: String, _ work: () async throws -> T) async -> Result<T, Error> {
            do {
                return .success(try await work())
            } catch {
                failedReasons.append(String(localized: "\(label)：\(error.localizedDescription)"))
                return .failure(error)
            }
        }

        let sourcesResult = await loadResult(String(localized: "书源")) { try await sourceRepository.fetchSummaries() }
        let progressResult = await loadResult(String(localized: "书架与进度")) {
            let limit = max(50_000, try await progressRepository.count())
            return try await progressRepository.fetchAll(limit: limit)
        }
        let storeUnavailable = ReaderError.storageFailure(String(localized: "数据库不可用"))
        let comicsResult: Result<[ComicReaderLocator], Error> = if let repo = bookDataStore?.comicProgress {
            await loadResult(String(localized: "漫画进度")) { try await repo.fetchAll() }
        } else {
            .failure(storeUnavailable)
        }
        let bookmarksResult: Result<[BookmarkEntry], Error> = if let repo = bookDataStore?.bookmarks {
            await loadResult(String(localized: "书签")) { try await repo.fetchAll() }
        } else {
            .failure(storeUnavailable)
        }
        let annotationsResult: Result<[BookAnnotationEntry], Error> = if let repo = bookDataStore?.annotations {
            await loadResult(String(localized: "划线与笔记")) { try await repo.fetchAll() }
        } else {
            .failure(storeUnavailable)
        }
        let extrasResult: Result<[BookExtraEntry], Error> = if let repo = bookDataStore?.bookExtras {
            await loadResult(String(localized: "书籍扩展资料")) { try await repo.fetchAll() }
        } else {
            .failure(storeUnavailable)
        }
        let localBooksResult: Result<[LocalBook], Error> = if let localLibrary {
            await loadResult(String(localized: "本地书库")) { try await localLibrary.snapshotForBackup() }
        } else {
            .success([])
        }

        let rssStore = rssStoreFactory(userDefaults)
        let rssSubsResult = rssStore.loadSubscriptionsResult()
        if case .failure(let error) = rssSubsResult {
            failedReasons.append(String(localized: "RSS 订阅：\(error.localizedDescription)"))
        }
        let rssArticlesResult = rssStore.loadArticlesResult()
        if case .failure(let error) = rssArticlesResult {
            failedReasons.append(String(localized: "订阅文章：\(error.localizedDescription)"))
        }

        let searchCount = fetchSearchHistoryUseCase.execute().count
        let groups = BookshelfCustomGroups.decode(userDefaults.string(forKey: LocalBackupSettingPartition.bookshelfCustomGroupsKey) ?? "")
        let rawPresetObject = userDefaults.object(forKey: ReaderLayoutPresetStore.storageKey)
        let presetState = ReaderLayoutPresetStore.migrateStoredLibraryIfNeeded(in: userDefaults, migrationSafeArea: nil)
        let globalSplit = hasGlobalAppearanceSplit()

        var validFontCount = 0
        var missingFontCount = 0
        var fontTotalBytes: Int64 = 0
        if let appearanceLibrary {
            for font in appearanceLibrary.fonts {
                if let info = appearanceLibrary.importedFontFileInfo(font) {
                    validFontCount += 1
                    fontTotalBytes += info.bytes
                } else {
                    missingFontCount += 1
                }
            }
        }

        var descriptors: [LocalBackupItemDescriptor] = []

        func appendFailure(_ id: LocalBackupItemID, _ error: Error) {
            descriptors.append(LocalBackupItemDescriptor(
                id: id,
                isSelectable: false,
                unavailableReason: String(localized: "读取失败：\(error.localizedDescription)")
            ))
        }

        func appendCount(_ id: LocalBackupItemID, count: Int, unit: String, emptyReason: String) {
            descriptors.append(LocalBackupItemDescriptor(
                id: id,
                countText: count > 0 ? "\(count) \(unit)" : nil,
                isSelectable: count > 0,
                unavailableReason: count > 0 ? nil : emptyReason
            ))
        }

        // 书架（同时核对在线进度、书籍扩展资料与本地书库读取状态）
        if case .failure(let error) = progressResult {
            appendFailure(.bookshelf, error)
        } else if case .failure(let error) = extrasResult {
            appendFailure(.bookshelf, error)
        } else if case .failure(let error) = localBooksResult {
            appendFailure(.bookshelf, error)
        } else if let progress = try? progressResult.get(),
                  let localBooks = try? localBooksResult.get() {
            var missingCoverCount = 0
            if let localLibrary {
                for book in localBooks {
                    guard let cover = book.customCoverPath else { continue }
                    let bookDir = localLibrary.rootURL.appendingPathComponent(book.id, isDirectory: true)
                    guard let coverURL = try? LocalBookFiles.resource(cover, in: bookDir),
                          FileManager.default.fileExists(atPath: coverURL.path) else {
                        missingCoverCount += 1
                        continue
                    }
                }
            }
            if missingCoverCount > 0 {
                descriptors.append(LocalBackupItemDescriptor(
                    id: .bookshelf,
                    isSelectable: false,
                    unavailableReason: String(localized: "有 \(missingCoverCount) 本本地书自定义封面缺失，无法完整导出")
                ))
            } else {
                let shelfCount = progress.filter(\.isInBookshelf).count
                appendCount(.bookshelf, count: shelfCount + localBooks.count, unit: String(localized: "本"), emptyReason: String(localized: "书架暂无书籍"))
            }
        }

        // 书架分组
        if case .failure(let error) = extrasResult {
            appendFailure(.bookshelfGroups, error)
        } else if case .failure(let error) = localBooksResult {
            appendFailure(.bookshelfGroups, error)
        } else if let extras = try? extrasResult.get(),
                  let localBooks = try? localBooksResult.get() {
            let onlineAssign = extras.filter { !($0.groupID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }.count
            let localAssign = localBooks.filter { !($0.groupID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }.count
            let ok = !groups.isEmpty || onlineAssign + localAssign > 0
            descriptors.append(LocalBackupItemDescriptor(
                id: .bookshelfGroups,
                countText: groups.isEmpty ? nil : String(localized: "\(groups.count) 组"),
                isSelectable: ok,
                unavailableReason: ok ? nil : String(localized: "暂无自定义分组")
            ))
        }

        // 阅读进度
        if case .failure(let error) = progressResult {
            appendFailure(.readingProgress, error)
        } else if case .failure(let error) = comicsResult {
            appendFailure(.readingProgress, error)
        } else if case .failure(let error) = localBooksResult {
            appendFailure(.readingProgress, error)
        } else {
            let online = ((try? progressResult.get()) ?? []).filter { !$0.chapterURL.isEmpty || $0.offset > 0 || $0.locator != nil }.count
            let comic = ((try? comicsResult.get()) ?? []).count
            let local = ((try? localBooksResult.get()) ?? []).filter { $0.lastReadAt != nil || $0.chapterIndex > 0 || $0.progression > 0 }.count
            appendCount(.readingProgress, count: online + comic + local, unit: String(localized: "条"), emptyReason: String(localized: "暂无阅读进度"))
        }

        // 阅读历史
        if case .failure(let error) = progressResult {
            appendFailure(.readingHistory, error)
        } else {
            let count = ((try? progressResult.get()) ?? []).filter { !$0.isInBookshelf }.count
            appendCount(.readingHistory, count: count, unit: String(localized: "条"), emptyReason: String(localized: "暂无未入架的阅读历史"))
        }

        // 书签
        if case .failure(let error) = bookmarksResult {
            appendFailure(.bookmarks, error)
        } else {
            appendCount(.bookmarks, count: ((try? bookmarksResult.get()) ?? []).count, unit: String(localized: "条"), emptyReason: String(localized: "暂无书签"))
        }

        // 划线与笔记
        if case .failure(let error) = annotationsResult {
            appendFailure(.highlights, error)
            appendFailure(.notes, error)
        } else {
            let all = (try? annotationsResult.get()) ?? []
            appendCount(.highlights, count: all.count, unit: String(localized: "处"), emptyReason: String(localized: "暂无划线"))
            appendCount(.notes, count: all.filter(\.hasNote).count, unit: String(localized: "条"), emptyReason: String(localized: "暂无笔记"))
        }

        // 自定义字体
        let fontAvailable = validFontCount > 0 && missingFontCount == 0
        let fontReason: String? = missingFontCount > 0
            ? String(localized: "有 \(missingFontCount) 个字体文件缺失，无法完整导出")
            : (validFontCount == 0 ? String(localized: "未导入自定义字体") : nil)
        descriptors.append(LocalBackupItemDescriptor(
            id: .customFonts,
            countText: validFontCount > 0 ? String(localized: "\(validFontCount) 个") : nil,
            detailText: validFontCount > 0 ? String(localized: "字体文件，共 \(Self.formatBytes(fontTotalBytes))") : nil,
            estimatedBytes: fontTotalBytes,
            hasExactByteSize: fontAvailable,
            isSelectable: fontAvailable,
            unavailableReason: fontReason
        ))

        // 当前排版 / 我的排版方案 / 阅读配色
        let hasLayout = hasAnySettingKey(in: LocalBackupSettingPartition.currentLayoutKeys)
            || globalSplit.dayLayoutJSON != nil || globalSplit.nightLayoutJSON != nil
        descriptors.append(LocalBackupItemDescriptor(
            id: .currentLayout,
            isSelectable: hasLayout,
            unavailableReason: hasLayout ? nil : String(localized: "当前未调整默认排版")
        ))
        if let presetState {
            let presetCount = presetState.customPresets.count
            descriptors.append(LocalBackupItemDescriptor(
                id: .layoutPresets,
                countText: presetCount > 0 ? String(localized: "\(presetCount) 套") : nil,
                isSelectable: true
            ))
        } else if rawPresetObject != nil {
            descriptors.append(LocalBackupItemDescriptor(
                id: .layoutPresets,
                isSelectable: false,
                unavailableReason: String(localized: "个人排版方案数据无法解析")
            ))
        } else {
            descriptors.append(LocalBackupItemDescriptor(
                id: .layoutPresets,
                isSelectable: false,
                unavailableReason: String(localized: "暂无保存的个人排版方案")
            ))
        }
        let hasColors = hasAnySettingKey(in: LocalBackupSettingPartition.readingColorKeys) || globalSplit.colors != nil
        descriptors.append(LocalBackupItemDescriptor(
            id: .readingColors,
            isSelectable: hasColors,
            unavailableReason: hasColors ? nil : String(localized: "当前未自定义阅读配色")
        ))

        // 书源
        if case .failure(let error) = sourcesResult {
            appendFailure(.sources, error)
        } else {
            appendCount(.sources, count: ((try? sourcesResult.get()) ?? []).count, unit: String(localized: "个"), emptyReason: String(localized: "暂无书源"))
        }

        // 搜索历史
        appendCount(.searchHistory, count: searchCount, unit: String(localized: "条"), emptyReason: String(localized: "暂无搜索历史"))

        // RSS
        switch rssSubsResult {
        case .failure(let error):
            appendFailure(.rssSubscriptions, error)
        case .success(let subs):
            appendCount(.rssSubscriptions, count: subs.count, unit: String(localized: "个"), emptyReason: String(localized: "暂无 RSS 订阅"))
        }
        switch rssArticlesResult {
        case .failure(let error):
            appendFailure(.rssArticles, error)
        case .success(let articles):
            appendCount(.rssArticles, count: articles.count, unit: String(localized: "篇"), emptyReason: String(localized: "暂无已保存文章"))
        }

        // 其余设置项
        let simpleSettings: [(LocalBackupItemID, Set<String>, String)] = [
            (.pageTurnAndGestures, LocalBackupSettingPartition.pageTurnAndGestureKeys, String(localized: "当前未调整翻页与手势")),
            (.comicAndAppearanceSettings, LocalBackupSettingPartition.comicAndAppearanceSettingKeys, String(localized: "当前未调整外观与漫画设置")),
            (.bookshelfAndHomeSettings, LocalBackupSettingPartition.bookshelfAndHomeSettingKeys, String(localized: "当前未调整书架与首页设置")),
            (.searchSettings, LocalBackupSettingPartition.searchSettingKeys, String(localized: "当前未调整搜索设置")),
            (.speechSettings, LocalBackupSettingPartition.speechSettingKeys, String(localized: "当前未调整听书设置"))
        ]
        for (itemID, keys, emptyReason) in simpleSettings {
            let exists = hasAnySettingKey(in: keys)
            descriptors.append(LocalBackupItemDescriptor(
                id: itemID,
                isSelectable: exists,
                unavailableReason: exists ? nil : emptyReason
            ))
        }

        let davEndpoint = userDefaults.string(forKey: "webdav.endpoint")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasWebDAV = !davEndpoint.isEmpty
        descriptors.append(LocalBackupItemDescriptor(
            id: .webDAVSettings,
            isSelectable: hasWebDAV,
            unavailableReason: hasWebDAV ? nil : String(localized: "尚未配置 WebDAV 服务器")
        ))

        // 本地书籍原件
        if case .failure(let error) = localBooksResult {
            appendFailure(.localBookOriginals, error)
        } else {
            let localBooks = (try? localBooksResult.get()) ?? []
            var validLocalBooks = 0
            var missingLocalBooks = 0
            var totalBytes: Int64 = 0
            if let localLibrary {
                for book in localBooks {
                    let originalURL = localLibrary.rootURL
                        .appendingPathComponent(book.id, isDirectory: true)
                        .appendingPathComponent(LocalBookArchive.originalName(book))
                    if let size = Self.regularFileBytes(at: originalURL) {
                        validLocalBooks += 1
                        totalBytes += size
                    } else {
                        missingLocalBooks += 1
                    }
                }
            }
            let selectable = validLocalBooks > 0 && missingLocalBooks == 0
            let reason: String? = missingLocalBooks > 0
                ? String(localized: "有 \(missingLocalBooks) 本本地书原文件缺失，无法完整打包")
                : (validLocalBooks == 0 ? String(localized: "未导入本地书籍原件") : nil)
            descriptors.append(LocalBackupItemDescriptor(
                id: .localBookOriginals,
                countText: validLocalBooks > 0 ? String(localized: "\(validLocalBooks) 本") : nil,
                detailText: validLocalBooks > 0 ? String(localized: "EPUB、PDF 和 TXT，共 \(Self.formatBytes(totalBytes))") : nil,
                estimatedBytes: totalBytes,
                hasExactByteSize: selectable,
                isSelectable: selectable,
                unavailableReason: reason
            ))
        }

        return LocalBackupExportInventory(descriptors: descriptors, failedReasons: failedReasons)
    }

    // MARK: - 2. 选择性导出为单个 .mtskarchive（严禁吞掉已选模块的读取错误）

    func exportBackup(selectedItems: Set<LocalBackupItemID>) async throws -> URL {
        try await PremiumBackupAccess.requireExport(using: premiumGate)
        guard !selectedItems.isEmpty else {
            throw LocalBackupArchiveError.emptySelection
        }

        let orderedItems = LocalBackupItemID.allCases.filter { selectedItems.contains($0) }
        var payload = LocalBackupArchivePayload()
        var assets: [LocalBackupAssetFile] = []

        let needsProgress = selectedItems.contains(.bookshelf)
            || selectedItems.contains(.readingProgress)
            || selectedItems.contains(.readingHistory)
        let allProgress: [ReadingProgressEntry]
        if needsProgress {
            let limit = max(50_000, try await progressRepository.count())
            allProgress = try await progressRepository.fetchAll(limit: limit)
        } else {
            allProgress = []
        }

        let needsExtras = selectedItems.contains(.bookshelf) || selectedItems.contains(.bookshelfGroups)
        let allExtras: [BookExtraEntry]
        if needsExtras {
            guard let extrasRepo = bookDataStore?.bookExtras else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "书籍扩展资料仓库不可用，无法导出书架或分组。"))
            }
            allExtras = try await extrasRepo.fetchAll()
        } else {
            allExtras = []
        }

        let needsLocalBooks = selectedItems.contains(.bookshelf)
            || selectedItems.contains(.bookshelfGroups)
            || selectedItems.contains(.readingProgress)
            || selectedItems.contains(.localBookOriginals)
        let localBooks: [LocalBook]
        if needsLocalBooks, let localLibrary {
            localBooks = try await localLibrary.snapshotForBackup()
        } else {
            localBooks = []
        }

        if selectedItems.contains(.bookshelf) {
            let onlineBooks = allProgress.filter(\.isInBookshelf).map {
                BackupShelfBookRecord(
                    bookID: $0.bookID,
                    bookTitle: $0.bookTitle,
                    author: $0.author,
                    coverURL: $0.coverURL,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt
                )
            }
            let onlineExtras = allExtras.map { extra -> BackupShelfBookExtraRecord in
                let safeCover: String? = {
                    guard let cover = extra.customCover?.lowercased(),
                          cover.hasPrefix("http://") || cover.hasPrefix("https://") else {
                        return nil
                    }
                    return extra.customCover
                }()
                return BackupShelfBookExtraRecord(
                    bookID: extra.bookID,
                    customCover: safeCover,
                    customIntro: extra.customIntro,
                    stopUpdate: extra.stopUpdate,
                    totalChapterNum: extra.totalChapterNum,
                    lastCheckTime: extra.lastCheckTime,
                    customTag: extra.customTag,
                    extraJSON: extra.extraJSON
                )
            }
            var localMetadata: [BackupLocalBookShelfMetadataRecord] = []
            for book in localBooks {
                var coverArchivePath: String?
                if let localLibrary, let cover = book.customCoverPath {
                    let bookDir = localLibrary.rootURL.appendingPathComponent(book.id, isDirectory: true)
                    let coverURL = try LocalBookFiles.resource(cover, in: bookDir)
                    guard FileManager.default.fileExists(atPath: coverURL.path) else {
                        throw LocalBackupArchiveError.missingAsset(String(localized: "本地书《\(book.title)》的自定义封面已缺失，无法完整导出书架。"))
                    }
                    let path = "covers/\(book.id)/\(coverURL.lastPathComponent)"
                    assets.append(LocalBackupAssetFile(
                        archivePath: path,
                        sourceURL: coverURL,
                        maximumBytes: 20 * 1024 * 1024
                    ))
                    coverArchivePath = path
                }
                localMetadata.append(BackupLocalBookShelfMetadataRecord(
                    id: book.id,
                    title: book.title,
                    author: book.author,
                    tags: book.tags,
                    introduction: book.introduction,
                    txtChapterPattern: book.txtChapterPattern,
                    txtChapterTitleReplacement: book.txtChapterTitleReplacement,
                    fanjianMode: book.fanjianMode,
                    customCoverArchivePath: coverArchivePath
                ))
            }
            payload.bookshelf = BackupBookshelfPayload(
                onlineBooks: onlineBooks,
                onlineExtras: onlineExtras,
                readingModeOverrideJSON: userDefaults.string(forKey: LocalBackupSettingPartition.bookReadingModeOverrideKey),
                localMetadata: localMetadata
            )
        }

        if selectedItems.contains(.bookshelfGroups) {
            var assignments: [BackupBookGroupAssignment] = []
            for extra in allExtras {
                if let groupID = extra.groupID?.trimmingCharacters(in: .whitespacesAndNewlines), !groupID.isEmpty {
                    assignments.append(BackupBookGroupAssignment(scope: .online, bookID: extra.bookID, groupID: groupID))
                }
            }
            for book in localBooks {
                if let groupID = book.groupID?.trimmingCharacters(in: .whitespacesAndNewlines), !groupID.isEmpty {
                    assignments.append(BackupBookGroupAssignment(scope: .local, bookID: book.id, groupID: groupID))
                }
            }
            payload.bookshelfGroups = BackupBookshelfGroupsPayload(
                customGroupsJSON: userDefaults.string(forKey: LocalBackupSettingPartition.bookshelfCustomGroupsKey),
                assignments: assignments
            )
        }

        if selectedItems.contains(.readingProgress) {
            let online = allProgress.compactMap { entry -> BackupOnlineProgressRecord? in
                guard !entry.chapterURL.isEmpty || entry.offset > 0 || entry.locator != nil else { return nil }
                return BackupOnlineProgressRecord(
                    bookID: entry.bookID,
                    bookTitle: entry.bookTitle,
                    author: entry.author,
                    coverURL: entry.coverURL,
                    chapterURL: entry.chapterURL,
                    chapterTitle: entry.chapterTitle,
                    offset: entry.offset,
                    createdAt: entry.createdAt,
                    updatedAt: entry.updatedAt,
                    locator: entry.locator
                )
            }
            guard let comicRepo = bookDataStore?.comicProgress else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "漫画进度仓库不可用，无法导出阅读进度。"))
            }
            let comics = try await comicRepo.fetchAll()
            let local = localBooks.compactMap { book -> BackupLocalProgressRecord? in
                guard book.lastReadAt != nil || book.chapterIndex > 0 || book.progression > 0 else { return nil }
                return BackupLocalProgressRecord(
                    bookID: book.id,
                    chapterIndex: book.chapterIndex,
                    progression: book.progression,
                    lastReadAt: book.lastReadAt,
                    lastResourcePath: book.lastResourcePath,
                    textOffset: book.textOffset,
                    comicPageOffset: book.comicPageOffset
                )
            }
            payload.readingProgress = BackupReadingProgressPayload(online: online, comic: comics, local: local)
        }

        if selectedItems.contains(.readingHistory) {
            payload.readingHistory = allProgress
                .filter { !$0.isInBookshelf }
                .map {
                    BackupReadingHistoryRecord(
                        bookID: $0.bookID,
                        bookTitle: $0.bookTitle,
                        author: $0.author,
                        coverURL: $0.coverURL,
                        createdAt: $0.createdAt,
                        updatedAt: $0.updatedAt
                    )
                }
        }

        if selectedItems.contains(.bookmarks) {
            guard let bookmarksRepo = bookDataStore?.bookmarks else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "书签仓库不可用，无法导出书签。"))
            }
            payload.bookmarks = try await bookmarksRepo.fetchAll()
        }

        if selectedItems.contains(.highlights) || selectedItems.contains(.notes) {
            guard let annotationsRepo = bookDataStore?.annotations else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "标注仓库不可用，无法导出划线或笔记。"))
            }
            let allAnnotations = try await annotationsRepo.fetchAll()
            if selectedItems.contains(.highlights) {
                payload.highlights = allAnnotations.map(LocalBackupRestorePlanBuilder.makeHighlightRecord(from:))
            }
            if selectedItems.contains(.notes) {
                payload.notes = allAnnotations.compactMap(LocalBackupRestorePlanBuilder.makeNoteRecord(from:))
            }
        }

        if selectedItems.contains(.customFonts) {
            guard let appearanceLibrary else {
                throw LocalBackupArchiveError.missingAsset(String(localized: "字体库不可用，无法导出自定义字体。"))
            }
            var fontRecords: [BackupFontRecord] = []
            var seenFileHashes = Set<String>()
            for font in appearanceLibrary.fonts {
                guard let info = appearanceLibrary.importedFontFileInfo(font) else {
                    throw LocalBackupArchiveError.missingAsset(String(localized: "字体文件「\(font.title)」已缺失，无法导出自定义字体。"))
                }
                let digest = try await Task.detached(priority: .userInitiated) {
                    try ICloudBackupPackage.digest(info.url, limit: LocalBackupArchiveFormat.maximumFontFileBytes)
                }.value
                let ext = info.url.pathExtension.isEmpty ? "ttf" : info.url.pathExtension.lowercased()
                let archivePath = "fonts/\(digest.sha256).\(ext)"
                if seenFileHashes.insert(digest.sha256).inserted {
                    assets.append(LocalBackupAssetFile(
                        archivePath: archivePath,
                        sourceURL: info.url,
                        maximumBytes: LocalBackupArchiveFormat.maximumFontFileBytes
                    ))
                }
                fontRecords.append(BackupFontRecord(
                    postScriptName: font.postScriptName,
                    title: font.title,
                    fileExtension: ext,
                    archivePath: archivePath,
                    bytes: digest.bytes,
                    sha256: digest.sha256
                ))
            }
            payload.customFonts = fontRecords
        }

        let globalSplit = hasGlobalAppearanceSplit()
        if selectedItems.contains(.currentLayout) {
            let settings = collectSettings(for: LocalBackupSettingPartition.currentLayoutKeys)
            let fontName = userDefaults.string(forKey: "tr_fontName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let displayName = appearanceLibrary?.fonts.first(where: { $0.postScriptName == fontName })?.title
            payload.currentLayout = BackupCurrentLayoutPayload(
                settings: settings,
                fontDisplayName: displayName,
                globalDayLayoutJSON: globalSplit.dayLayoutJSON,
                globalNightLayoutJSON: globalSplit.nightLayoutJSON
            )
        }
        if selectedItems.contains(.layoutPresets) {
            if let presetState = ReaderLayoutPresetStore.migrateStoredLibraryIfNeeded(in: userDefaults, migrationSafeArea: nil),
               let encoded = ReaderLayoutPresetStore.encodeSerializedLibrary(presetState) {
                payload.layoutPresetsSettings = [
                    BackupSettingRecord(
                        key: ReaderLayoutPresetStore.storageKey,
                        kind: .string,
                        value: encoded
                    )
                ]
            } else if userDefaults.object(forKey: ReaderLayoutPresetStore.storageKey) != nil {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "个人排版方案数据无法解析，无法导出。"))
            }
        }
        if selectedItems.contains(.readingColors) {
            payload.readingColors = BackupReadingColorsPayload(
                settings: collectSettings(for: LocalBackupSettingPartition.readingColorKeys),
                globalAppearanceColors: globalSplit.colors
            )
        }
        if selectedItems.contains(.sources) {
            payload.sources = try await sourceRepository.fetchAll()
        }
        if selectedItems.contains(.searchHistory) {
            payload.searchHistory = fetchSearchHistoryUseCase.execute().map(\.keyword)
        }

        let rssStore = rssStoreFactory(userDefaults)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if selectedItems.contains(.rssSubscriptions) {
            let subs = try rssStore.loadSubscriptionsResult().get()
            let json = String(data: try encoder.encode(subs), encoding: .utf8) ?? "[]"
            payload.rssSubscriptions = BackupRSSSubscriptionsPayload(subscriptionsJSON: json)
        }
        if selectedItems.contains(.rssArticles) {
            let articles = try rssStore.loadArticlesResult().get()
            let json = String(data: try encoder.encode(articles), encoding: .utf8) ?? "[]"
            payload.rssArticles = BackupRSSArticlesPayload(articlesJSON: json)
        }

        if selectedItems.contains(.pageTurnAndGestures) {
            payload.pageTurnAndGesturesSettings = collectSettings(for: LocalBackupSettingPartition.pageTurnAndGestureKeys)
        }
        if selectedItems.contains(.comicAndAppearanceSettings) {
            payload.comicAndAppearanceSettings = collectSettings(for: LocalBackupSettingPartition.comicAndAppearanceSettingKeys)
        }
        if selectedItems.contains(.bookshelfAndHomeSettings) {
            payload.bookshelfAndHomeSettings = collectSettings(for: LocalBackupSettingPartition.bookshelfAndHomeSettingKeys)
        }
        if selectedItems.contains(.searchSettings) {
            payload.searchSettings = collectSettings(for: LocalBackupSettingPartition.searchSettingKeys)
        }
        if selectedItems.contains(.speechSettings) {
            payload.speechSettings = collectSettings(for: LocalBackupSettingPartition.speechSettingKeys)
        }
        if selectedItems.contains(.webDAVSettings) {
            let endpoint = userDefaults.string(forKey: "webdav.endpoint")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let username = userDefaults.string(forKey: "webdav.username")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let interval = userDefaults.object(forKey: "webdav.autoSyncIntervalHours") as? Int
            let restoreStrategy = userDefaults.string(forKey: "webdav.restoreStrategy")
            payload.webDAVConnection = BackupWebDAVConnectionRecord(
                endpoint: endpoint,
                username: username,
                autoSyncIntervalHours: interval,
                restoreStrategy: restoreStrategy
            )
        }
        if selectedItems.contains(.localBookOriginals) {
            guard let localLibrary else {
                throw LocalBackupArchiveError.missingAsset(String(localized: "本地书库不可用，无法导出本地书籍原件。"))
            }
            var originals: [BackupLocalOriginalRecord] = []
            for book in localBooks {
                let originalURL = localLibrary.rootURL
                    .appendingPathComponent(book.id, isDirectory: true)
                    .appendingPathComponent(LocalBookArchive.originalName(book))
                guard FileManager.default.fileExists(atPath: originalURL.path) else {
                    throw LocalBackupArchiveError.missingAsset(String(localized: "本地书《\(book.title)》的原文件已缺失，无法完整打包。"))
                }
                let digest = try await Task.detached(priority: .userInitiated) {
                    try ICloudBackupPackage.digest(originalURL, limit: Int64(LocalBook.maximumImportBytes))
                }.value
                let archivePath = "books/\(book.id)/\(LocalBookArchive.originalName(book))"
                assets.append(LocalBackupAssetFile(
                    archivePath: archivePath,
                    sourceURL: originalURL,
                    maximumBytes: Int64(LocalBook.maximumImportBytes)
                ))
                originals.append(BackupLocalOriginalRecord(
                    id: book.id,
                    title: book.title,
                    author: book.author,
                    formatRaw: book.format.rawValue,
                    importedAt: book.importedAt,
                    archivePath: archivePath,
                    bytes: digest.bytes,
                    sha256: digest.sha256
                ))
            }
            payload.localBookOriginals = originals
        }

        let stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtsk-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = BackupConstants.dateFormat
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let destinationURL = stagingDirectory.appendingPathComponent(
            "mtsk-backup-\(formatter.string(from: Date())).\(LocalBackupArchiveFormat.fileExtension)"
        )

        let finalPayload = payload
        let finalAssets = assets
        do {
            let writtenURL = try await Task.detached(priority: .userInitiated) {
                try LocalBackupArchiveWriter.write(
                    payload: finalPayload,
                    includedItems: orderedItems,
                    assets: finalAssets,
                    to: destinationURL
                )
            }.value
            try await PremiumBackupAccess.requireExport(using: premiumGate)
            appLogger?.log("local backup export ok: items=\(orderedItems.count) assets=\(finalAssets.count)", category: .backup)
            return writtenURL
        } catch {
            try? FileManager.default.removeItem(at: stagingDirectory)
            throw error
        }
    }

    // MARK: - 3. 统一校验与识别恢复文件

    func inspectRestoreSource(at pickedURL: URL) async throws -> PreparedLocalBackupRestore {
        let ext = pickedURL.pathExtension.lowercased()
        let fileName = pickedURL.lastPathComponent
        if ext == ConfigTransferPackage.fileExtension {
            throw LocalBackupArchiveError.configurationFileDetected
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtsk-restore-src-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagedFile = stagingDir.appendingPathComponent(fileName)

        do {
            let isZip = try await Task.detached(priority: .userInitiated) {
                try BackupFileLoader.copyCoordinatedFile(from: pickedURL, to: stagedFile)
                return LocalBackupArchiveReader.isZipFile(at: stagedFile)
            }.value

            if isZip {
                if ext == LocalBackupArchiveFormat.fileExtension {
                    let archive = try await Task.detached(priority: .userInitiated) {
                        try LocalBackupArchiveReader.readAndValidateArchive(at: stagedFile)
                    }.value
                    let normalized = LocalBackupRestorePlanBuilder.adaptArchive(archive)
                    try LocalBackupRestorePlanBuilder.validateBeforePreview(normalized)
                    return PreparedLocalBackupRestore(
                        fileName: fileName,
                        exportedAt: archive.manifest.exportedAt,
                        sourceFormat: .archive,
                        descriptors: LocalBackupRestorePlanBuilder.buildDescriptors(for: normalized),
                        normalized: normalized,
                        archive: archive,
                        stagingDirectoryToCleanup: stagingDir
                    )
                }

                // 兼容检查旧版 `LocalBookArchive` ZIP（解包一次并随 PreparedLocalBackupRestore 释放）
                let zipStaging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("localbooks-restore-plan-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: zipStaging, withIntermediateDirectories: true)
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try LocalBookArchive.extractForSelectiveRestore(from: stagedFile, to: zipStaging)
                    }.value
                    let manifestURL = zipStaging.appendingPathComponent(LocalBookArchive.manifestName)
                    if FileManager.default.fileExists(atPath: manifestURL.path) {
                        let manifestData = try ICloudBackupPackage.readBounded(manifestURL, maximumBytes: LocalBookArchive.maximumManifestBytes)
                        let decoder = JSONDecoder()
                        decoder.dateDecodingStrategy = .iso8601
                        let manifest = try decoder.decode(LocalBookArchiveManifest.self, from: manifestData)
                        guard (1...LocalBookArchiveManifest.currentVersion).contains(manifest.version),
                              manifest.books.count <= LocalBookArchive.maximumBooks else {
                            throw LocalBackupArchiveError.invalidArchive(String(localized: "本地书库备份文件已损坏或版本不受支持。"))
                        }
                        let normalized = LocalBackupRestorePlanBuilder.adaptLegacyLocalBooksZip(manifest: manifest)
                        try LocalBackupRestorePlanBuilder.validateBeforePreview(normalized)
                        let descriptors = LocalBackupRestorePlanBuilder.buildDescriptors(for: normalized)
                        guard !descriptors.isEmpty else {
                            throw LocalBackupArchiveError.invalidArchive(String(localized: "备份文件中没有可恢复的本地书籍。"))
                        }
                        return PreparedLocalBackupRestore(
                            fileName: fileName,
                            exportedAt: manifest.exportedAt,
                            sourceFormat: .legacyLocalBooksZip,
                            descriptors: descriptors,
                            normalized: normalized,
                            legacyLocalBooksStagingURL: zipStaging,
                            stagingDirectoryToCleanup: stagingDir
                        )
                    }
                    try? FileManager.default.removeItem(at: zipStaging)
                } catch {
                    try? FileManager.default.removeItem(at: zipStaging)
                    throw error
                }

                // 可能是改了扩展名的 `.mtskarchive`
                if let archive = try? await Task.detached(priority: .userInitiated, operation: {
                    try LocalBackupArchiveReader.readAndValidateArchive(at: stagedFile)
                }).value {
                    let normalized = LocalBackupRestorePlanBuilder.adaptArchive(archive)
                    try LocalBackupRestorePlanBuilder.validateBeforePreview(normalized)
                    return PreparedLocalBackupRestore(
                        fileName: fileName,
                        exportedAt: archive.manifest.exportedAt,
                        sourceFormat: .archive,
                        descriptors: LocalBackupRestorePlanBuilder.buildDescriptors(for: normalized),
                        normalized: normalized,
                        archive: archive,
                        stagingDirectoryToCleanup: stagingDir
                    )
                }
                throw LocalBackupArchiveError.invalidArchive(String(localized: "无法识别这个 ZIP 文件。普通压缩包和书架整本导出 ZIP 不能作为恢复备份。"))
            }

            // JSON / `.mtskbackup` 路径（先识别误改后缀的配置文件）
            let data = try await Task.detached(priority: .userInitiated) {
                try BackupFileLoader.readBackupDataSync(from: stagedFile)
            }.value
            if let inspection = ExternalJSONStructureInspector.inspect(data: data),
               inspection.formatValue == ConfigTransferPackage.formatIdentifier {
                try? FileManager.default.removeItem(at: stagingDir)
                throw LocalBackupArchiveError.configurationFileDetected
            }
            let (package, _) = try await Task.detached(priority: .userInitiated) {
                try MeViewModel.inspectBackup(from: data)
            }.value
            let normalized = LocalBackupRestorePlanBuilder.adaptLegacyPackage(package)
            try LocalBackupRestorePlanBuilder.validateBeforePreview(normalized)
            let descriptors = LocalBackupRestorePlanBuilder.buildDescriptors(for: normalized)
            guard !descriptors.isEmpty else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份文件中没有可恢复的数据。"))
            }
            return PreparedLocalBackupRestore(
                fileName: fileName,
                exportedAt: package.exportedAt,
                sourceFormat: .legacyBackup(category: package.category),
                descriptors: descriptors,
                normalized: normalized,
                stagingDirectoryToCleanup: stagingDir
            )
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            throw error
        }
    }

    // MARK: - 4. 影响预览与统一执行

    func makeImpactPreview(
        for prepared: PreparedLocalBackupRestore,
        selectedItems: Set<LocalBackupItemID>
    ) -> LocalBackupRestoreImpactPreview {
        LocalBackupRestorePlanBuilder.makeImpactPreview(
            for: prepared,
            selectedItems: selectedItems,
            userDefaults: userDefaults
        )
    }

    func executeRestore(
        prepared: PreparedLocalBackupRestore,
        selectedItems: Set<LocalBackupItemID>
    ) async throws -> LocalBackupRestoreReport {
        let validSelection = selectedItems.intersection(prepared.availableIDs)
        guard !validSelection.isEmpty else {
            throw LocalBackupArchiveError.emptySelection
        }
        let writer = LocalBackupModuleWriter(
            sourceRepository: sourceRepository,
            progressRepository: progressRepository,
            bookDataStore: bookDataStore,
            saveSearchHistoryUseCase: saveSearchHistoryUseCase,
            localLibrary: localLibrary,
            userDefaults: userDefaults,
            appearanceLibrary: appearanceLibrary,
            rssStoreFactory: rssStoreFactory,
            deviceClass: deviceClass
        )
        let report = await writer.restore(prepared: prepared, selectedItems: validSelection)
        appLogger?.log("local backup restore done: outcome=\(report.outcome) failed=\(report.failedItems.count)", category: .backup)
        return report
    }

    // MARK: - 辅助工具

    private func collectSettings(for keys: Set<String>) -> [BackupSettingRecord] {
        var result: [BackupSettingRecord] = []
        for key in keys.sorted() {
            guard let kind = LocalBackupSettingPartition.settingKind(for: key),
                  let object = userDefaults.object(forKey: key) else {
                continue
            }
            switch kind {
            case .string:
                guard let value = object as? String else { continue }
                result.append(BackupSettingRecord(key: key, kind: kind, value: value))
            case .bool:
                guard let number = object as? NSNumber,
                      CFGetTypeID(number) == CFBooleanGetTypeID() else { continue }
                result.append(BackupSettingRecord(key: key, kind: kind, value: number.boolValue ? "true" : "false"))
            case .int:
                guard let number = object as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID() else { continue }
                let objCType = String(cString: number.objCType)
                guard objCType != "d", objCType != "f" else { continue }
                result.append(BackupSettingRecord(key: key, kind: kind, value: String(number.intValue)))
            case .double:
                guard let number = object as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite else { continue }
                result.append(BackupSettingRecord(key: key, kind: kind, value: String(number.doubleValue)))
            case .stringArray:
                guard let value = object as? [String],
                      let data = try? JSONEncoder().encode(value),
                      let json = String(data: data, encoding: .utf8) else { continue }
                result.append(BackupSettingRecord(key: key, kind: kind, value: json))
            case .data:
                guard let data = object as? Data else { continue }
                result.append(BackupSettingRecord(key: key, kind: kind, value: data.base64EncodedString()))
            }
        }
        return result
    }

    private func hasAnySettingKey(in keys: Set<String>) -> Bool {
        keys.contains { userDefaults.object(forKey: $0) != nil }
    }

    private func hasGlobalAppearanceSplit() -> (colors: BackupGlobalAppearanceColorRecord?, dayLayoutJSON: String?, nightLayoutJSON: String?) {
        guard let json = userDefaults.string(forKey: LocalBackupSettingPartition.globalAppearanceKey) else {
            return (nil, nil, nil)
        }
        return LocalBackupSettingPartition.splitGlobalAppearanceJSON(json)
    }

    private static func regularFileBytes(at url: URL) -> Int64? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
              values[.type] as? FileAttributeType == .typeRegular,
              let size = (values[.size] as? NSNumber)?.int64Value,
              size > 0 else {
            return nil
        }
        return size
    }

    nonisolated static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
