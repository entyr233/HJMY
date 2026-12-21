//
//  LocalBackupRestorePlan.swift
//  mtsk
//
//  将 `.mtskarchive`、旧 V1/V2 `.mtskbackup`/`.json`（含三分类）和旧 `LocalBookArchive` `.zip`
//  统一规范化为 `NormalizedLocalBackupData`，使预览、可选列表与实际写入共用同一套事实依据。
//  纯 Foundation，不依赖 SwiftUI / UIKit / DependencyContainer / LibArchiveKit。
//

import Foundation

/// 三种备份来源经格式适配后的统一只读载荷。
struct NormalizedLocalBackupData: Sendable {
    let payload: LocalBackupArchivePayload
    let searchHistoryMode: LocalBackupSearchHistoryRestoreMode
    let legacyBookmarksArray: [String]?
    let isLegacyFormat: Bool

    /// 可选资产解析：`.mtskarchive` 从解压目录取文件；旧版 ZIP 从暂存目录取原文件或封面。
    func resolveAssetURL(
        archivePath: String,
        archive: ValidatedLocalBackupArchive?,
        legacyZipStagingRoot: URL?
    ) -> URL? {
        if let archive {
            return archive.assetURL(for: archivePath)
        }
        if let legacyZipStagingRoot,
           LocalBackupArchiveWriter.isSafeArchivePath(archivePath) {
            let candidate = legacyZipStagingRoot.appendingPathComponent(archivePath).standardizedFileURL
            let base = legacyZipStagingRoot.standardizedFileURL.path
            if candidate.path.hasPrefix(base + "/"),
               FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}

enum LocalBackupRestorePlanBuilder {
    /// 判断阅读进度条目是否包含真实章节、偏移或有效定位（排除 SQLite 为占位行补齐的全零 `ReaderLocator`）。
    static func hasMeaningfulReadingProgress(_ entry: ReadingProgressEntry) -> Bool {
        if !entry.chapterURL.isEmpty || !entry.chapterTitle.isEmpty || entry.offset > 0 {
            return true
        }
        guard let locator = entry.locator else { return false }
        return !locator.chapterURL.isEmpty
            || !locator.chapterID.isEmpty
            || !locator.chapterTitle.isEmpty
            || locator.chapterIndex > 0
            || locator.paragraphIndex > 0
            || locator.textOffset > 0
            || locator.scrollOffset > 0
            || locator.pageIndex > 0
            || locator.progressPercent > 0
    }

    // MARK: - 格式适配器

    static func adaptArchive(_ archive: ValidatedLocalBackupArchive) -> NormalizedLocalBackupData {
        var payload = archive.payload
        let mode: LocalBackupSearchHistoryRestoreMode
        if let rawHistory = payload.searchHistory {
            if rawHistory.isEmpty {
                mode = .clear
            } else {
                let cleaned = rawHistory
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if cleaned.isEmpty {
                    // 非空但全空白的搜索词视为无有效内容，避免误清空本机搜索历史。
                    payload.searchHistory = nil
                    mode = .none
                } else {
                    payload.searchHistory = cleaned
                    mode = .replace(count: cleaned.count)
                }
            }
        } else {
            mode = .none
        }
        return NormalizedLocalBackupData(
            payload: payload,
            searchHistoryMode: mode,
            legacyBookmarksArray: nil,
            isLegacyFormat: false
        )
    }

    static func adaptLegacyPackage(_ package: BackupPackage) -> NormalizedLocalBackupData {
        var payload = LocalBackupArchivePayload()
        let shelfEntries = package.readingProgress.filter(\.isInBookshelf)
        let historyEntries = package.readingProgress.filter { !$0.isInBookshelf }
        let settingsByKey = Dictionary(package.settings.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let globalSetting = settingsByKey[LocalBackupSettingPartition.globalAppearanceKey]?.value
        let globalSplit = globalSetting.map(LocalBackupSettingPartition.splitGlobalAppearanceJSON)

        if !package.sources.isEmpty {
            payload.sources = package.sources
        }

        if !shelfEntries.isEmpty || !(package.bookData?.bookExtras.isEmpty ?? true)
            || settingsByKey[LocalBackupSettingPartition.bookReadingModeOverrideKey] != nil {
            let onlineBooks = shelfEntries.map {
                BackupShelfBookRecord(
                    bookID: $0.bookID,
                    bookTitle: $0.bookTitle,
                    author: $0.author,
                    coverURL: $0.coverURL,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt
                )
            }
            let extras = (package.bookData?.bookExtras ?? []).map {
                BackupShelfBookExtraRecord(
                    bookID: $0.bookID,
                    customCover: $0.customCover,
                    customIntro: $0.customIntro,
                    stopUpdate: $0.stopUpdate,
                    totalChapterNum: $0.totalChapterNum,
                    lastCheckTime: $0.lastCheckTime,
                    customTag: $0.customTag,
                    extraJSON: $0.extraJSON
                )
            }
            payload.bookshelf = BackupBookshelfPayload(
                onlineBooks: onlineBooks,
                onlineExtras: extras,
                readingModeOverrideJSON: settingsByKey[LocalBackupSettingPartition.bookReadingModeOverrideKey]?.value,
                localMetadata: []
            )
        }

        let groupAssignments = (package.bookData?.bookExtras ?? []).compactMap { extra -> BackupBookGroupAssignment? in
            guard let groupID = extra.groupID?.trimmingCharacters(in: .whitespacesAndNewlines), !groupID.isEmpty else {
                return nil
            }
            return BackupBookGroupAssignment(scope: .online, bookID: extra.bookID, groupID: groupID)
        }
        let customGroupsJSON = settingsByKey[LocalBackupSettingPartition.bookshelfCustomGroupsKey]?.value
        if customGroupsJSON != nil || !groupAssignments.isEmpty {
            payload.bookshelfGroups = BackupBookshelfGroupsPayload(
                customGroupsJSON: customGroupsJSON,
                assignments: groupAssignments
            )
        }

        // 旧包进度和历史分离：只有真正带章节/偏移/定位的条目才归入进度。
        let onlineProgress = package.readingProgress.compactMap { entry -> BackupOnlineProgressRecord? in
            let hasProgress = hasMeaningfulReadingProgress(entry)
            guard hasProgress else { return nil }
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
        let comicProgress = package.bookData?.comicProgress ?? []
        if !onlineProgress.isEmpty || !comicProgress.isEmpty {
            payload.readingProgress = BackupReadingProgressPayload(
                online: onlineProgress,
                comic: comicProgress,
                local: []
            )
        }

        // 阅读历史仅保留展示信息与时间，不夹带章节/偏移/定位。
        if !historyEntries.isEmpty {
            payload.readingHistory = historyEntries.map {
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

        let allBookmarks = (package.bookData?.bookmarks ?? []) + (package.localBookBookmarks ?? [])
        let legacyBookmarksArray: [String]? = settingsByKey[LocalBackupSettingPartition.legacyBookmarksKey].flatMap { record in
            guard let data = record.value.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode([String].self, from: data)
        }
        if !allBookmarks.isEmpty || legacyBookmarksArray != nil {
            payload.bookmarks = allBookmarks
        }

        let allAnnotations = (package.bookData?.annotations ?? []) + (package.localBookAnnotations ?? [])
        if !allAnnotations.isEmpty {
            payload.highlights = allAnnotations.map(makeHighlightRecord(from:))
            let notes = allAnnotations.compactMap(makeNoteRecord(from:))
            if !notes.isEmpty {
                payload.notes = notes
            }
        }

        // 按分类决定旧包搜索历史语义：仅书源/仅书架的占位空数组绝不能暴露或清空搜索历史。
        let searchHistoryMode: LocalBackupSearchHistoryRestoreMode
        switch package.category {
        case .sources, .bookshelf:
            searchHistoryMode = .none
        case .readingHistory:
            if package.includesSearchHistory && !package.searchHistory.isEmpty {
                payload.searchHistory = package.searchHistory
                searchHistoryMode = .merge(count: package.searchHistory.count)
            } else {
                searchHistoryMode = .none
            }
        case .none:
            if package.includesSearchHistory {
                payload.searchHistory = package.searchHistory
                searchHistoryMode = package.searchHistory.isEmpty ? .clear : .replace(count: package.searchHistory.count)
            } else {
                searchHistoryMode = .none
            }
        }

        let currentLayoutSettings = package.settings.filter { LocalBackupSettingPartition.currentLayoutKeys.contains($0.key) }
        if !currentLayoutSettings.isEmpty || globalSplit?.dayLayoutJSON != nil || globalSplit?.nightLayoutJSON != nil {
            let fontName = currentLayoutSettings.first(where: { $0.key == "tr_fontName" })?.value
            payload.currentLayout = BackupCurrentLayoutPayload(
                settings: currentLayoutSettings,
                fontDisplayName: fontName?.isEmpty == false ? fontName : nil,
                globalDayLayoutJSON: globalSplit?.dayLayoutJSON,
                globalNightLayoutJSON: globalSplit?.nightLayoutJSON
            )
        }

        let presetSettings = package.settings.filter { LocalBackupSettingPartition.layoutPresetsKeys.contains($0.key) }
        if !presetSettings.isEmpty {
            payload.layoutPresetsSettings = presetSettings
        }

        let colorSettings = package.settings.filter { LocalBackupSettingPartition.readingColorKeys.contains($0.key) }
        if !colorSettings.isEmpty || globalSplit?.colors != nil {
            payload.readingColors = BackupReadingColorsPayload(
                settings: colorSettings,
                globalAppearanceColors: globalSplit?.colors
            )
        }

        if let subsJSON = settingsByKey[BackupSettingFormatLimits.rssSubscriptionsKey]?.value {
            payload.rssSubscriptions = BackupRSSSubscriptionsPayload(subscriptionsJSON: subsJSON)
        }
        if let articlesJSON = settingsByKey[BackupSettingFormatLimits.rssArticlesKey]?.value {
            payload.rssArticles = BackupRSSArticlesPayload(articlesJSON: articlesJSON)
        }

        let pageTurn = package.settings.filter { LocalBackupSettingPartition.pageTurnAndGestureKeys.contains($0.key) }
        if !pageTurn.isEmpty { payload.pageTurnAndGesturesSettings = pageTurn }
        let comicAppearance = package.settings.filter { LocalBackupSettingPartition.comicAndAppearanceSettingKeys.contains($0.key) }
        if !comicAppearance.isEmpty { payload.comicAndAppearanceSettings = comicAppearance }
        let bookshelfHome = package.settings.filter { LocalBackupSettingPartition.bookshelfAndHomeSettingKeys.contains($0.key) }
        if !bookshelfHome.isEmpty { payload.bookshelfAndHomeSettings = bookshelfHome }
        let search = package.settings.filter { LocalBackupSettingPartition.searchSettingKeys.contains($0.key) }
        if !search.isEmpty { payload.searchSettings = search }
        let speech = package.settings.filter {
            LocalBackupSettingPartition.speechSettingKeys.contains($0.key)
                && !LocalBackupSettingPartition.excludedSensitiveOrTransientKeys.contains($0.key)
        }
        if !speech.isEmpty { payload.speechSettings = speech }

        if settingsByKey["webdav.endpoint"] != nil
            || settingsByKey["webdav.username"] != nil
            || settingsByKey["webdav.autoSyncIntervalHours"] != nil
            || settingsByKey["webdav.restoreStrategy"] != nil {
            payload.webDAVConnection = BackupWebDAVConnectionRecord(
                endpoint: settingsByKey["webdav.endpoint"]?.value,
                username: settingsByKey["webdav.username"]?.value,
                autoSyncIntervalHours: settingsByKey["webdav.autoSyncIntervalHours"].flatMap { Int($0.value) },
                restoreStrategy: settingsByKey["webdav.restoreStrategy"]?.value
            )
        }

        return NormalizedLocalBackupData(
            payload: payload,
            searchHistoryMode: searchHistoryMode,
            legacyBookmarksArray: legacyBookmarksArray,
            isLegacyFormat: true
        )
    }

    static func adaptLegacyLocalBooksZip(manifest: LocalBookArchiveManifest) -> NormalizedLocalBackupData {
        var payload = LocalBackupArchivePayload()
        guard !manifest.books.isEmpty else {
            return NormalizedLocalBackupData(
                payload: payload,
                searchHistoryMode: .none,
                legacyBookmarksArray: nil,
                isLegacyFormat: true
            )
        }

        var originals: [BackupLocalOriginalRecord] = []
        var localMetadata: [BackupLocalBookShelfMetadataRecord] = []
        var groupAssignments: [BackupBookGroupAssignment] = []
        var localProgress: [BackupLocalProgressRecord] = []

        for book in manifest.books {
            let originalPath = "books/\(book.id)/\(LocalBookArchive.originalName(book))"
            originals.append(BackupLocalOriginalRecord(
                id: book.id,
                title: book.title,
                author: book.author,
                formatRaw: book.format.rawValue,
                importedAt: book.importedAt,
                archivePath: originalPath,
                bytes: 0,
                sha256: ""
            ))
            let coverArchivePath = book.customCoverPath.flatMap { path -> String? in
                let name = URL(fileURLWithPath: path).lastPathComponent
                return name.isEmpty ? nil : "books/\(book.id)/cover/\(name)"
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
            if let groupID = book.groupID?.trimmingCharacters(in: .whitespacesAndNewlines), !groupID.isEmpty {
                groupAssignments.append(BackupBookGroupAssignment(scope: .local, bookID: book.id, groupID: groupID))
            }
            if book.lastReadAt != nil || book.chapterIndex > 0 || book.progression > 0 {
                localProgress.append(BackupLocalProgressRecord(
                    bookID: book.id,
                    chapterIndex: book.chapterIndex,
                    progression: book.progression,
                    lastReadAt: book.lastReadAt,
                    lastResourcePath: book.lastResourcePath,
                    textOffset: book.textOffset,
                    comicPageOffset: book.comicPageOffset
                ))
            }
        }

        payload.localBookOriginals = originals
        payload.bookshelf = BackupBookshelfPayload(
            onlineBooks: [],
            onlineExtras: [],
            readingModeOverrideJSON: nil,
            localMetadata: localMetadata
        )
        if !groupAssignments.isEmpty {
            payload.bookshelfGroups = BackupBookshelfGroupsPayload(
                customGroupsJSON: nil,
                assignments: groupAssignments
            )
        }
        if !localProgress.isEmpty {
            payload.readingProgress = BackupReadingProgressPayload(
                online: [],
                comic: [],
                local: localProgress
            )
        }

        return NormalizedLocalBackupData(
            payload: payload,
            searchHistoryMode: .none,
            legacyBookmarksArray: nil,
            isLegacyFormat: true
        )
    }

    /// 在进入恢复预览前统一校验所有模块的结构、设置白名单、范围与业务约束。
    static func validateBeforePreview(_ normalized: NormalizedLocalBackupData) throws {
        let payload = normalized.payload
        let rejectUnknown = !normalized.isLegacyFormat

        if let sources = payload.sources, !sources.isEmpty {
            _ = try BackupPackage.validatedSources(sources, environment: .current)
        }
        let settingChecks: [([BackupSettingRecord]?, Set<String>)] = [
            (payload.currentLayout?.settings, LocalBackupSettingPartition.currentLayoutKeys),
            (payload.layoutPresetsSettings, LocalBackupSettingPartition.layoutPresetsKeys),
            (payload.readingColors?.settings, LocalBackupSettingPartition.readingColorKeys),
            (payload.pageTurnAndGesturesSettings, LocalBackupSettingPartition.pageTurnAndGestureKeys),
            (payload.comicAndAppearanceSettings, LocalBackupSettingPartition.comicAndAppearanceSettingKeys),
            (payload.bookshelfAndHomeSettings, LocalBackupSettingPartition.bookshelfAndHomeSettingKeys),
            (payload.searchSettings, LocalBackupSettingPartition.searchSettingKeys),
            (payload.speechSettings, LocalBackupSettingPartition.speechSettingKeys)
        ]
        for (records, allowed) in settingChecks {
            if let records {
                let validated = try LocalBackupSettingPartition.validateSettingRecords(
                    records,
                    allowedKeys: allowed,
                    rejectUnknownKeys: rejectUnknown
                )
                for record in validated {
                    if record.key == ReaderLayoutPresetStore.storageKey,
                       !ReaderLayoutPresetStore.validateSerializedLibrary(record.value) {
                        throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的个人排版方案库数据无效。"))
                    }
                    if record.key == ReaderTapZoneConfiguration.key,
                       !ReaderTapZoneConfiguration.isValidRawValue(record.value) {
                        throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的点击区域配置无效。"))
                    }
                    if record.key == BookshelfRowCustomizationStore.storageKey,
                       !BookshelfRowCustomizationStore.isValidImportRecord(record.value) {
                        throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的书架自定义配置无效。"))
                    }
                }
            }
        }
        if let overrideJSON = payload.bookshelf?.readingModeOverrideJSON,
           !overrideJSON.isEmpty,
           !BookReadingModeOverrideStore.isValidBackupJSON(overrideJSON) {
            throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的单书阅读模式配置无效。"))
        }
        if let dav = payload.webDAVConnection {
            if let endpoint = dav.endpoint {
                let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, URL(string: trimmed) == nil {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的 WebDAV 地址无效。"))
                }
            }
            if let interval = dav.autoSyncIntervalHours, !(1...168).contains(interval) {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的 WebDAV 同步间隔超出有效范围。"))
            }
        }
        let rssDecoder = JSONDecoder()
        rssDecoder.dateDecodingStrategy = .iso8601
        if let subs = payload.rssSubscriptions {
            guard let data = subs.subscriptionsJSON.data(using: .utf8),
                  (try? rssDecoder.decode([RSSSubscription].self, from: data)) != nil else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的 RSS 订阅数据已损坏。"))
            }
        }
        if let articles = payload.rssArticles {
            guard let data = articles.articlesJSON.data(using: .utf8),
                  (try? rssDecoder.decode([RSSArticleRecord].self, from: data)) != nil else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的 RSS 文章数据已损坏。"))
            }
        }
    }

    // MARK: - 描述与影响预览（唯一规则源）

    static func buildDescriptors(for data: NormalizedLocalBackupData) -> [LocalBackupItemDescriptor] {
        let payload = data.payload
        var list: [LocalBackupItemDescriptor] = []

        if let shelf = payload.bookshelf {
            let count = shelf.onlineBooks.count + shelf.localMetadata.count
            list.append(LocalBackupItemDescriptor(id: .bookshelf, countText: String(localized: "\(count) 本")))
        }
        if let groups = payload.bookshelfGroups {
            let groupCount = groups.customGroupsJSON.map { BookshelfCustomGroups.decode($0).count } ?? 0
            let text = groupCount > 0
                ? String(localized: "\(groupCount) 组")
                : (groups.assignments.isEmpty ? nil : String(localized: "\(groups.assignments.count) 本"))
            list.append(LocalBackupItemDescriptor(id: .bookshelfGroups, countText: text))
        }
        if let progress = payload.readingProgress {
            let count = progress.online.count + progress.comic.count + progress.local.count
            list.append(LocalBackupItemDescriptor(id: .readingProgress, countText: String(localized: "\(count) 条")))
        }
        if let history = payload.readingHistory {
            list.append(LocalBackupItemDescriptor(id: .readingHistory, countText: String(localized: "\(history.count) 条")))
        }
        if let bookmarks = payload.bookmarks {
            let total = bookmarks.count + (data.legacyBookmarksArray?.count ?? 0)
            list.append(LocalBackupItemDescriptor(id: .bookmarks, countText: String(localized: "\(total) 条")))
        }
        if let highlights = payload.highlights {
            list.append(LocalBackupItemDescriptor(id: .highlights, countText: String(localized: "\(highlights.count) 处")))
        }
        if let notes = payload.notes {
            list.append(LocalBackupItemDescriptor(id: .notes, countText: String(localized: "\(notes.count) 条")))
        }
        if let fonts = payload.customFonts {
            let bytes = fonts.reduce(Int64(0)) { $0 + $1.bytes }
            list.append(LocalBackupItemDescriptor(
                id: .customFonts,
                countText: String(localized: "\(fonts.count) 个"),
                detailText: String(localized: "字体文件，共 \(LocalBackupCoordinator.formatBytes(bytes))"),
                estimatedBytes: bytes,
                hasExactByteSize: bytes > 0
            ))
        }
        if payload.currentLayout != nil {
            list.append(LocalBackupItemDescriptor(id: .currentLayout))
        }
        if payload.layoutPresetsSettings != nil {
            list.append(LocalBackupItemDescriptor(id: .layoutPresets))
        }
        if payload.readingColors != nil {
            list.append(LocalBackupItemDescriptor(id: .readingColors))
        }
        if let sources = payload.sources {
            list.append(LocalBackupItemDescriptor(id: .sources, countText: String(localized: "\(sources.count) 个")))
        }
        switch data.searchHistoryMode {
        case .none:
            break
        case .clear:
            list.append(LocalBackupItemDescriptor(
                id: .searchHistory,
                countText: String(localized: "空列表"),
                detailText: String(localized: "勾选恢复将清空本机搜索历史")
            ))
        case .replace(let count):
            list.append(LocalBackupItemDescriptor(
                id: .searchHistory,
                countText: String(localized: "\(count) 条"),
                detailText: String(localized: "勾选恢复将替换本机搜索历史")
            ))
        case .merge(let count):
            list.append(LocalBackupItemDescriptor(
                id: .searchHistory,
                countText: String(localized: "\(count) 条"),
                detailText: String(localized: "勾选恢复将合并搜索词")
            ))
        }
        if let subs = payload.rssSubscriptions {
            let count = decodeCount([RSSSubscription].self, from: subs.subscriptionsJSON)
            list.append(LocalBackupItemDescriptor(id: .rssSubscriptions, countText: count.map { String(localized: "\($0) 个") }))
        }
        if let articles = payload.rssArticles {
            let count = decodeCount([RSSArticleRecord].self, from: articles.articlesJSON)
            list.append(LocalBackupItemDescriptor(id: .rssArticles, countText: count.map { String(localized: "\($0) 篇") }))
        }
        if payload.pageTurnAndGesturesSettings != nil { list.append(LocalBackupItemDescriptor(id: .pageTurnAndGestures)) }
        if payload.comicAndAppearanceSettings != nil { list.append(LocalBackupItemDescriptor(id: .comicAndAppearanceSettings)) }
        if payload.bookshelfAndHomeSettings != nil { list.append(LocalBackupItemDescriptor(id: .bookshelfAndHomeSettings)) }
        if payload.searchSettings != nil { list.append(LocalBackupItemDescriptor(id: .searchSettings)) }
        if payload.speechSettings != nil { list.append(LocalBackupItemDescriptor(id: .speechSettings)) }
        if payload.webDAVConnection != nil { list.append(LocalBackupItemDescriptor(id: .webDAVSettings)) }
        if let originals = payload.localBookOriginals {
            let bytes = originals.reduce(Int64(0)) { $0 + $1.bytes }
            let detail = bytes > 0
                ? String(localized: "EPUB、PDF 和 TXT，共 \(LocalBackupCoordinator.formatBytes(bytes))")
                : String(localized: "EPUB、PDF 和 TXT 原件")
            list.append(LocalBackupItemDescriptor(
                id: .localBookOriginals,
                countText: String(localized: "\(originals.count) 本"),
                detailText: detail,
                estimatedBytes: bytes,
                hasExactByteSize: bytes > 0
            ))
        }
        return list
    }

    static func makeImpactPreview(
        for prepared: PreparedLocalBackupRestore,
        selectedItems: Set<LocalBackupItemID>,
        userDefaults: UserDefaults
    ) -> LocalBackupRestoreImpactPreview {
        let valid = selectedItems.intersection(prepared.availableIDs)
        let ordered = LocalBackupItemID.allCases.filter { valid.contains($0) }
        var impacts: [LocalBackupRestoreImpactItem] = []

        if valid.contains(.searchHistory) {
            switch prepared.searchHistoryMode {
            case .clear:
                impacts.append(LocalBackupRestoreImpactItem(
                    title: String(localized: "搜索历史"),
                    detail: String(localized: "备份中包含空的搜索历史列表，确认恢复将清空本机现有搜索词。"),
                    isWarning: true
                ))
            case .replace(let count):
                impacts.append(LocalBackupRestoreImpactItem(
                    title: String(localized: "搜索历史"),
                    detail: String(localized: "将用备份中的 \(count) 条搜索词替换本机现有搜索历史。")
                ))
            case .merge(let count):
                impacts.append(LocalBackupRestoreImpactItem(
                    title: String(localized: "搜索历史"),
                    detail: String(localized: "将把备份中的 \(count) 条搜索词合并到本机搜索历史。")
                ))
            case .none:
                break
            }
        }

        if valid.contains(.customFonts) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "自定义字体"),
                detail: String(localized: "将先校验并导入字体文件；若与本机同名但内容不同，会保留本机版本并提示。")
            ))
        }

        if valid.contains(.currentLayout), !valid.contains(.customFonts) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "当前排版"),
                detail: String(localized: "未勾选自定义字体。若本机缺少备份所指字体，会保留当前正文字体，其余排版照常恢复。")
            ))
        }

        if valid.contains(.readingColors) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "阅读配色"),
                detail: String(localized: "仅更新阅读日夜颜色，不会改变未勾选的排版参数或 App 界面主题。")
            ))
        }

        if valid.contains(.readingHistory), !valid.contains(.readingProgress) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "阅读历史"),
                detail: String(localized: "仅恢复阅读记录与时间，不会覆盖本机已有书籍的章节、偏移或书架状态。")
            ))
        }

        if valid.contains(.notes), !valid.contains(.highlights) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "笔记"),
                detail: String(localized: "仅恢复笔记文字；已有划线保留原颜色与样式。新建笔记会附带默认下划线定位标记。")
            ))
        }

        if valid.contains(.highlights), !valid.contains(.notes) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "划线"),
                detail: String(localized: "仅恢复划线样式与颜色，本机已有的笔记文字保持不变。")
            ))
        }

        if valid.contains(.webDAVSettings), let dav = prepared.normalized.payload.webDAVConnection {
            let currentEndpoint = userDefaults.string(forKey: "webdav.endpoint") ?? ""
            let currentUsername = userDefaults.string(forKey: "webdav.username") ?? ""
            let targetChanged = WebDAVConnectionChangeGuard.didConnectionTargetChange(
                currentEndpoint: currentEndpoint,
                currentUsername: currentUsername,
                newEndpoint: dav.endpoint ?? currentEndpoint,
                newUsername: dav.username ?? currentUsername
            )
            let autoSyncOn = userDefaults.bool(forKey: "webdav.autoSync")
            if targetChanged && autoSyncOn {
                impacts.append(LocalBackupRestoreImpactItem(
                    title: String(localized: "WebDAV 连接设置"),
                    detail: String(localized: "服务器或账号将发生变更。为避免误传数据，恢复后将暂停自动备份，请重新验证密码后再手动开启。"),
                    isWarning: true
                ))
            } else {
                impacts.append(LocalBackupRestoreImpactItem(
                    title: String(localized: "WebDAV 连接设置"),
                    detail: String(localized: "仅更新服务器地址、用户名与间隔，不含密码，也不会自动开启同步。"),
                    isWarning: targetChanged
                ))
            }
        }

        if valid.contains(.bookmarks) || valid.contains(.highlights) || valid.contains(.notes) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "书签与标注"),
                detail: String(localized: "仅恢复到本机已有或本次一并恢复的书籍；找不到对应书的记录会跳过并在结果中说明。")
            ))
        }

        if valid.contains(.localBookOriginals) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "本地书籍原件"),
                detail: String(localized: "已存在相同原文件的书籍会跳过保留，不会覆盖本机进度或分组。")
            ))
        }

        if valid.contains(.rssArticles), !valid.contains(.rssSubscriptions) {
            impacts.append(LocalBackupRestoreImpactItem(
                title: String(localized: "订阅文章"),
                detail: String(localized: "仅恢复本机已存在对应订阅的文章，不会自动添加订阅。")
            ))
        }

        return LocalBackupRestoreImpactPreview(
            selectedNames: ordered.map(\.title),
            impacts: impacts
        )
    }

    // MARK: - 转换辅助

    static func makeHighlightRecord(from entry: BookAnnotationEntry) -> BackupHighlightRecord {
        BackupHighlightRecord(
            id: entry.id,
            bookID: entry.bookID,
            sourceID: entry.sourceID,
            chapterID: entry.chapterID,
            chapterURL: entry.chapterURL,
            chapterTitle: entry.chapterTitle,
            chapterIndex: entry.chapterIndex,
            utf16Location: entry.utf16Location,
            utf16Length: entry.utf16Length,
            quoteText: entry.quoteText,
            prefixContext: entry.prefixContext,
            suffixContext: entry.suffixContext,
            style: entry.style,
            color: entry.color,
            createdAt: entry.createdAt,
            updatedAt: entry.updatedAt
        )
    }

    static func makeNoteRecord(from entry: BookAnnotationEntry) -> BackupNoteRecord? {
        guard let note = entry.trimmedNote else { return nil }
        return BackupNoteRecord(
            id: entry.id,
            bookID: entry.bookID,
            sourceID: entry.sourceID,
            chapterID: entry.chapterID,
            chapterURL: entry.chapterURL,
            chapterTitle: entry.chapterTitle,
            chapterIndex: entry.chapterIndex,
            utf16Location: entry.utf16Location,
            utf16Length: entry.utf16Length,
            quoteText: entry.quoteText,
            prefixContext: entry.prefixContext,
            suffixContext: entry.suffixContext,
            noteText: note,
            createdAt: entry.createdAt,
            updatedAt: entry.updatedAt
        )
    }

    private static func decodeCount<T: Decodable>(_ type: [T].Type, from json: String) -> Int? {
        guard let data = json.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(type, from: data))?.count
    }
}
