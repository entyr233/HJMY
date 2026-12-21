//
//  LocalBackupModuleWriter.swift
//  mtsk
//
//  统一的本地备份模块写入器：`.mtskarchive`、旧版 `.mtskbackup`/`.json` 与旧 `LocalBookArchive` `.zip`
//  经 `LocalBackupRestorePlanBuilder` 规范化后全部走这里，确保同一个字段只有一条最终写入路径。
//  纯 Foundation，不依赖 SwiftUI / UIKit / DependencyContainer / LibArchiveKit。
//

import Foundation
import CryptoKit

@MainActor
struct LocalBackupModuleWriter {
    let sourceRepository: any SourceRepositoryProtocol
    let progressRepository: any ProgressRepositoryProtocol
    let bookDataStore: BackupBookDataStore?
    let saveSearchHistoryUseCase: SaveSearchHistoryUseCase
    let localLibrary: LocalBookLibrary?
    let userDefaults: UserDefaults
    let appearanceLibrary: ReaderAppearanceLibrary?
    var rssStoreFactory: @MainActor (UserDefaults) -> RSSSubscriptionStore = { RSSSubscriptionStore(userDefaults: $0) }
    var deviceClass: ReaderLayoutPreset.DeviceClass? = nil

    private struct RestoreExecutionState {
        var report = LocalBackupRestoreReport()
        var didChangeBookshelf = false
        var didChangeSettings = false
        var restoredLocalBookIDs = Set<String>()
        var restoredOnlineBookIDs = Set<String>()
    }

    private struct PendingAnnotationFieldState: Codable, Equatable {
        var pendingHighlightAt: Date?
        var pendingNoteAt: Date?
        var expectedStyleRaw: String?
        var expectedColorRaw: String?
        /// 仅存笔记原文的 SHA-256 摘要，避免在 UserDefaults 中额外留存笔记明文。
        var expectedNoteTextHash: String?

        var isEmpty: Bool {
            pendingHighlightAt == nil && pendingNoteAt == nil
        }

        static func noteDigest(_ text: String?) -> String? {
            guard let text else { return nil }
            let data = Data(text.utf8)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
    }

    func restore(
        prepared: PreparedLocalBackupRestore,
        selectedItems: Set<LocalBackupItemID>
    ) async -> LocalBackupRestoreReport {
        let normalized = prepared.normalized
        let payload = normalized.payload
        let validSelection = selectedItems.intersection(prepared.availableIDs)
        var state = RestoreExecutionState()

        func resolveAsset(_ path: String) -> URL? {
            normalized.resolveAssetURL(
                archivePath: path,
                archive: prepared.archive,
                legacyZipStagingRoot: prepared.legacyLocalBooksStagingURL
            )
        }

        // 1. 自定义字体（先恢复字体，再处理排版）
        if validSelection.contains(.customFonts), let fontRecords = payload.customFonts {
            await runModule(label: String(localized: "自定义字体"), state: &state) { state in
                try await restoreFonts(fontRecords, resolveAsset: resolveAsset, into: &state.report)
            }
        }

        // 2. 本地书籍原件（仅导入原文件，保留可信书名，不自动带入进度/分组）
        if validSelection.contains(.localBookOriginals), let originals = payload.localBookOriginals {
            await runModule(label: String(localized: "本地书籍原件"), state: &state) { state in
                let outcome = try await restoreLocalBookOriginals(originals, resolveAsset: resolveAsset, into: &state.report)
                state.restoredLocalBookIDs.formUnion(outcome.knownIDs)
                if outcome.didImport { state.didChangeBookshelf = true }
            }
        }

        // 3. 书源
        if validSelection.contains(.sources), let sources = payload.sources {
            await runModule(label: String(localized: "书源"), state: &state) { state in
                try await restoreSources(sources, into: &state.report)
            }
        }

        // 4. 书架（不改阅读位置、分组、书签和笔记）
        if validSelection.contains(.bookshelf), let shelf = payload.bookshelf {
            await runModule(label: String(localized: "书架"), state: &state) { state in
                let ids = try await restoreBookshelf(shelf, resolveAsset: resolveAsset, state: &state)
                state.restoredOnlineBookIDs.formUnion(ids)
            }
        }

        // 5. 阅读历史（严格不改写章节、偏移、定位或书架状态）
        if validSelection.contains(.readingHistory), let history = payload.readingHistory {
            await runModule(label: String(localized: "阅读历史"), state: &state) { state in
                try await restoreReadingHistory(history, state: &state)
            }
        }

        // 6. 书架分组（同时处理在线与本地，不改封面和进度）
        if validSelection.contains(.bookshelfGroups), let groupsPayload = payload.bookshelfGroups {
            await runModule(label: String(localized: "书架分组"), state: &state) { state in
                try await restoreBookshelfGroups(
                    groupsPayload,
                    extraOnlineIDs: state.restoredOnlineBookIDs,
                    state: &state
                )
            }
        }

        // 7. 阅读进度（保留已有在架状态，不自动入架）
        if validSelection.contains(.readingProgress), let progressPayload = payload.readingProgress {
            await runModule(label: String(localized: "阅读进度"), state: &state) { state in
                try await restoreReadingProgress(progressPayload, state: &state)
            }
        }

        // 8. 书签与划线/笔记分别独立执行，书签数据库异常不得中断无依赖的划线/笔记恢复。
        if validSelection.contains(.bookmarks) {
            await runModule(label: String(localized: "书签"), state: &state) { state in
                let knownBookIDs = try await currentKnownBookIDs(
                    extraLocalIDs: state.restoredLocalBookIDs,
                    extraOnlineIDs: state.restoredOnlineBookIDs
                )
                try await restoreBookmarks(
                    payload.bookmarks ?? [],
                    legacyBookmarksArray: normalized.legacyBookmarksArray,
                    knownBookIDs: knownBookIDs,
                    into: &state.report
                )
            }
        }
        if validSelection.contains(.highlights) || validSelection.contains(.notes) {
            await runModule(label: String(localized: "划线与笔记"), state: &state) { state in
                let knownBookIDs = try await currentKnownBookIDs(
                    extraLocalIDs: state.restoredLocalBookIDs,
                    extraOnlineIDs: state.restoredOnlineBookIDs
                )
                try await restoreHighlightsAndNotes(
                    highlights: validSelection.contains(.highlights) ? payload.highlights : nil,
                    notes: validSelection.contains(.notes) ? payload.notes : nil,
                    knownBookIDs: knownBookIDs,
                    into: &state.report
                )
            }
        }

        // 9. 当前排版
        if validSelection.contains(.currentLayout), let layoutPayload = payload.currentLayout {
            await runModule(label: String(localized: "当前排版"), state: &state) { state in
                let changed = try applyCurrentLayout(layoutPayload, isLegacy: normalized.isLegacyFormat, into: &state.report)
                if changed {
                    state.didChangeSettings = true
                    state.report.writtenItemCount += 1
                }
            }
        }

        // 10. 我的排版方案（只恢复方案库，不切换当前排版）
        if validSelection.contains(.layoutPresets), let presetSettings = payload.layoutPresetsSettings {
            await runModule(label: String(localized: "我的排版方案"), state: &state) { state in
                _ = try MeViewModel.applyBackupSettings(
                    presetSettings,
                    userDefaults: userDefaults,
                    appearanceLibrary: appearanceLibrary
                )
                ReaderLayoutPresetStore.notifyReloaded(in: userDefaults)
                state.didChangeSettings = true
                state.report.writtenItemCount += 1
                state.report.summaryLines.append(String(localized: "我的排版方案：已恢复（未切换当前排版）"))
            }
        }

        // 11. 阅读配色（绝不使用备份中未选中的排版作为回退）
        if validSelection.contains(.readingColors), let colorsPayload = payload.readingColors {
            await runModule(label: String(localized: "阅读配色"), state: &state) { state in
                let changed = try applyReadingColors(colorsPayload, isLegacy: normalized.isLegacyFormat, into: &state.report)
                if changed {
                    state.didChangeSettings = true
                    state.report.writtenItemCount += 1
                }
            }
        }

        // 12. 搜索历史（严格遵循规范化语义，拒绝无效越界写入）
        if validSelection.contains(.searchHistory) {
            await runModule(label: String(localized: "搜索历史"), state: &state) { state in
                restoreSearchHistory(
                    items: payload.searchHistory,
                    mode: normalized.searchHistoryMode,
                    into: &state.report
                )
            }
        }

        // 13. RSS 订阅与订阅文章
        if validSelection.contains(.rssSubscriptions) || validSelection.contains(.rssArticles) {
            await runModule(label: String(localized: "RSS"), state: &state) { state in
                try restoreRSS(
                    subscriptionsJSON: validSelection.contains(.rssSubscriptions) ? payload.rssSubscriptions?.subscriptionsJSON : nil,
                    articlesJSON: validSelection.contains(.rssArticles) ? payload.rssArticles?.articlesJSON : nil,
                    into: &state.report
                )
            }
        }

        // 14. 独立设置组（统一走 `MeViewModel.applyBackupSettings`，复用旧键迁移与关联仓库同步）
        let settingGroups: [(LocalBackupItemID, [BackupSettingRecord]?, String)] = [
            (.pageTurnAndGestures, payload.pageTurnAndGesturesSettings, String(localized: "翻页和手势")),
            (.comicAndAppearanceSettings, payload.comicAndAppearanceSettings, String(localized: "外观与漫画设置")),
            (.bookshelfAndHomeSettings, payload.bookshelfAndHomeSettings, String(localized: "书架和首页设置")),
            (.searchSettings, payload.searchSettings, String(localized: "搜索设置")),
            (.speechSettings, payload.speechSettings, String(localized: "听书设置"))
        ]
        for (itemID, validatedItems, label) in settingGroups {
            guard validSelection.contains(itemID), let validatedItems else { continue }
            await runModule(label: label, state: &state) { state in
                _ = try MeViewModel.applyBackupSettings(
                    validatedItems,
                    userDefaults: userDefaults,
                    appearanceLibrary: appearanceLibrary
                )
                if itemID == .speechSettings {
                    state.report.summaryLines.append(String(localized: "听书设置：已恢复（未包含鉴权与密码）"))
                } else {
                    state.report.summaryLines.append(String(localized: "\(label)：已恢复"))
                }
                state.report.writtenItemCount += 1
                state.didChangeSettings = true
            }
        }

        // 15. WebDAV 连接设置（缺失字段保留现值；目标实质变更时强制暂停自动上传）
        if validSelection.contains(.webDAVSettings), let dav = payload.webDAVConnection {
            await runModule(label: String(localized: "WebDAV 连接设置"), state: &state) { state in
                let didPauseAutoSync = WebDAVConnectionChangeGuard.applyConnectionChange(
                    endpoint: dav.endpoint,
                    username: dav.username,
                    intervalHours: dav.autoSyncIntervalHours,
                    in: userDefaults
                )
                if let strategyRaw = dav.restoreStrategy,
                   BackupRestoreMergeStrategy(rawValue: strategyRaw) != nil {
                    userDefaults.set(strategyRaw, forKey: "webdav.restoreStrategy")
                }
                if userDefaults === UserDefaults.standard {
                    WebDAVBackgroundSyncScheduler.shared.scheduleFromCurrentSettings()
                }
                state.didChangeSettings = true
                state.report.writtenItemCount += 1
                if didPauseAutoSync {
                    state.report.warnings.append(String(localized: "检测到 WebDAV 服务器或账号变化，已暂停自动备份，请重新验证密码后再手动开启。"))
                    state.report.summaryLines.append(String(localized: "WebDAV 连接设置：已更新并暂停自动备份"))
                } else {
                    state.report.summaryLines.append(String(localized: "WebDAV 连接设置：已更新（不含密码，未自动开启同步）"))
                }
            }
        }

        if !state.report.missingFontNames.isEmpty {
            let unique = Array(Set(state.report.missingFontNames)).sorted()
            state.report.warnings.append(String(localized: "本机缺少以下字体，已保留当前正文字体：\(unique.joined(separator: "、"))"))
        }
        if state.didChangeBookshelf {
            NotificationCenter.default.post(name: .bookshelfDidChange, object: nil)
        }
        if state.didChangeSettings {
            NotificationCenter.default.post(name: .appConfigurationDidImport, object: nil)
        }
        state.report.finalizeOutcome()
        return state.report
    }

    // MARK: - 模块写入实现

    private func runModule(
        label: String,
        state: inout RestoreExecutionState,
        operation: (inout RestoreExecutionState) async throws -> Void
    ) async {
        do {
            try await operation(&state)
        } catch {
            state.report.failedItems.append(String(localized: "\(label)：\(error.localizedDescription)"))
        }
    }

    private func restoreFonts(
        _ fontRecords: [BackupFontRecord],
        resolveAsset: (String) -> URL?,
        into report: inout LocalBackupRestoreReport
    ) async throws {
        if let appearanceLibrary {
            var imported = 0
            var reused = 0
            for record in fontRecords {
                guard let fileURL = resolveAsset(record.archivePath) else {
                    report.failedItems.append(String(localized: "字体「\(record.title)」文件缺失"))
                    continue
                }
                do {
                    let outcome = try await appearanceLibrary.importFontForBackup(
                        from: fileURL,
                        expectedPostScriptName: record.postScriptName,
                        expectedSHA256: record.sha256
                    )
                    switch outcome {
                    case .imported:
                        imported += 1
                    case .reusedExisting:
                        reused += 1
                    case .conflictPreservedLocal(_, let title):
                        report.conflictingFontNames.append(title)
                    }
                } catch {
                    report.failedItems.append(String(localized: "字体「\(record.title)」：\(error.localizedDescription)"))
                }
            }
            report.writtenItemCount += imported
            report.skippedItemCount += reused
            var line = String(localized: "自定义字体：导入 \(imported) 个")
            if reused > 0 { line += String(localized: "，复用 \(reused) 个") }
            if !report.conflictingFontNames.isEmpty {
                line += String(localized: "，冲突保留本机 \(report.conflictingFontNames.count) 个")
                report.warnings.append(String(localized: "以下字体同名但内容不同，已保留本机版本：\(report.conflictingFontNames.joined(separator: "、"))"))
            }
            report.summaryLines.append(line)
        } else {
            report.failedItems.append(String(localized: "自定义字体（字体库不可用）"))
        }
    }

    private func restoreLocalBookOriginals(
        _ originals: [BackupLocalOriginalRecord],
        resolveAsset: (String) -> URL?,
        into report: inout LocalBackupRestoreReport
    ) async throws -> (knownIDs: Set<String>, didImport: Bool) {
        if let localLibrary {
            var importedCount = 0
            var skippedCount = 0
            var knownIDs = Set<String>()
            for record in originals {
                guard record.id.count == 64,
                      record.id.allSatisfy({ "0123456789abcdef".contains($0) }),
                      let format = LocalBook.Format(rawValue: record.formatRaw),
                      let fileURL = resolveAsset(record.archivePath) else {
                    report.failedItems.append(String(localized: "本地书《\(record.title)》原文件缺失或标识无效"))
                    continue
                }
                do {
                    let outcome = try await localLibrary.importOriginalForBackupRestore(
                        from: fileURL,
                        expectedBookID: record.id,
                        format: format,
                        fallbackTitle: record.title
                    )
                    switch outcome {
                    case .imported(let book):
                        importedCount += 1
                        knownIDs.insert(book.id)
                    case .alreadyExists(let book):
                        skippedCount += 1
                        knownIDs.insert(book.id)
                    case .hashMismatch:
                        report.failedItems.append(String(localized: "本地书《\(record.title)》校验不匹配"))
                    }
                } catch {
                    report.failedItems.append(String(localized: "本地书《\(record.title)》：\(error.localizedDescription)"))
                }
            }
            report.writtenItemCount += importedCount
            report.skippedItemCount += skippedCount
            var line = String(localized: "本地书籍原件：导入 \(importedCount) 本")
            if skippedCount > 0 { line += String(localized: "，保留已有 \(skippedCount) 本") }
            if importedCount > 0 || skippedCount > 0 {
                report.summaryLines.append(line)
            }
            return (knownIDs, importedCount > 0)
        } else {
            report.failedItems.append(String(localized: "本地书籍原件（本地书库不可用）"))
            return ([], false)
        }
    }

    private func restoreSources(
        _ sources: [StoredSource],
        into report: inout LocalBackupRestoreReport
    ) async throws {
        let validated = try BackupPackage.validatedSources(sources, environment: .current)
        let localSources = try await sourceRepository.fetchAll()
        let localByAlias = Dictionary(localSources.map { ($0.alias, $0) }, uniquingKeysWith: { _, latest in latest })
        var count = 0
        var skipped = 0
        defer {
            report.writtenItemCount += count
            report.skippedItemCount += skipped
            if count > 0 || skipped > 0 {
                var line = String(localized: "书源：合并 \(count) 个")
                if skipped > 0 { line += String(localized: "，保留较新 \(skipped) 个") }
                report.summaryLines.append(line)
            }
        }
        for source in validated {
            if let local = localByAlias[source.alias], local.updatedAt > source.updatedAt {
                skipped += 1
                continue
            }
            _ = try await sourceRepository.upsert(source)
            count += 1
        }
        if count == 0 && skipped == 0 {
            report.summaryLines.append(String(localized: "书源：合并 0 个"))
        }
    }

    private func restoreBookshelf(
        _ shelf: BackupBookshelfPayload,
        resolveAsset: (String) -> URL?,
        state: inout RestoreExecutionState
    ) async throws -> Set<String> {
        let progressLimit = max(50_000, try await progressRepository.count())
        let existingProgress = try await progressRepository.fetchAll(limit: progressLimit)
        let existingByID = Dictionary(existingProgress.map { ($0.bookID, $0) }, uniquingKeysWith: { _, latest in latest })
        var restoredOnlineIDs = Set<String>()
        var localUpdated = 0
        defer {
            state.report.writtenItemCount += restoredOnlineIDs.count + localUpdated
            if !restoredOnlineIDs.isEmpty || localUpdated > 0 {
                state.didChangeBookshelf = true
                var line = String(localized: "书架：处理在线书籍 \(restoredOnlineIDs.count) 本")
                if localUpdated > 0 { line += String(localized: "，更新本地书资料 \(localUpdated) 本") }
                state.report.summaryLines.append(line)
            }
        }

        for book in shelf.onlineBooks {
            let entry: ReadingProgressEntry
            if let existing = existingByID[book.bookID] {
                entry = ReadingProgressEntry(
                    bookID: existing.bookID,
                    bookTitle: existing.bookTitle.isEmpty ? book.bookTitle : existing.bookTitle,
                    author: existing.author.isEmpty ? book.author : existing.author,
                    coverURL: existing.coverURL.isEmpty ? book.coverURL : existing.coverURL,
                    coverLocalPath: existing.coverLocalPath,
                    chapterURL: existing.chapterURL,
                    chapterTitle: existing.chapterTitle,
                    offset: existing.offset,
                    createdAt: existing.createdAt,
                    updatedAt: existing.updatedAt,
                    locator: existing.locator,
                    isInBookshelf: true
                )
            } else {
                entry = ReadingProgressEntry(
                    bookID: book.bookID,
                    bookTitle: book.bookTitle,
                    author: book.author,
                    coverURL: book.coverURL,
                    coverLocalPath: "",
                    chapterURL: "",
                    chapterTitle: "",
                    offset: 0,
                    createdAt: book.createdAt,
                    updatedAt: Date(timeIntervalSince1970: 0),
                    locator: nil,
                    isInBookshelf: true
                )
            }
            try await progressRepository.saveReplacingNewer(entry)
            restoredOnlineIDs.insert(book.bookID)
        }

        if !shelf.onlineExtras.isEmpty {
            if let extrasRepo = bookDataStore?.bookExtras {
                for extra in shelf.onlineExtras {
                    try await extrasRepo.update(bookID: extra.bookID) { current in
                        current.customCover = extra.customCover
                        current.customIntro = extra.customIntro
                        current.stopUpdate = extra.stopUpdate
                        current.totalChapterNum = extra.totalChapterNum
                        current.lastCheckTime = extra.lastCheckTime
                        current.customTag = extra.customTag
                        current.extraJSON = extra.extraJSON
                    }
                }
            } else {
                state.report.failedItems.append(String(localized: "书籍扩展资料（数据库不可用）"))
            }
        }

        if let overrideJSON = shelf.readingModeOverrideJSON,
           BookReadingModeOverrideStore.isValidBackupJSON(overrideJSON) {
            userDefaults.set(overrideJSON, forKey: LocalBackupSettingPartition.bookReadingModeOverrideKey)
            if userDefaults === UserDefaults.standard {
                BookReadingModeOverrideStore.shared.reloadFromDefaults()
            }
            state.didChangeSettings = true
        }

        if let localLibrary, !shelf.localMetadata.isEmpty {
            try await localLibrary.reloadForBackup()
            for meta in shelf.localMetadata {
                var coverData: Data?
                if let coverPath = meta.customCoverArchivePath {
                    guard let coverURL = resolveAsset(coverPath) else {
                        state.report.failedItems.append(String(localized: "本地书《\(meta.title)》自定义封面缺失"))
                        continue
                    }
                    do {
                        coverData = try Data(contentsOf: coverURL)
                    } catch {
                        state.report.failedItems.append(String(localized: "本地书《\(meta.title)》自定义封面读取失败：\(error.localizedDescription)"))
                        continue
                    }
                }
                let applied = try await localLibrary.applyRestoredShelfMetadata(
                    id: meta.id,
                    title: meta.title,
                    author: meta.author,
                    tags: meta.tags,
                    introduction: meta.introduction,
                    txtChapterPattern: meta.txtChapterPattern,
                    txtChapterTitleReplacement: meta.txtChapterTitleReplacement,
                    fanjianMode: meta.fanjianMode,
                    coverData: coverData
                )
                if applied { localUpdated += 1 }
            }
        }

        if restoredOnlineIDs.isEmpty && localUpdated == 0 {
            state.report.summaryLines.append(String(localized: "书架：处理在线书籍 0 本"))
        }
        return restoredOnlineIDs
    }

    private func restoreReadingHistory(
        _ history: [BackupReadingHistoryRecord],
        state: inout RestoreExecutionState
    ) async throws {
        let progressLimit = max(50_000, try await progressRepository.count())
        let existingProgress = try await progressRepository.fetchAll(limit: progressLimit)
        let existingByID = Dictionary(existingProgress.map { ($0.bookID, $0) }, uniquingKeysWith: { _, latest in latest })
        var updatedCount = 0
        defer {
            state.report.writtenItemCount += updatedCount
            if updatedCount > 0 {
                state.didChangeBookshelf = true
            }
            state.report.summaryLines.append(String(localized: "阅读历史：合并 \(updatedCount) 条"))
        }

        for record in history {
            if let existing = existingByID[record.bookID] {
                let hasProgress = LocalBackupRestorePlanBuilder.hasMeaningfulReadingProgress(existing)
                let needsDisplayFill = (existing.bookTitle.isEmpty && !record.bookTitle.isEmpty)
                    || (existing.author.isEmpty && !record.author.isEmpty)
                    || (existing.coverURL.isEmpty && !record.coverURL.isEmpty)
                let canAdvanceTime = !existing.isInBookshelf && !hasProgress && record.updatedAt > existing.updatedAt
                guard needsDisplayFill || canAdvanceTime else { continue }

                // 严格保留既有章节、偏移、定位与在架状态；只补空展示字段或在无进度占位行推进阅读时间。
                let merged = ReadingProgressEntry(
                    bookID: existing.bookID,
                    bookTitle: existing.bookTitle.isEmpty ? record.bookTitle : existing.bookTitle,
                    author: existing.author.isEmpty ? record.author : existing.author,
                    coverURL: existing.coverURL.isEmpty ? record.coverURL : existing.coverURL,
                    coverLocalPath: existing.coverLocalPath,
                    chapterURL: existing.chapterURL,
                    chapterTitle: existing.chapterTitle,
                    offset: existing.offset,
                    createdAt: min(existing.createdAt, record.createdAt),
                    updatedAt: canAdvanceTime ? record.updatedAt : existing.updatedAt,
                    locator: existing.locator,
                    isInBookshelf: existing.isInBookshelf
                )
                try await progressRepository.saveReplacingNewer(merged)
                updatedCount += 1
            } else {
                let placeholder = ReadingProgressEntry(
                    bookID: record.bookID,
                    bookTitle: record.bookTitle,
                    author: record.author,
                    coverURL: record.coverURL,
                    coverLocalPath: "",
                    chapterURL: "",
                    chapterTitle: "",
                    offset: 0,
                    createdAt: record.createdAt,
                    updatedAt: record.updatedAt,
                    locator: nil,
                    isInBookshelf: false
                )
                try await progressRepository.saveReplacingNewer(placeholder)
                updatedCount += 1
            }
        }
    }

    private func restoreBookshelfGroups(
        _ groupsPayload: BackupBookshelfGroupsPayload,
        extraOnlineIDs: Set<String>,
        state: inout RestoreExecutionState
    ) async throws {
        var groupCount = 0
        var assigned = 0
        var skippedMissing = 0
        defer {
            state.report.writtenItemCount += groupCount + assigned
            if groupCount > 0 || assigned > 0 {
                state.didChangeBookshelf = true
            }
            state.report.skippedMissingBookItems += skippedMissing
            var line = String(localized: "书架分组：合并 \(groupCount) 组，归属 \(assigned) 本")
            if skippedMissing > 0 { line += String(localized: "，缺书跳过 \(skippedMissing) 本") }
            state.report.summaryLines.append(line)
        }
        if let incomingJSON = groupsPayload.customGroupsJSON, !incomingJSON.isEmpty {
            let incomingGroups = BookshelfCustomGroups.decode(incomingJSON)
            let existingRaw = userDefaults.string(forKey: LocalBackupSettingPartition.bookshelfCustomGroupsKey) ?? ""
            var merged = BookshelfCustomGroups.decode(existingRaw)
            var seenIDs = Set(merged.map(\.id))
            for group in incomingGroups where seenIDs.insert(group.id).inserted {
                merged.append(group)
            }
            if let encoded = try? JSONEncoder().encode(merged),
               let text = String(data: encoded, encoding: .utf8) {
                userDefaults.set(text, forKey: LocalBackupSettingPartition.bookshelfCustomGroupsKey)
                state.didChangeSettings = true
            }
            groupCount = incomingGroups.count
        }
        let progressLimit = max(50_000, try await progressRepository.count())
        let existingOnlineIDs = Set((try await progressRepository.fetchAll(limit: progressLimit)).map(\.bookID))
            .union(extraOnlineIDs)
        if let localLibrary, !localLibrary.hasLoadedOnce {
            try await localLibrary.reloadForBackup()
        }
        let onlineAssignments = groupsPayload.assignments.filter { $0.scope == .online }
        if !onlineAssignments.isEmpty, bookDataStore?.bookExtras == nil {
            state.report.failedItems.append(String(localized: "在线书架分组（数据库不可用）"))
        }
        for assignment in groupsPayload.assignments {
            switch assignment.scope {
            case .online:
                guard let extrasRepo = bookDataStore?.bookExtras else { continue }
                guard existingOnlineIDs.contains(assignment.bookID) else {
                    skippedMissing += 1
                    continue
                }
                try await extrasRepo.setGroupID(assignment.groupID, bookID: assignment.bookID)
                assigned += 1
            case .local:
                guard let localLibrary else {
                    skippedMissing += 1
                    continue
                }
                let ok = try await localLibrary.applyRestoredGroupID(assignment.groupID, forBookID: assignment.bookID)
                if ok { assigned += 1 } else { skippedMissing += 1 }
            }
        }
    }

    private func restoreReadingProgress(
        _ progressPayload: BackupReadingProgressPayload,
        state: inout RestoreExecutionState
    ) async throws {
        let progressLimit = max(50_000, try await progressRepository.count())
        let existingProgress = try await progressRepository.fetchAll(limit: progressLimit)
        let existingByID = Dictionary(existingProgress.map { ($0.bookID, $0) }, uniquingKeysWith: { _, latest in latest })
        var onlineCount = 0
        var comicCount = 0
        var localCount = 0
        defer {
            state.report.writtenItemCount += onlineCount + comicCount + localCount
            if onlineCount > 0 || comicCount > 0 || localCount > 0 {
                state.didChangeBookshelf = true
            }
            var line = String(localized: "阅读进度：更新在线 \(onlineCount) 条")
            if comicCount > 0 { line += String(localized: "，漫画 \(comicCount) 条") }
            if localCount > 0 { line += String(localized: "，本地 \(localCount) 本") }
            state.report.summaryLines.append(line)
        }

        for record in progressPayload.online {
            let existing = existingByID[record.bookID]
            let hasExistingProgress = existing.map(LocalBackupRestorePlanBuilder.hasMeaningfulReadingProgress) ?? false
            // 无既有进度（如仅先恢复了书架或历史占位）时可直接补齐进度；已有进度时仅接收更新版本。
            if let existing, hasExistingProgress, existing.updatedAt >= record.updatedAt {
                state.report.skippedItemCount += 1
                continue
            }
            let entry = ReadingProgressEntry(
                bookID: record.bookID,
                bookTitle: (existing?.bookTitle.isEmpty == false) ? existing!.bookTitle : record.bookTitle,
                author: (existing?.author.isEmpty == false) ? existing!.author : record.author,
                coverURL: (existing?.coverURL.isEmpty == false) ? existing!.coverURL : record.coverURL,
                coverLocalPath: existing?.coverLocalPath ?? "",
                chapterURL: record.chapterURL,
                chapterTitle: record.chapterTitle,
                offset: record.offset,
                createdAt: existing?.createdAt ?? record.createdAt,
                updatedAt: record.updatedAt,
                locator: record.locator,
                isInBookshelf: existing?.isInBookshelf ?? false
            )
            try await progressRepository.saveReplacingNewer(entry)
            onlineCount += 1
        }

        if !progressPayload.comic.isEmpty {
            if let comicRepo = bookDataStore?.comicProgress {
                for locator in progressPayload.comic {
                    let saved = try await comicRepo.saveAtomic(locator: locator, generalProgress: nil)
                    if saved { comicCount += 1 }
                }
            } else {
                state.report.failedItems.append(String(localized: "漫画阅读进度（数据库不可用）"))
            }
        }

        if let localLibrary, !progressPayload.local.isEmpty {
            try await localLibrary.reloadForBackup()
            for record in progressPayload.local {
                let ok = try await localLibrary.applyRestoredProgressOnly(
                    id: record.bookID,
                    chapterIndex: record.chapterIndex,
                    progression: record.progression,
                    resourcePath: record.lastResourcePath,
                    textOffset: record.textOffset,
                    comicPageOffset: record.comicPageOffset,
                    lastReadAt: record.lastReadAt
                )
                if ok { localCount += 1 } else { state.report.skippedItemCount += 1 }
            }
        }
    }

    private func restoreBookmarks(
        _ items: [BookmarkEntry],
        legacyBookmarksArray: [String]?,
        knownBookIDs: Set<String>,
        into report: inout LocalBackupRestoreReport
    ) async throws {
        var didReportRepo = false
        if !items.isEmpty {
            guard let bookDataStore else {
                report.failedItems.append(String(localized: "书签（书签仓库不可用）"))
                return
            }
            let outcome = try await bookDataStore.restoreBookmarks(
                items,
                accepted: knownBookIDs,
                overwrite: { _ in false }
            )
            report.writtenItemCount += outcome.restoredCount
            report.skippedMissingBookItems += outcome.skippedMissingBookCount
            var line = String(localized: "书签：恢复 \(outcome.restoredCount) 条")
            if outcome.skippedMissingBookCount > 0 {
                line += String(localized: "，缺书跳过 \(outcome.skippedMissingBookCount) 条")
            }
            report.summaryLines.append(line)
            didReportRepo = true
        }
        if let legacyBookmarksArray {
            var merged = userDefaults.stringArray(forKey: LocalBackupSettingPartition.legacyBookmarksKey) ?? []
            var seen = Set(merged)
            var added = 0
            for bookmark in legacyBookmarksArray where seen.insert(bookmark).inserted {
                merged.append(bookmark)
                added += 1
            }
            userDefaults.set(merged, forKey: LocalBackupSettingPartition.legacyBookmarksKey)
            report.writtenItemCount += added
            if !didReportRepo || added > 0 {
                report.summaryLines.append(String(localized: "书签：合并旧版书签 \(added) 条"))
            }
        }
    }

    private func restoreHighlightsAndNotes(
        highlights: [BackupHighlightRecord]?,
        notes: [BackupNoteRecord]?,
        knownBookIDs: Set<String>,
        into report: inout LocalBackupRestoreReport
    ) async throws {
        guard let annotationsRepo = bookDataStore?.annotations else {
            report.failedItems.append(String(localized: "划线/笔记（标注仓库不可用）"))
            return
        }
        // 读取失败必须直接抛错，严禁当成空库覆盖本机标注。
        let existingAll = try await annotationsRepo.fetchAll()
        var existingByID = Dictionary(existingAll.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        // 自动回收已被用户删除的标注/书籍残留的待补齐状态。
        var pendingStates = loadPendingAnnotationStates().filter { existingByID[$0.key] != nil }

        let highlightByID = Dictionary((highlights ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let noteByID = Dictionary((notes ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let allIDs = Set(highlightByID.keys).union(noteByID.keys)

        var highlightCount = 0
        var noteCount = 0
        var skippedMissing = 0
        var skippedNewerOrUnchanged = 0
        defer {
            savePendingAnnotationStates(pendingStates)
            report.writtenItemCount += highlightCount + noteCount
            report.skippedItemCount += skippedNewerOrUnchanged
            report.skippedMissingBookItems += skippedMissing
            if highlights != nil {
                report.summaryLines.append(String(localized: "划线：恢复 \(highlightCount) 处"))
            }
            if notes != nil {
                report.summaryLines.append(String(localized: "笔记：恢复 \(noteCount) 条"))
            }
        }

        for id in allIDs {
            let incomingHighlight = highlightByID[id]
            let incomingNote = noteByID[id]
            let targetBookID = incomingHighlight?.bookID ?? incomingNote?.bookID ?? ""
            guard knownBookIDs.contains(targetBookID) else {
                skippedMissing += 1
                continue
            }

            if let existing = existingByID[id] {
                var merged = existing
                var changed = false
                var didApplyHighlight = false
                var didApplyNote = false
                var nextState = pendingStates[id] ?? PendingAnnotationFieldState()
                let existingNoteHash = PendingAnnotationFieldState.noteDigest(existing.noteText)

                if let h = incomingHighlight {
                    let matchesPendingH = nextState.pendingHighlightAt == h.updatedAt
                        && existing.updatedAt == h.updatedAt
                        && existing.style.rawValue == nextState.expectedStyleRaw
                        && existing.color.rawValue == nextState.expectedColorRaw
                    if h.updatedAt > existing.updatedAt || matchesPendingH {
                        let willAdvanceTime = h.updatedAt > existing.updatedAt
                        merged.style = h.style
                        merged.color = h.color
                        merged.updatedAt = max(existing.updatedAt, h.updatedAt)
                        nextState.pendingHighlightAt = nil
                        nextState.expectedStyleRaw = nil
                        nextState.expectedColorRaw = nil
                        // 仅在单独恢复划线且推进时间时记录笔记摘要（不保存明文）。
                        if incomingNote == nil && willAdvanceTime {
                            nextState.pendingNoteAt = h.updatedAt
                            nextState.expectedNoteTextHash = existingNoteHash
                        }
                        changed = true
                        didApplyHighlight = true
                    } else if existing.updatedAt > h.updatedAt
                                || (nextState.pendingHighlightAt == h.updatedAt
                                    && (existing.style.rawValue != nextState.expectedStyleRaw
                                        || existing.color.rawValue != nextState.expectedColorRaw)) {
                        nextState.pendingHighlightAt = nil
                        nextState.expectedStyleRaw = nil
                        nextState.expectedColorRaw = nil
                    }
                }
                if let n = incomingNote {
                    let matchesPendingN = nextState.pendingNoteAt == n.updatedAt
                        && existing.updatedAt == n.updatedAt
                        && existingNoteHash == nextState.expectedNoteTextHash
                    let canBackfillEmptyNote = n.updatedAt == existing.updatedAt && !existing.hasNote && nextState.pendingNoteAt == nil
                    if n.updatedAt > existing.updatedAt || matchesPendingN || canBackfillEmptyNote {
                        let willAdvanceTime = n.updatedAt > existing.updatedAt
                        merged.noteText = n.noteText
                        merged.updatedAt = max(merged.updatedAt, n.updatedAt)
                        nextState.pendingNoteAt = nil
                        nextState.expectedNoteTextHash = nil
                        if incomingHighlight == nil && willAdvanceTime {
                            nextState.pendingHighlightAt = n.updatedAt
                            nextState.expectedStyleRaw = existing.style.rawValue
                            nextState.expectedColorRaw = existing.color.rawValue
                        }
                        changed = true
                        didApplyNote = true
                    } else if existing.updatedAt > n.updatedAt
                                || (nextState.pendingNoteAt == n.updatedAt
                                    && existingNoteHash != nextState.expectedNoteTextHash) {
                        nextState.pendingNoteAt = nil
                        nextState.expectedNoteTextHash = nil
                    }
                }

                if changed {
                    // 严格在数据库写入成功后才更新待补齐状态和计数，避免写入失败后丢状态。
                    try await annotationsRepo.save(merged)
                    existingByID[id] = merged
                    if didApplyHighlight { highlightCount += 1 }
                    if didApplyNote { noteCount += 1 }
                } else {
                    skippedNewerOrUnchanged += 1
                }
                if incomingHighlight != nil && incomingNote != nil {
                    pendingStates.removeValue(forKey: id)
                } else {
                    pendingStates[id] = nextState.isEmpty ? nil : nextState
                }
            } else if let h = incomingHighlight, let n = incomingNote {
                let entry = makeAnnotationEntry(
                    from: h,
                    noteText: n.noteText,
                    createdAt: min(h.createdAt, n.createdAt),
                    updatedAt: max(h.updatedAt, n.updatedAt)
                )
                try await annotationsRepo.save(entry)
                pendingStates.removeValue(forKey: id)
                existingByID[id] = entry
                highlightCount += 1
                noteCount += 1
            } else if let h = incomingHighlight {
                let entry = makeAnnotationEntry(from: h, noteText: nil)
                try await annotationsRepo.save(entry)
                pendingStates[id] = PendingAnnotationFieldState(
                    pendingHighlightAt: nil,
                    pendingNoteAt: h.updatedAt,
                    expectedStyleRaw: nil,
                    expectedColorRaw: nil,
                    expectedNoteTextHash: nil
                )
                existingByID[id] = entry
                highlightCount += 1
            } else if let n = incomingNote {
                let entry = makeAnnotationEntry(from: n)
                try await annotationsRepo.save(entry)
                pendingStates[id] = PendingAnnotationFieldState(
                    pendingHighlightAt: n.updatedAt,
                    pendingNoteAt: nil,
                    expectedStyleRaw: BookHighlightStyle.underline.rawValue,
                    expectedColorRaw: BookHighlightColor.terracotta.rawValue,
                    expectedNoteTextHash: nil
                )
                existingByID[id] = entry
                noteCount += 1
            }
        }
    }

    private func applyCurrentLayout(
        _ layoutPayload: BackupCurrentLayoutPayload,
        isLegacy: Bool,
        into report: inout LocalBackupRestoreReport
    ) throws -> Bool {
        var filtered = layoutPayload.settings
        if let fontIndex = filtered.firstIndex(where: { $0.key == "tr_fontName" }) {
            let requestedFont = filtered[fontIndex].value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !requestedFont.isEmpty && !isFontAvailable(postScriptName: requestedFont) {
                report.missingFontNames.append(layoutPayload.fontDisplayName ?? requestedFont)
                filtered.remove(at: fontIndex)
            }
        }
        if !filtered.isEmpty {
            _ = try MeViewModel.applyBackupSettings(
                filtered,
                userDefaults: userDefaults,
                appearanceLibrary: appearanceLibrary
            )
        }
        if layoutPayload.globalDayLayoutJSON != nil || layoutPayload.globalNightLayoutJSON != nil {
            let existing = userDefaults.string(forKey: LocalBackupSettingPartition.globalAppearanceKey)
            let canonicalLayoutJSON = layoutPayload.globalDayLayoutJSON ?? layoutPayload.globalNightLayoutJSON
            if let merged = LocalBackupSettingPartition.mergingGlobalAppearanceJSON(
                existingJSON: existing,
                colors: nil,
                dayLayoutJSON: canonicalLayoutJSON,
                nightLayoutJSON: canonicalLayoutJSON
            ) {
                userDefaults.set(merged, forKey: LocalBackupSettingPartition.globalAppearanceKey)
                ReaderPreferencesStore.notifyGlobalAppearanceReloaded(in: userDefaults)
            }
        }
        ReaderPreferencesStore.notifyStandardLayoutReloaded(in: userDefaults)
        if let fontName = filtered.first(where: { $0.key == "tr_fontName" })?.value {
            NotificationCenter.default.post(
                name: .readerFontDidChange,
                object: nil,
                userInfo: ["fontName": fontName]
            )
        }
        report.summaryLines.append(String(localized: "当前排版：已恢复"))
        return !filtered.isEmpty || layoutPayload.globalDayLayoutJSON != nil || layoutPayload.globalNightLayoutJSON != nil
    }

    private func applyReadingColors(
        _ colorsPayload: BackupReadingColorsPayload,
        isLegacy: Bool,
        into report: inout LocalBackupRestoreReport
    ) throws -> Bool {
        let validated = colorsPayload.settings
        if !validated.isEmpty {
            _ = try MeViewModel.applyBackupSettings(
                validated,
                userDefaults: userDefaults,
                appearanceLibrary: appearanceLibrary
            )
        }
        var didWriteGlobal = false
        if let globalColors = colorsPayload.globalAppearanceColors {
            let existing = userDefaults.string(forKey: LocalBackupSettingPartition.globalAppearanceKey)
            // 安全约束：仅用本机当前有效排版补全缺失结构（按真实设备类型），严禁读取未选中的备份排版。
            let localLayoutJSON = existing == nil
                ? ReaderPreferencesStore.currentStandardLayoutJSON(in: userDefaults, deviceClass: deviceClass)
                : nil
            if let merged = LocalBackupSettingPartition.mergingGlobalAppearanceJSON(
                existingJSON: existing,
                colors: globalColors,
                dayLayoutJSON: nil,
                nightLayoutJSON: nil,
                localFallbackDayLayoutJSON: localLayoutJSON,
                localFallbackNightLayoutJSON: localLayoutJSON
            ) {
                userDefaults.set(merged, forKey: LocalBackupSettingPartition.globalAppearanceKey)
                if let result = ReaderPreferencesStore.decodeAppearanceProfileWithMigrationInfo(
                    defaults: userDefaults,
                    key: LocalBackupSettingPartition.globalAppearanceKey,
                    migrationSafeArea: nil
                ) {
                    let reconciled = ReaderPreferencesStore.reconcileGlobalAppearanceForRestore(
                        result.profile,
                        using: appearanceLibrary
                    )
                    if let encoded = try? JSONEncoder().encode(reconciled.profile),
                       let json = String(data: encoded, encoding: .utf8) {
                        userDefaults.set(json, forKey: LocalBackupSettingPartition.globalAppearanceKey)
                    }
                }
                ReaderPreferencesStore.notifyGlobalAppearanceReloaded(in: userDefaults)
                didWriteGlobal = true
            } else {
                report.warnings.append(String(localized: "本机缺少有效的日夜外观排版基准，已跳过写入全局配色方案。"))
            }
        }
        report.summaryLines.append(String(localized: "阅读配色：已恢复"))
        return !validated.isEmpty || didWriteGlobal
    }

    private func restoreSearchHistory(
        items: [String]?,
        mode: LocalBackupSearchHistoryRestoreMode,
        into report: inout LocalBackupRestoreReport
    ) {
        switch mode {
        case .none:
            report.warnings.append(String(localized: "此备份不含可写入的搜索历史，本机搜索词保持不变。"))
        case .clear:
            saveSearchHistoryUseCase.clear()
            report.writtenItemCount += 1
            report.summaryLines.append(String(localized: "搜索历史：已清空"))
        case .replace(let count):
            let words = items ?? []
            saveSearchHistoryUseCase.clear()
            for keyword in words.reversed() {
                saveSearchHistoryUseCase.save(keyword: keyword)
            }
            report.writtenItemCount += count
            report.summaryLines.append(String(localized: "搜索历史：已替换为 \(count) 条"))
        case .merge:
            let words = items ?? []
            for keyword in words.reversed() {
                saveSearchHistoryUseCase.save(keyword: keyword)
            }
            report.writtenItemCount += words.count
            report.summaryLines.append(String(localized: "搜索历史：已合并 \(words.count) 条"))
        }
    }

    private func restoreRSS(
        subscriptionsJSON: String?,
        articlesJSON: String?,
        into report: inout LocalBackupRestoreReport
    ) throws {
        let store = rssStoreFactory(userDefaults)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // 读取失败必须直接抛错并放弃写入，禁止用空数组参与全量替换。
        let existingSubscriptions = try store.loadSubscriptionsResult().get()
        let existingArticles = try store.loadArticlesResult().get()

        let targetSubscriptions: [RSSSubscription]
        var restoredSubCount = 0
        if let subscriptionsJSON, let data = subscriptionsJSON.data(using: .utf8) {
            let incoming = try decoder.decode([RSSSubscription].self, from: data)
            var mergedByID = Dictionary(existingSubscriptions.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            for sub in incoming {
                mergedByID[sub.id] = sub
                restoredSubCount += 1
            }
            targetSubscriptions = Array(mergedByID.values)
        } else {
            targetSubscriptions = existingSubscriptions
        }

        let validSubIDs = Set(targetSubscriptions.map(\.id))
        let targetArticles: [RSSArticleRecord]
        var restoredArticleCount = 0
        var skippedMissing = 0
        if let articlesJSON, let data = articlesJSON.data(using: .utf8) {
            let incoming = try decoder.decode([RSSArticleRecord].self, from: data)
            var mergedByID = Dictionary(existingArticles.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            for article in incoming {
                guard validSubIDs.contains(article.subscriptionID) else {
                    skippedMissing += 1
                    continue
                }
                mergedByID[article.id] = article
                restoredArticleCount += 1
            }
            targetArticles = Array(mergedByID.values)
        } else {
            targetArticles = existingArticles
        }

        guard store.replaceAll(subscriptions: targetSubscriptions, articles: targetArticles) else {
            throw ReaderError.storageFailure(String(localized: "RSS 备份恢复失败，原有数据已保留。"))
        }
        if subscriptionsJSON != nil {
            report.writtenItemCount += restoredSubCount
            report.summaryLines.append(String(localized: "RSS 订阅：已恢复 \(restoredSubCount) 个"))
        }
        if articlesJSON != nil {
            report.writtenItemCount += restoredArticleCount
            var line = String(localized: "订阅文章：已恢复 \(restoredArticleCount) 篇")
            if skippedMissing > 0 {
                line += String(localized: "，缺订阅跳过 \(skippedMissing) 篇")
            }
            report.summaryLines.append(line)
            report.skippedMissingSubscriptionArticles += skippedMissing
        }
    }

    // MARK: - 辅助工具

    private func currentKnownBookIDs(
        extraLocalIDs: Set<String>,
        extraOnlineIDs: Set<String>
    ) async throws -> Set<String> {
        var ids = extraOnlineIDs
        let progressLimit = max(50_000, try await progressRepository.count())
        let online = try await progressRepository.fetchAll(limit: progressLimit)
        ids.formUnion(online.map(\.bookID))
        if let localLibrary {
            let localBooks = try await localLibrary.snapshotForBackup()
            for book in localBooks where book.pendingArchiveRestore != true {
                ids.insert(LocalBookReadAloudSource.bookID(for: book))
            }
        }
        for localID in extraLocalIDs {
            ids.insert(LocalBookReadAloudSource.bookIDPrefix + localID)
            ids.insert(localID)
        }
        return ids
    }

    private func makeAnnotationEntry(
        from highlight: BackupHighlightRecord,
        noteText: String?,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) -> BookAnnotationEntry {
        BookAnnotationEntry(
            id: highlight.id,
            bookID: highlight.bookID,
            sourceID: highlight.sourceID,
            chapterID: highlight.chapterID,
            chapterURL: highlight.chapterURL,
            chapterTitle: highlight.chapterTitle,
            chapterIndex: highlight.chapterIndex,
            utf16Location: highlight.utf16Location,
            utf16Length: highlight.utf16Length,
            quoteText: highlight.quoteText,
            prefixContext: highlight.prefixContext,
            suffixContext: highlight.suffixContext,
            style: highlight.style,
            color: highlight.color,
            noteText: noteText,
            createdAt: createdAt ?? highlight.createdAt,
            updatedAt: updatedAt ?? highlight.updatedAt
        )
    }

    private func makeAnnotationEntry(from note: BackupNoteRecord) -> BookAnnotationEntry {
        BookAnnotationEntry(
            id: note.id,
            bookID: note.bookID,
            sourceID: note.sourceID,
            chapterID: note.chapterID,
            chapterURL: note.chapterURL,
            chapterTitle: note.chapterTitle,
            chapterIndex: note.chapterIndex,
            utf16Location: note.utf16Location,
            utf16Length: note.utf16Length,
            quoteText: note.quoteText,
            prefixContext: note.prefixContext,
            suffixContext: note.suffixContext,
            style: .underline,
            color: .terracotta,
            noteText: note.noteText,
            createdAt: note.createdAt,
            updatedAt: note.updatedAt
        )
    }

    private func isFontAvailable(postScriptName: String) -> Bool {
        if let appearanceLibrary,
           appearanceLibrary.fontOptions.contains(where: { $0.fontName == postScriptName }) {
            return true
        }
        return !ReaderFontOption.normalizedFontName(postScriptName).isEmpty
    }

    private func loadPendingAnnotationStates() -> [String: PendingAnnotationFieldState] {
        guard let data = userDefaults.data(forKey: LocalBackupSettingPartition.annotationFieldPendingKey),
              let decoded = try? JSONDecoder().decode([String: PendingAnnotationFieldState].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func savePendingAnnotationStates(_ states: [String: PendingAnnotationFieldState]) {
        if states.isEmpty {
            userDefaults.removeObject(forKey: LocalBackupSettingPartition.annotationFieldPendingKey)
        } else if let data = try? JSONEncoder().encode(states) {
            userDefaults.set(data, forKey: LocalBackupSettingPartition.annotationFieldPendingKey)
        }
    }
}
