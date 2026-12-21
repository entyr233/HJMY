//
//  LocalBackupArchivePackage.swift
//  mtsk
//
//  红笺墨语单文件选择性备份容器（`.mtskarchive`）。
//  采用 ZIP（stored，流式写入）打包清单、结构化载荷 JSON、自定义字体文件与可选本地书籍原件。
//  不把大字体或本地书原件转为 Base64 塞进 50 MiB JSON；同时兼容读取旧 V1/V2 `.mtskbackup` / `.json`
//  与旧 `LocalBookArchive` `.zip`。纯 Foundation + CryptoKit + LibArchiveKit。
//

import Foundation
import CryptoKit
import LibArchiveKit

enum LocalBackupArchiveFormat {
    static let formatIdentifier = "com.mantou.mtsk.backup-archive"
    static let fileExtension = "mtskarchive"
    static let currentVersion = 1
    static let manifestFileName = "backup-manifest.json"
    static let payloadFileName = "payload.json"
    static let maximumManifestBytes = 4 * 1024 * 1024
    static let maximumPayloadBytes = 100 * 1024 * 1024
    static let maximumFontFileBytes: Int64 = 300 * 1024 * 1024
    static let maximumArchiveBytes: Int64 = LocalBookArchive.maximumArchiveBytes
    static let maximumEntries = 20_000

    /// 校验一个 `.zip` 是否为旧版 `LocalBookArchive`（含合法 `manifest.json` 的 books 数组）。
    /// 普通 ZIP 或书架整本导出 ZIP 必须返回 `false`。
    static func looksLikeLocalBookArchiveZip(at url: URL) -> Bool {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("localbooks-probe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let manifestData = try LocalBookArchive.readManifestData(from: url)
            guard let manifestData else { return false }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let manifest = try decoder.decode(LocalBookArchiveManifest.self, from: manifestData)
            return (1...LocalBookArchiveManifest.currentVersion).contains(manifest.version)
        } catch {
            return false
        }
    }
}

enum LocalBackupArchiveError: LocalizedError {
    case emptySelection
    case invalidArchive(String)
    case missingAsset(String)
    case tooLarge(String)
    case configurationFileDetected

    var errorDescription: String? {
        switch self {
        case .emptySelection:
            return String(localized: "请至少选择一项要备份或恢复的内容。")
        case .invalidArchive(let reason):
            return reason
        case .missingAsset(let reason):
            return reason
        case .tooLarge(let reason):
            return reason
        case .configurationFileDetected:
            return String(localized: "这是配置文件（.mtskconfig），请在「设置 → 配置迁移与重置」中导入。")
        }
    }
}

// MARK: - 清单与载荷数据结构

struct LocalBackupArchiveManifest: Codable, Equatable, Sendable {
    let format: String
    let version: Int
    let exportedAt: Date
    let includedItems: [LocalBackupItemID]
    let files: [String: ICloudBackupPackage.Entry]
}

struct BackupShelfBookRecord: Codable, Equatable, Sendable {
    let bookID: String
    let bookTitle: String
    let author: String
    let coverURL: String
    let createdAt: Date
    let updatedAt: Date
}

/// 书架扩展资料（不含 `groupID`，避免单选书架时改写分组）。
struct BackupShelfBookExtraRecord: Codable, Equatable, Sendable {
    let bookID: String
    let customCover: String?
    let customIntro: String?
    let stopUpdate: Bool
    let totalChapterNum: Int
    let lastCheckTime: Date
    let customTag: String?
    let extraJSON: String?
}

/// 书籍所属分组映射（同时兼容在线书与本地书）。
struct BackupBookGroupAssignment: Codable, Equatable, Sendable {
    enum Scope: String, Codable, Sendable {
        case online
        case local
    }
    let scope: Scope
    let bookID: String
    let groupID: String
}

struct BackupBookshelfGroupsPayload: Codable, Equatable, Sendable {
    let customGroupsJSON: String?
    let assignments: [BackupBookGroupAssignment]
}

/// 在线阅读进度（恢复时不改变 `isInBookshelf`）。
struct BackupOnlineProgressRecord: Codable, Equatable, Sendable {
    let bookID: String
    let bookTitle: String
    let author: String
    let coverURL: String
    let chapterURL: String
    let chapterTitle: String
    let offset: Double
    let createdAt: Date
    let updatedAt: Date
    let locator: ReaderLocator?
}

/// 本地书最小阅读进度快照。
struct BackupLocalProgressRecord: Codable, Equatable, Sendable {
    let bookID: String
    let chapterIndex: Int
    let progression: Double
    let lastReadAt: Date?
    let lastResourcePath: String?
    let textOffset: Int?
    let comicPageOffset: Double?
}

struct BackupReadingProgressPayload: Codable, Equatable, Sendable {
    let online: [BackupOnlineProgressRecord]
    let comic: [ComicReaderLocator]
    let local: [BackupLocalProgressRecord]
}

/// 仅划线字段，严格不包含 `noteText`。
struct BackupHighlightRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let bookID: String
    let sourceID: String
    let chapterID: String
    let chapterURL: String
    let chapterTitle: String
    let chapterIndex: Int
    let utf16Location: Int
    let utf16Length: Int
    let quoteText: String
    let prefixContext: String
    let suffixContext: String
    let style: BookHighlightStyle
    let color: BookHighlightColor
    let createdAt: Date
    let updatedAt: Date
}

/// 仅笔记字段，严格不包含 `style` 与 `color`。
struct BackupNoteRecord: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let bookID: String
    let sourceID: String
    let chapterID: String
    let chapterURL: String
    let chapterTitle: String
    let chapterIndex: Int
    let utf16Location: Int
    let utf16Length: Int
    let quoteText: String
    let prefixContext: String
    let suffixContext: String
    let noteText: String
    let createdAt: Date
    let updatedAt: Date
}

struct BackupFontRecord: Codable, Equatable, Sendable {
    let postScriptName: String
    let title: String
    let fileExtension: String
    let archivePath: String
    let bytes: Int64
    let sha256: String
}

struct BackupGlobalAppearanceColorRecord: Codable, Equatable, Sendable {
    let enabled: Bool
    let modeRaw: String
    let dayThemeIndex: Int
    let dayCustomThemeID: String?
    let nightThemeIndex: Int
    let nightCustomThemeID: String?
}

struct BackupReadingColorsPayload: Codable, Equatable, Sendable {
    let settings: [BackupSettingRecord]
    let globalAppearanceColors: BackupGlobalAppearanceColorRecord?
}

struct BackupCurrentLayoutPayload: Codable, Equatable, Sendable {
    let settings: [BackupSettingRecord]
    let fontDisplayName: String?
    let globalDayLayoutJSON: String?
    let globalNightLayoutJSON: String?
}

struct BackupWebDAVConnectionRecord: Codable, Equatable, Sendable {
    let endpoint: String?
    let username: String?
    let autoSyncIntervalHours: Int?
    let restoreStrategy: String?

    init(
        endpoint: String?,
        username: String?,
        autoSyncIntervalHours: Int?,
        restoreStrategy: String? = nil
    ) {
        self.endpoint = endpoint
        self.username = username
        self.autoSyncIntervalHours = autoSyncIntervalHours
        self.restoreStrategy = restoreStrategy
    }
}

/// 本地书籍原件最小清单：仅含导入与定位原文件所需字段，不含进度、分组和封面。
struct BackupLocalOriginalRecord: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let author: String
    let formatRaw: String
    let importedAt: Date
    let archivePath: String
    let bytes: Int64
    let sha256: String
}

/// 本地书籍书架资料（书名、作者、标签、简介、TXT 目录规则、单书繁简、自定义封面路径），不含进度与分组。
struct BackupLocalBookShelfMetadataRecord: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let author: String
    let tags: [String]?
    let introduction: String?
    let txtChapterPattern: String?
    let txtChapterTitleReplacement: String?
    let fanjianMode: Int?
    let customCoverArchivePath: String?
}

struct BackupBookshelfPayload: Codable, Equatable, Sendable {
    let onlineBooks: [BackupShelfBookRecord]
    let onlineExtras: [BackupShelfBookExtraRecord]
    let readingModeOverrideJSON: String?
    let localMetadata: [BackupLocalBookShelfMetadataRecord]
}

struct BackupRSSSubscriptionsPayload: Codable, Equatable, Sendable {
    let subscriptionsJSON: String
}

struct BackupRSSArticlesPayload: Codable, Equatable, Sendable {
    let articlesJSON: String
}

/// 阅读历史记录（仅含书籍识别信息、必要展示信息与阅读时间，严禁携带章节、偏移或定位字段）。
struct BackupReadingHistoryRecord: Codable, Equatable, Sendable {
    let bookID: String
    let bookTitle: String
    let author: String
    let coverURL: String
    let createdAt: Date
    let updatedAt: Date
}

/// 21 个独立模块的可选载荷。未选择项在导出时必须为 `nil`，绝不写入文件。
struct LocalBackupArchivePayload: Codable, Sendable {
    var bookshelf: BackupBookshelfPayload?
    var bookshelfGroups: BackupBookshelfGroupsPayload?
    var readingProgress: BackupReadingProgressPayload?
    var readingHistory: [BackupReadingHistoryRecord]?
    var bookmarks: [BookmarkEntry]?
    var highlights: [BackupHighlightRecord]?
    var notes: [BackupNoteRecord]?
    var customFonts: [BackupFontRecord]?
    var currentLayout: BackupCurrentLayoutPayload?
    var layoutPresetsSettings: [BackupSettingRecord]?
    var readingColors: BackupReadingColorsPayload?
    var sources: [StoredSource]?
    var searchHistory: [String]?
    var rssSubscriptions: BackupRSSSubscriptionsPayload?
    var rssArticles: BackupRSSArticlesPayload?
    var pageTurnAndGesturesSettings: [BackupSettingRecord]?
    var comicAndAppearanceSettings: [BackupSettingRecord]?
    var bookshelfAndHomeSettings: [BackupSettingRecord]?
    var searchSettings: [BackupSettingRecord]?
    var speechSettings: [BackupSettingRecord]?
    var webDAVConnection: BackupWebDAVConnectionRecord?
    var localBookOriginals: [BackupLocalOriginalRecord]?

    init() {}

    /// 实际出现在载荷中的模块集合。
    var presentItems: [LocalBackupItemID] {
        var items: [LocalBackupItemID] = []
        if bookshelf != nil { items.append(.bookshelf) }
        if bookshelfGroups != nil { items.append(.bookshelfGroups) }
        if readingProgress != nil { items.append(.readingProgress) }
        if readingHistory != nil { items.append(.readingHistory) }
        if bookmarks != nil { items.append(.bookmarks) }
        if highlights != nil { items.append(.highlights) }
        if notes != nil { items.append(.notes) }
        if customFonts != nil { items.append(.customFonts) }
        if currentLayout != nil { items.append(.currentLayout) }
        if layoutPresetsSettings != nil { items.append(.layoutPresets) }
        if readingColors != nil { items.append(.readingColors) }
        if sources != nil { items.append(.sources) }
        if searchHistory != nil { items.append(.searchHistory) }
        if rssSubscriptions != nil { items.append(.rssSubscriptions) }
        if rssArticles != nil { items.append(.rssArticles) }
        if pageTurnAndGesturesSettings != nil { items.append(.pageTurnAndGestures) }
        if comicAndAppearanceSettings != nil { items.append(.comicAndAppearanceSettings) }
        if bookshelfAndHomeSettings != nil { items.append(.bookshelfAndHomeSettings) }
        if searchSettings != nil { items.append(.searchSettings) }
        if speechSettings != nil { items.append(.speechSettings) }
        if webDAVConnection != nil { items.append(.webDAVSettings) }
        if localBookOriginals != nil { items.append(.localBookOriginals) }
        return items
    }
}

/// 待写入归档的外部资产（字体、本地书原件、本地书自定义封面）。
struct LocalBackupAssetFile: Sendable {
    let archivePath: String
    let sourceURL: URL
    let maximumBytes: Int64
}

// MARK: - 写入器

enum LocalBackupArchiveWriter {
    static func write(
        payload: LocalBackupArchivePayload,
        includedItems: [LocalBackupItemID],
        assets: [LocalBackupAssetFile],
        to destinationURL: URL,
        exportedAt: Date = Date()
    ) throws -> URL {
        guard !includedItems.isEmpty else {
            throw LocalBackupArchiveError.emptySelection
        }
        guard assets.count + 2 <= LocalBackupArchiveFormat.maximumEntries else {
            throw LocalBackupArchiveError.tooLarge(String(localized: "备份文件数量超过上限。"))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let payloadData = try encoder.encode(payload)
        guard payloadData.count <= LocalBackupArchiveFormat.maximumPayloadBytes else {
            throw LocalBackupArchiveError.tooLarge(String(localized: "结构化备份数据超过 100 MB 上限。"))
        }

        var files: [String: ICloudBackupPackage.Entry] = [:]
        var totalBytes = Int64(payloadData.count)
        let payloadHash = SHA256.hash(data: payloadData).map { String(format: "%02x", $0) }.joined()
        files[LocalBackupArchiveFormat.payloadFileName] = ICloudBackupPackage.Entry(
            bytes: Int64(payloadData.count),
            sha256: payloadHash
        )

        var seenPaths = Set<String>([
            LocalBackupArchiveFormat.manifestFileName,
            LocalBackupArchiveFormat.payloadFileName
        ])
        for asset in assets {
            try Task.checkCancellation()
            guard Self.isSafeArchivePath(asset.archivePath),
                  seenPaths.insert(asset.archivePath).inserted else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "归档路径无效或重复：\(asset.archivePath)"))
            }
            guard FileManager.default.fileExists(atPath: asset.sourceURL.path) else {
                throw LocalBackupArchiveError.missingAsset(String(localized: "缺少待备份的文件：\(asset.sourceURL.lastPathComponent)"))
            }
            let entry = try ICloudBackupPackage.digest(asset.sourceURL, limit: asset.maximumBytes)
            totalBytes += entry.bytes
            guard totalBytes < LocalBackupArchiveFormat.maximumArchiveBytes else {
                throw LocalBackupArchiveError.tooLarge(String(localized: "备份总大小超过 4 GB 上限，请取消勾选部分大体积文件后重试。"))
            }
            files[asset.archivePath] = entry
        }

        let manifest = LocalBackupArchiveManifest(
            format: LocalBackupArchiveFormat.formatIdentifier,
            version: LocalBackupArchiveFormat.currentVersion,
            exportedAt: exportedAt,
            includedItems: includedItems,
            files: files
        )
        let manifestData = try encoder.encode(manifest)
        guard manifestData.count <= LocalBackupArchiveFormat.maximumManifestBytes else {
            throw LocalBackupArchiveError.tooLarge(String(localized: "备份清单过大。"))
        }

        try? FileManager.default.removeItem(at: destinationURL)
        do {
            var writer = try StoredZipWriter(url: destinationURL)
            try writer.add(name: LocalBackupArchiveFormat.manifestFileName, data: manifestData)
            try writer.add(name: LocalBackupArchiveFormat.payloadFileName, data: payloadData)
            for asset in assets {
                try Task.checkCancellation()
                try writer.add(name: asset.archivePath, file: asset.sourceURL)
            }
            try writer.finish()
            return destinationURL
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            throw error
        }
    }

    static func isSafeArchivePath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\") else {
            return false
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        return !segments.isEmpty && segments.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

// MARK: - 读取与校验器

/// 解包并通过完整性校验后的 `.mtskarchive`；调用方负责在关闭预览/完成恢复后调用 `cleanup()`。
final class ValidatedLocalBackupArchive: @unchecked Sendable {
    let manifest: LocalBackupArchiveManifest
    let payload: LocalBackupArchivePayload
    let extractedRootURL: URL
    private let lock = NSLock()
    private var didCleanUp = false

    init(manifest: LocalBackupArchiveManifest, payload: LocalBackupArchivePayload, extractedRootURL: URL) {
        self.manifest = manifest
        self.payload = payload
        self.extractedRootURL = extractedRootURL
    }

    func assetURL(for archivePath: String) -> URL? {
        guard LocalBackupArchiveWriter.isSafeArchivePath(archivePath),
              manifest.files[archivePath] != nil else {
            return nil
        }
        let candidate = extractedRootURL.appendingPathComponent(archivePath).standardizedFileURL
        let base = extractedRootURL.standardizedFileURL.path
        guard candidate.path.hasPrefix(base + "/"),
              FileManager.default.fileExists(atPath: candidate.path) else {
            return nil
        }
        return candidate
    }

    func cleanup() {
        lock.lock()
        let shouldRemove = !didCleanUp
        didCleanUp = true
        lock.unlock()
        if shouldRemove {
            try? FileManager.default.removeItem(at: extractedRootURL)
        }
    }

    deinit {
        cleanup()
    }
}

enum LocalBackupArchiveReader {
    /// 读取并完整校验 `.mtskarchive` 文件。
    static func readAndValidateArchive(at archiveURL: URL) throws -> ValidatedLocalBackupArchive {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("mtskarchive-read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try LibArchiveReader.shared.extractPublication(
                archivePath: archiveURL.path,
                to: staging,
                maximumBytes: LocalBackupArchiveFormat.maximumArchiveBytes,
                maximumEntryBytes: Int64(LocalBook.maximumImportBytes),
                maximumEntries: LocalBackupArchiveFormat.maximumEntries
            )

            let manifestURL = staging.appendingPathComponent(LocalBackupArchiveFormat.manifestFileName)
            guard FileManager.default.fileExists(atPath: manifestURL.path) else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份文件缺少清单，已停止恢复。"))
            }
            let manifestData = try ICloudBackupPackage.readBounded(
                manifestURL,
                maximumBytes: LocalBackupArchiveFormat.maximumManifestBytes
            )
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let manifest = try decoder.decode(LocalBackupArchiveManifest.self, from: manifestData)

            guard manifest.format == LocalBackupArchiveFormat.formatIdentifier,
                  (1...LocalBackupArchiveFormat.currentVersion).contains(manifest.version),
                  manifest.exportedAt.timeIntervalSince1970.isFinite,
                  manifest.files[LocalBackupArchiveFormat.payloadFileName] != nil else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份格式或版本不受支持。"))
            }

            // 校验清单中每个文件的存在性、字节数与 SHA-256。
            var actualFileEntries: [String: ICloudBackupPackage.Entry] = [:]
            for (path, expected) in manifest.files {
                try Task.checkCancellation()
                guard LocalBackupArchiveWriter.isSafeArchivePath(path) else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份包含非法文件路径。"))
                }
                let fileURL = staging.appendingPathComponent(path)
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份缺少文件：\(path)"))
                }
                let limit = assetByteLimit(for: path)
                let actual = try ICloudBackupPackage.digest(fileURL, limit: limit)
                guard actual == expected else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份文件校验失败，可能已损坏：\(path)"))
                }
                actualFileEntries[path] = actual
            }

            let payloadURL = staging.appendingPathComponent(LocalBackupArchiveFormat.payloadFileName)
            let payloadData = try ICloudBackupPackage.readBounded(
                payloadURL,
                maximumBytes: LocalBackupArchiveFormat.maximumPayloadBytes
            )
            let payload = try decoder.decode(LocalBackupArchivePayload.self, from: payloadData)

            // 严格核对 manifest.includedItems 与实际载荷完全一致且无重复。
            let declaredItems = Set(manifest.includedItems)
            guard declaredItems.count == manifest.includedItems.count else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份清单包含重复模块。"))
            }
            let actualItems = Set(payload.presentItems)
            guard !actualItems.isEmpty, declaredItems == actualItems else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份清单与实际数据内容不一致，已拒绝恢复。"))
            }

            // 校验资产引用、归属、无多余未引用文件，以及记录声明的 bytes/sha256 与清单一致。
            try validateReferencedAssets(payload: payload, manifestFiles: actualFileEntries)
            // 在返回预览前完成全部模块设置白名单、类型、范围和重复键校验。
            try validatePayloadSettingsAndStructuredFields(payload)

            return ValidatedLocalBackupArchive(
                manifest: manifest,
                payload: payload,
                extractedRootURL: staging
            )
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private static func assetByteLimit(for path: String) -> Int64 {
        if path == LocalBackupArchiveFormat.payloadFileName {
            return Int64(LocalBackupArchiveFormat.maximumPayloadBytes)
        }
        if path.hasPrefix("fonts/") {
            return LocalBackupArchiveFormat.maximumFontFileBytes
        }
        if path.hasPrefix("covers/") {
            return 20 * 1024 * 1024
        }
        return Int64(LocalBook.maximumImportBytes)
    }

    private static func validateReferencedAssets(
        payload: LocalBackupArchivePayload,
        manifestFiles: [String: ICloudBackupPackage.Entry]
    ) throws {
        var referenced = Set<String>([LocalBackupArchiveFormat.payloadFileName])

        if let fonts = payload.customFonts {
            for font in fonts {
                guard font.archivePath.hasPrefix("fonts/"),
                      LocalBackupArchiveWriter.isSafeArchivePath(font.archivePath),
                      referenced.insert(font.archivePath).inserted else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "字体资源路径无效或重复：\(font.archivePath)"))
                }
                guard let entry = manifestFiles[font.archivePath],
                      entry.bytes == font.bytes,
                      entry.sha256 == font.sha256,
                      entry.bytes <= LocalBackupArchiveFormat.maximumFontFileBytes else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "字体资源校验信息不匹配：\(font.title)"))
                }
            }
        }

        if let originals = payload.localBookOriginals {
            for book in originals {
                guard book.archivePath.hasPrefix("books/"),
                      LocalBackupArchiveWriter.isSafeArchivePath(book.archivePath),
                      referenced.insert(book.archivePath).inserted else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "本地书原件路径无效或重复：\(book.archivePath)"))
                }
                guard let entry = manifestFiles[book.archivePath],
                      entry.bytes == book.bytes,
                      entry.sha256 == book.sha256,
                      entry.bytes <= Int64(LocalBook.maximumImportBytes) else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "本地书原件校验信息不匹配：\(book.title)"))
                }
            }
        }

        if let localMeta = payload.bookshelf?.localMetadata {
            for meta in localMeta {
                guard let coverPath = meta.customCoverArchivePath else { continue }
                guard coverPath.hasPrefix("covers/"),
                      LocalBackupArchiveWriter.isSafeArchivePath(coverPath),
                      referenced.insert(coverPath).inserted else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "本地书封面路径无效或重复：\(coverPath)"))
                }
                guard let entry = manifestFiles[coverPath],
                      entry.bytes <= 20 * 1024 * 1024 else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "本地书封面文件缺失或超出上限：\(coverPath)"))
                }
            }
        }

        let extraFiles = Set(manifestFiles.keys).subtracting(referenced)
        guard extraFiles.isEmpty else {
            throw LocalBackupArchiveError.invalidArchive(String(localized: "备份包含未被引用的额外文件：\(extraFiles.sorted().first ?? "")"))
        }
    }

    private static func validatePayloadSettingsAndStructuredFields(_ payload: LocalBackupArchivePayload) throws {
        if let layout = payload.currentLayout {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                layout.settings,
                allowedKeys: LocalBackupSettingPartition.currentLayoutKeys,
                rejectUnknownKeys: true
            )
            if let dayJSON = layout.globalDayLayoutJSON, !isJSONObjectDictionary(dayJSON) {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的日间排版数据已损坏。"))
            }
            if let nightJSON = layout.globalNightLayoutJSON, !isJSONObjectDictionary(nightJSON) {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的夜间排版数据已损坏。"))
            }
        }
        if let presetSettings = payload.layoutPresetsSettings {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                presetSettings,
                allowedKeys: LocalBackupSettingPartition.layoutPresetsKeys,
                rejectUnknownKeys: true
            )
        }
        if let colors = payload.readingColors {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                colors.settings,
                allowedKeys: LocalBackupSettingPartition.readingColorKeys,
                rejectUnknownKeys: true
            )
        }
        if let items = payload.pageTurnAndGesturesSettings {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                items,
                allowedKeys: LocalBackupSettingPartition.pageTurnAndGestureKeys,
                rejectUnknownKeys: true
            )
        }
        if let items = payload.comicAndAppearanceSettings {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                items,
                allowedKeys: LocalBackupSettingPartition.comicAndAppearanceSettingKeys,
                rejectUnknownKeys: true
            )
        }
        if let items = payload.bookshelfAndHomeSettings {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                items,
                allowedKeys: LocalBackupSettingPartition.bookshelfAndHomeSettingKeys,
                rejectUnknownKeys: true
            )
        }
        if let items = payload.searchSettings {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                items,
                allowedKeys: LocalBackupSettingPartition.searchSettingKeys,
                rejectUnknownKeys: true
            )
        }
        if let items = payload.speechSettings {
            _ = try LocalBackupSettingPartition.validateSettingRecords(
                items,
                allowedKeys: LocalBackupSettingPartition.speechSettingKeys,
                rejectUnknownKeys: true
            )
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
        if let fonts = payload.customFonts {
            for font in fonts {
                let ext = font.fileExtension.lowercased()
                guard !font.postScriptName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !font.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      ["ttf", "otf", "ttc"].contains(ext) else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的字体元数据无效：\(font.title)"))
                }
            }
        }
        if let originals = payload.localBookOriginals {
            for book in originals {
                guard !book.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      LocalBook.Format(rawValue: book.formatRaw) != nil,
                      book.importedAt.timeIntervalSince1970.isFinite else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的本地书原件元数据无效：\(book.title)"))
                }
            }
        }
        if let history = payload.readingHistory {
            for entry in history {
                guard !entry.bookID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      entry.createdAt.timeIntervalSince1970.isFinite,
                      entry.updatedAt.timeIntervalSince1970.isFinite else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的阅读历史数据无效。"))
                }
            }
        }
        if let bookmarks = payload.bookmarks {
            for entry in bookmarks {
                guard !entry.bookID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      entry.pageIndex >= 0,
                      entry.createdAt.timeIntervalSince1970.isFinite,
                      entry.updatedAt.timeIntervalSince1970.isFinite else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的书签数据无效。"))
                }
            }
        }
        if let highlights = payload.highlights {
            for entry in highlights {
                guard !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !entry.bookID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      entry.chapterIndex >= 0,
                      entry.utf16Location >= 0,
                      entry.utf16Length >= 0,
                      entry.createdAt.timeIntervalSince1970.isFinite,
                      entry.updatedAt.timeIntervalSince1970.isFinite else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的划线数据无效。"))
                }
            }
        }
        if let notes = payload.notes {
            for entry in notes {
                guard !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !entry.bookID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      entry.chapterIndex >= 0,
                      entry.utf16Location >= 0,
                      entry.utf16Length >= 0,
                      entry.createdAt.timeIntervalSince1970.isFinite,
                      entry.updatedAt.timeIntervalSince1970.isFinite else {
                    throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的笔记数据无效。"))
                }
            }
        }
        if let searchHistory = payload.searchHistory {
            guard searchHistory.count <= BackupSettingFormatLimits.maxSearchHistoryCount,
                  searchHistory.allSatisfy({ $0.utf8.count <= BackupSettingFormatLimits.maxSearchKeywordBytes }) else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的搜索历史超出限制。"))
            }
        }
        if let bookshelf = payload.bookshelf,
           let overrideJSON = bookshelf.readingModeOverrideJSON,
           !overrideJSON.isEmpty,
           !isJSONObjectDictionary(overrideJSON) {
            throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的单书阅读模式配置已损坏。"))
        }
        if let groups = payload.bookshelfGroups,
           let customJSON = groups.customGroupsJSON,
           !customJSON.isEmpty {
            guard let data = customJSON.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) != nil else {
                throw LocalBackupArchiveError.invalidArchive(String(localized: "备份中的书架分组数据已损坏。"))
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

    private static func isJSONObjectDictionary(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            return false
        }
        return true
    }

    /// 检测一个文件的前几个字节是否为 ZIP 容器（`PK\x03\x04`）。
    static func isZipFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4), header.count == 4 else { return false }
        return header == Data([0x50, 0x4B, 0x03, 0x04])
    }
}
