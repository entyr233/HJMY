//
//  LocalBackupSelection.swift
//  mtsk
//
//  本地导出与本地恢复共用的 21 项选择清单与设置键精确分区。
//  纯 Foundation，不依赖 UI 框架、AppTheme 或 MeViewModel。
//

import Foundation

/// 备份内容弹窗中的五个逻辑分组。
enum LocalBackupGroup: String, CaseIterable, Identifiable, Codable, Sendable {
    case bookshelfAndReading
    case fontsAndTypography
    case sourcesSearchAndRSS
    case settings
    case localFiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bookshelfAndReading:
            return String(localized: "书架和阅读记录")
        case .fontsAndTypography:
            return String(localized: "字体和排版")
        case .sourcesSearchAndRSS:
            return String(localized: "书源、搜索和订阅")
        case .settings:
            return String(localized: "设置")
        case .localFiles:
            return String(localized: "本地文件")
        }
    }

    var items: [LocalBackupItemID] {
        LocalBackupItemID.allCases.filter { $0.group == self }
    }
}

/// 本地备份与恢复的 21 个独立可选项。
/// 顺序与实施清单及 HTML 交互预览一致。
enum LocalBackupItemID: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    // 书架和阅读记录
    case bookshelf
    case bookshelfGroups
    case readingProgress
    case readingHistory
    case bookmarks
    case highlights
    case notes

    // 字体和排版
    case customFonts
    case currentLayout
    case layoutPresets
    case readingColors

    // 书源、搜索和订阅
    case sources
    case searchHistory
    case rssSubscriptions
    case rssArticles

    // 设置
    case pageTurnAndGestures
    case comicAndAppearanceSettings
    case bookshelfAndHomeSettings
    case searchSettings
    case speechSettings
    case webDAVSettings

    // 本地文件
    case localBookOriginals

    var id: String { rawValue }

    var group: LocalBackupGroup {
        switch self {
        case .bookshelf, .bookshelfGroups, .readingProgress, .readingHistory,
             .bookmarks, .highlights, .notes:
            return .bookshelfAndReading
        case .customFonts, .currentLayout, .layoutPresets, .readingColors:
            return .fontsAndTypography
        case .sources, .searchHistory, .rssSubscriptions, .rssArticles:
            return .sourcesSearchAndRSS
        case .pageTurnAndGestures, .comicAndAppearanceSettings, .bookshelfAndHomeSettings,
             .searchSettings, .speechSettings, .webDAVSettings:
            return .settings
        case .localBookOriginals:
            return .localFiles
        }
    }

    var title: String {
        switch self {
        case .bookshelf:
            return String(localized: "书架")
        case .bookshelfGroups:
            return String(localized: "书架分组")
        case .readingProgress:
            return String(localized: "阅读进度")
        case .readingHistory:
            return String(localized: "阅读历史")
        case .bookmarks:
            return String(localized: "书签")
        case .highlights:
            return String(localized: "划线")
        case .notes:
            return String(localized: "笔记")
        case .customFonts:
            return String(localized: "自定义字体")
        case .currentLayout:
            return String(localized: "当前排版")
        case .layoutPresets:
            return String(localized: "我的排版方案")
        case .readingColors:
            return String(localized: "阅读配色")
        case .sources:
            return String(localized: "书源")
        case .searchHistory:
            return String(localized: "搜索历史")
        case .rssSubscriptions:
            return String(localized: "RSS 订阅")
        case .rssArticles:
            return String(localized: "订阅文章")
        case .pageTurnAndGestures:
            return String(localized: "翻页和手势")
        case .comicAndAppearanceSettings:
            return String(localized: "外观与漫画设置")
        case .bookshelfAndHomeSettings:
            return String(localized: "书架和首页设置")
        case .searchSettings:
            return String(localized: "搜索设置")
        case .speechSettings:
            return String(localized: "听书设置")
        case .webDAVSettings:
            return String(localized: "WebDAV 连接设置")
        case .localBookOriginals:
            return String(localized: "本地书籍原件")
        }
    }

    var subtitle: String {
        switch self {
        case .bookshelf:
            return String(localized: "在架书籍、自定义封面、简介和标签")
        case .bookshelfGroups:
            return String(localized: "分组名称、顺序和书籍归属")
        case .readingProgress:
            return String(localized: "小说章节、漫画页码和本地书位置")
        case .readingHistory:
            return String(localized: "读过但未加入书架的书和阅读时间")
        case .bookmarks:
            return String(localized: "在线和本地书签")
        case .highlights:
            return String(localized: "标记的原文、位置、颜色和样式")
        case .notes:
            return String(localized: "写下的文字和对应的原文位置")
        case .customFonts:
            return String(localized: "导入的 TTF、OTF、TTC 字体文件")
        case .currentLayout:
            return String(localized: "正文字体、字号、行距、段距、页眉和页脚")
        case .layoutPresets:
            return String(localized: "你保存的个人方案和顺序")
        case .readingColors:
            return String(localized: "日间和夜间的正文颜色、背景颜色")
        case .sources:
            return String(localized: "书源定义，不含登录凭据")
        case .searchHistory:
            return String(localized: "已保存的搜索词")
        case .rssSubscriptions:
            return String(localized: "订阅列表")
        case .rssArticles:
            return String(localized: "已保存的文章内容")
        case .pageTurnAndGestures:
            return String(localized: "翻页动画、点击区域、滑动操作和预加载")
        case .comicAndAppearanceSettings:
            return String(localized: "应用皮肤、夜阑外观、触感反馈和漫画阅读偏好")
        case .bookshelfAndHomeSettings:
            return String(localized: "排序、书架样式、续读卡和发现页显示")
        case .searchSettings:
            return String(localized: "搜索提示和筛选条件")
        case .speechSettings:
            return String(localized: "语速、音调和音色，不含鉴权与密码")
        case .webDAVSettings:
            return String(localized: "服务器地址、用户名和备份间隔，不含密码")
        case .localBookOriginals:
            return String(localized: "导入的 EPUB、PDF 和 TXT 原文件")
        }
    }

    /// 首次打开「导出备份」时的默认选择：默认排除体积较大的本地书原件与 WebDAV 连接设置。
    var defaultExportSelected: Bool {
        switch self {
        case .localBookOriginals, .webDAVSettings:
            return false
        default:
            return true
        }
    }

    static var defaultExportSelection: Set<LocalBackupItemID> {
        Set(allCases.filter(\.defaultExportSelected))
    }
}

/// 导出/恢复选择页中单个开关项的展示描述。
struct LocalBackupItemDescriptor: Identifiable, Equatable, Sendable {
    let id: LocalBackupItemID
    let countText: String?
    let detailText: String?
    let estimatedBytes: Int64
    let hasExactByteSize: Bool
    let isSelectable: Bool
    let unavailableReason: String?

    init(
        id: LocalBackupItemID,
        countText: String? = nil,
        detailText: String? = nil,
        estimatedBytes: Int64 = 0,
        hasExactByteSize: Bool = false,
        isSelectable: Bool = true,
        unavailableReason: String? = nil
    ) {
        self.id = id
        self.countText = countText
        self.detailText = detailText
        self.estimatedBytes = max(0, estimatedBytes)
        self.hasExactByteSize = hasExactByteSize
        self.isSelectable = isSelectable
        self.unavailableReason = unavailableReason
    }

    var effectiveDetail: String {
        if let unavailableReason, !unavailableReason.isEmpty {
            return unavailableReason
        }
        return detailText ?? id.subtitle
    }
}

/// 将 `UserDefaults` 设置键精确归属到独立的 `LocalBackupItemID`。
/// 明确排除鉴权模板、Token、密码、自动同步运行态开关和时间戳等敏感/瞬态键。
enum LocalBackupSettingPartition {
    /// 严禁进入本地选择性备份载荷的键（敏感凭据、运行态与本机内部恢复状态）。
    static let excludedSensitiveOrTransientKeys: Set<String> = [
        "tr_speechHTTPAuthTemplate",
        "tr_speechHTTPAuthToken",
        "webdav.autoSync",
        "webdav.lastAutoSyncAt",
        "icloud.backup.automatic",
        "webdav.sync.history",
        "webdav.retry.queue",
        "webdav.legacyCredentialScope.v1",
        "mtsk.cookie.store",
        "mtsk.backup.lastExportAt",
        "mtsk.backup.noteOnlyAnnotationIDs.v1",
        "mtsk.backup.annotationFieldPending.v1"
    ]

    /// 记录分次恢复同一备份时，各批注 ID 的待补齐字段时间与未写入字段快照。
    static let annotationFieldPendingKey = "mtsk.backup.annotationFieldPending.v1"

    /// 混合 JSON 键：`reader.globalAppearance` 含颜色方案与日/夜排版，按结构拆分，不整键归入单个开关。
    static let globalAppearanceKey = "reader.globalAppearance"
    /// 兼容旧版书签键（只用于读取旧包，不混入新包）。
    static let legacyBookmarksKey = "reader.bookmarks"
    /// 自定义分组键。
    static let bookshelfCustomGroupsKey = "bookshelf.customGroups"
    /// 单书阅读模式覆盖键（随书架数据走）。
    static let bookReadingModeOverrideKey = "mtsk.bookReadingModeOverride.v1"

    /// 归属到「当前排版」的设置键（含正文字体名、字号、间距、页眉/页脚、阅读器状态栏及显示行为）。
    static let currentLayoutKeys: Set<String> = [
        "tr_fontName",
        "tr_fontSize",
        "reader.line.spacing",
        "reader.layout.presetID",
        "reader.layout.topMargin",
        "reader.layout.bottomMargin",
        "reader.layout.marginsAreExtraSpace.v1",
        "reader.layout.widgetVerticalMarginsAreRelative.v1",
        "reader.layout.widgetLeft",
        "reader.layout.widgetRight",
        "reader.layout.widgetBottom",
        "reader.layout.widgetTitleLeft",
        "reader.layout.widgetTitleTop",
        "reader.layout.headerHorizontalFollowsBody",
        "reader.layout.footerHorizontalFollowsBody",
        "reader.padding.horizontal",
        "reader.padding.vertical",
        "reader.typography.headIndentCharacters",
        "reader.typography.fontWeight",
        "reader.typography.wordSpacing",
        "reader.typography.paragraphSpacing",
        "reader.typography.titleWordSpacing",
        "reader.typography.titleLineSpacing",
        "reader.typography.titleTopSpacing",
        "reader.typography.titleBottomSpacing",
        "reader.typography.titleParagraphSpacing",
        "reader.typography.titleFontWeight",
        "reader.typography.titleFontSizeOffset",
        "reader.typography.titleAlignment",
        "reader.alignment",
        "reader.typeset.style",
        "reader.header.fontSize",
        "reader.header.fontWeight",
        "reader.footer.fontSize",
        "reader.footer.fontWeight",
        "tr_showTime",
        "tr_showBatView",
        "tr_showBatLabel",
        "tr_showCpTitle",
        "tr_showProgress",
        "tr_showFProgress",
        "fanjianZi",
        "tr_iPadDoubleCol",
        "changLiang",
        "tr_autoHomeIndicator",
        "r_statusBarStatus",
        "r_statusBarVisibility",
        "tr_useLongPress",
        "reader.selectionMenu.configuration.v1"
    ]

    /// 归属到「我的排版方案」的设置键。
    static let layoutPresetsKeys: Set<String> = [
        "reader.layout.presetLibrary.v1"
    ]

    /// 归属到「阅读配色」的设置键（另加 `reader.globalAppearance` 的颜色/模式部分）。
    static let readingColorKeys: Set<String> = [
        "reader.theme.index",
        "tr_autoDarkModel",
        "reader.brightness.followsSystem",
        "reader.brightness.manualValue",
        "reader.dialogueHighlightDefault"
    ]

    /// 归属到「翻页和手势」的设置键。
    static let pageTurnAndGestureKeys: Set<String> = [
        "reader.page.turn.animation",
        "reader.page.turn.followSystemReduceMotion",
        "tr_turnPageType",
        "cr_popGestureType",
        "r_popGestureType",
        "reader.swipeGesture.up",
        "reader.swipeGesture.down",
        "reader.swipeGesture.left",
        "reader.swipeGesture.right",
        "reader.swipeGesture.showHint",
        "reader.tapZones",
        "reader.prefetch.forwardCount",
        "reader.tutorial.never.show"
    ]

    /// 归属到「外观与漫画设置」的设置键。
    static let comicAndAppearanceSettingKeys: Set<String> = [
        "app.skin",
        "yelan.appearance",
        "app.haptics.enabled",
        "cr_pageType",
        "comic_prefetchingEnabled",
        "comic.chapter.fontSize",
        "comic.chapter.fontWeight",
        "cr_showCpTitle",
        "cr_showPProgress",
        "cr_showFProgress",
        "cr_fastS",
        "cr_showS",
        "cr_showSI"
    ]

    /// 归属到「书架和首页设置」的设置键。
    static let bookshelfAndHomeSettingKeys: Set<String> = [
        "bs_sortType",
        "bs_shelfRowCustomization",
        "bs_updateType",
        "bs_showUpdateBadge",
        "home.showReadingStatsTab",
        "bs_notifyOnUpdate",
        "bookshelf.display.mode",
        "bookshelf.resumeCardMode",
        "bookshelf.active.shelf",
        "bookshelf.batchExportFormat",
        "discover.displayMode",
        "discover.prefersCurated",
        "dengxia.discover.listGrid",
        "bookshelf.filter.finishedOnly",
        "bs_shiDu",
        "autoRead",
        "bs_autoAddOnRead",
        "bs_tapCoverOpensDetail",
        "bookshelf.openAnimation",
        "sourceCheck.showBanner",
        "sourceSwitch.relaxAuthorMatch",
        "autoCloud",
        "incCloud",
        "icloud.backup.includeLocalBooks",
        "icloud.backup.intervalHours"
    ]

    /// 归属到「搜索设置」的设置键。
    static let searchSettingKeys: Set<String> = [
        "search_showHis",
        "search_showRel",
        "search_showFilterTip",
        "search_filterSourceT",
        "search_filterResultT",
        "search.prioritizeUsedSources"
    ]

    /// 归属到「听书设置」的设置键（严格不含 `tr_speechHTTPAuthTemplate` / `tr_speechHTTPAuthToken`）。
    static let speechSettingKeys: Set<String> = [
        "tr_speakType",
        "tr_speechRate",
        "tr_speechPitch",
        "tr_speechVoiceIdentifier",
        "tr_speechEngine",
        "tr_speechHTTPEndpoint",
        "tr_speechHTTPMethod",
        "tr_speechHTTPContentType",
        "tr_speechHTTPVoice",
        "tr_speechHTTPVoiceListURL",
        "tr_speechHTTPVoiceListCache",
        "tr_speechHTTPBodyTemplate",
        "reader.listening.startPositionPreference",
        "reader.listening.defaultsForNewBooks",
        "com.mtsk.readaloud.pill_compact",
        "com.mtsk.readaloud.pill_edge",
        "com.mtsk.readaloud.pill_fraction",
        "com.mtsk.audiobook.display_mode"
    ]

    /// 归属到「WebDAV 连接设置」的设置键（严格不含密码、`webdav.autoSync`、`webdav.lastAutoSyncAt`）。
    static let webDAVSettingKeys: Set<String> = [
        "webdav.endpoint",
        "webdav.username",
        "webdav.autoSyncIntervalHours",
        "webdav.restoreStrategy"
    ]

    /// 将一个 `UserDefaults` 键映射为所属的独立备份项；敏感键与混合键返回 `nil`。
    static func itemID(forSettingKey key: String) -> LocalBackupItemID? {
        guard !excludedSensitiveOrTransientKeys.contains(key),
              key != globalAppearanceKey else {
            return nil
        }
        if key == bookshelfCustomGroupsKey { return .bookshelfGroups }
        if key == bookReadingModeOverrideKey { return .bookshelf }
        if key == legacyBookmarksKey { return .bookmarks }
        if currentLayoutKeys.contains(key) { return .currentLayout }
        if layoutPresetsKeys.contains(key) { return .layoutPresets }
        if readingColorKeys.contains(key) { return .readingColors }
        if pageTurnAndGestureKeys.contains(key) { return .pageTurnAndGestures }
        if comicAndAppearanceSettingKeys.contains(key) { return .comicAndAppearanceSettings }
        if bookshelfAndHomeSettingKeys.contains(key) { return .bookshelfAndHomeSettings }
        if searchSettingKeys.contains(key) { return .searchSettings }
        if speechSettingKeys.contains(key) { return .speechSettings }
        if webDAVSettingKeys.contains(key) { return .webDAVSettings }
        return nil
    }

    static func settingKeys(for item: LocalBackupItemID) -> Set<String> {
        switch item {
        case .bookshelf: return [bookReadingModeOverrideKey]
        case .bookshelfGroups: return [bookshelfCustomGroupsKey]
        case .currentLayout: return currentLayoutKeys
        case .layoutPresets: return layoutPresetsKeys
        case .readingColors: return readingColorKeys
        case .pageTurnAndGestures: return pageTurnAndGestureKeys
        case .comicAndAppearanceSettings: return comicAndAppearanceSettingKeys
        case .bookshelfAndHomeSettings: return bookshelfAndHomeSettingKeys
        case .searchSettings: return searchSettingKeys
        case .speechSettings: return speechSettingKeys
        case .webDAVSettings: return webDAVSettingKeys
        default: return []
        }
    }

    /// 从各独立备份项映射动态汇总的全部可选设置键（单一事实来源，不重复维护键表）。
    static var allSelectableSettingKeys: Set<String> {
        Set(LocalBackupItemID.allCases.flatMap { settingKeys(for: $0) })
    }

    /// 校验设置记录列表：强制执行模块白名单、排除敏感键、校验类型/范围/重复键与字节上限。
    static func validateSettingRecords(
        _ records: [BackupSettingRecord],
        allowedKeys: Set<String>,
        rejectUnknownKeys: Bool,
        limits: BackupSettingValidationLimits = .production
    ) throws -> [BackupSettingRecord] {
        guard records.count <= BackupSettingFormatLimits.maxSettingCount else {
            throw ReaderError.storageFailure(String(localized: "备份包含过多设置项。"))
        }
        var seen = Set<String>()
        var totalValueBytes = 0
        var result: [BackupSettingRecord] = []

        for raw in records {
            if excludedSensitiveOrTransientKeys.contains(raw.key) {
                if rejectUnknownKeys {
                    throw ReaderError.storageFailure(String(localized: "备份包含不允许恢复的设置项：\(raw.key)"))
                }
                continue
            }
            guard allowedKeys.contains(raw.key) else {
                if rejectUnknownKeys {
                    throw ReaderError.storageFailure(String(localized: "备份包含超出模块范围的设置项：\(raw.key)"))
                }
                continue
            }
            guard seen.insert(raw.key).inserted else {
                throw ReaderError.storageFailure(String(localized: "备份包含重复的设置项：\(raw.key)"))
            }
            guard let expectedKind = settingKind(for: raw.key) else {
                if rejectUnknownKeys {
                    throw ReaderError.storageFailure(String(localized: "备份包含未知设置项：\(raw.key)"))
                }
                continue
            }
            let normalized: BackupSettingRecord
            if raw.kind == expectedKind {
                normalized = raw
            } else if expectedKind == .double, raw.kind == .int, Double(raw.value)?.isFinite == true {
                normalized = BackupSettingRecord(key: raw.key, kind: .double, value: raw.value)
            } else {
                throw ReaderError.storageFailure(String(localized: "备份设置项类型无效：\(raw.key)"))
            }
            let valueBytes = normalized.value.utf8.count
            let perValueLimit = normalized.key == BackupSettingFormatLimits.rssArticlesKey
                ? limits.maxRSSArticlesValueBytes
                : limits.maxGenericValueBytes
            guard valueBytes <= perValueLimit,
                  valueBytes <= limits.maxTotalValueBytes,
                  totalValueBytes <= limits.maxTotalValueBytes - valueBytes,
                  isValidSettingValue(normalized, maxStringArrayCount: limits.maxStringArrayCount) else {
                throw ReaderError.storageFailure(String(localized: "备份设置项取值无效：\(normalized.key)"))
            }
            totalValueBytes += valueBytes
            result.append(normalized)
        }
        return result
    }

    /// 按类型、枚举范围和关键数值区间校验单条设置值（与 `ConfigTransferCatalog` 合法范围保持一致）。
    static func isValidSettingValue(
        _ setting: BackupSettingRecord,
        maxStringArrayCount: Int = BackupSettingFormatLimits.maxStringArrayCount
    ) -> Bool {
        switch setting.kind {
        case .bool:
            return setting.value == "true" || setting.value == "false"
        case .int:
            guard let number = Int(setting.value) else { return false }
            return isIntInValidRange(number, forKey: setting.key)
        case .double:
            guard let number = Double(setting.value), number.isFinite else { return false }
            return isDoubleInValidRange(number, forKey: setting.key)
        case .string:
            return isValidStringValue(setting.value, forKey: setting.key)
        case .stringArray:
            guard let data = setting.value.data(using: .utf8),
                  let values = try? JSONDecoder().decode([String].self, from: data) else {
                return false
            }
            return values.count <= maxStringArrayCount
        case .data:
            return Data(base64Encoded: setting.value) != nil
        }
    }

    private static func isIntInValidRange(_ value: Int, forKey key: String) -> Bool {
        switch key {
        case "reader.alignment": return (0...3).contains(value)
        case "tr_turnPageType": return (0...6).contains(value)
        case "fanjianZi": return (0...4).contains(value)
        case "reader.typeset.style": return (0...8).contains(value)
        case "reader.typography.titleAlignment": return (0...2).contains(value)
        case "tr_speechEngine": return (0...8).contains(value)
        case "reader.prefetch.forwardCount": return (0...20).contains(value)
        case "webdav.autoSyncIntervalHours", "icloud.backup.intervalHours": return (1...168).contains(value)
        case "reader.theme.index": return (-10_000...64).contains(value)
        default: return true
        }
    }

    private static func isDoubleInValidRange(_ value: Double, forKey key: String) -> Bool {
        switch key {
        case "tr_fontSize", "comic.chapter.fontSize": return (8.0...72.0).contains(value)
        case "reader.line.spacing": return (0.0...48.0).contains(value)
        case "reader.typography.paragraphSpacing": return (0.0...96.0).contains(value)
        case "reader.typography.headIndentCharacters": return (0.0...8.0).contains(value)
        case "reader.header.fontSize", "reader.footer.fontSize": return (8.0...24.0).contains(value)
        case "tr_speechRate": return (0.0...2.0).contains(value)
        case "tr_speechPitch": return (0.25...4.0).contains(value)
        case "reader.brightness.manualValue": return (0.0...1.0).contains(value)
        default: return true
        }
    }

    private static func isValidStringValue(_ value: String, forKey key: String) -> Bool {
        switch key {
        case "discover.displayMode":
            return ["followTheme", "list", "curated"].contains(value)
        case "bookshelf.resumeCardMode":
            return ["followTheme", "show", "hide"].contains(value)
        case "webdav.endpoint":
            return value.isEmpty || (URL(string: value) != nil)
        default:
            return true
        }
    }

    /// 新选择性备份中使用的设置类型字典（直接引用 Core 层 `BackupSettingFormatLimits.settingKinds`，不反向依赖 `MeViewModel`）。
    static func settingKind(for key: String) -> BackupSettingKind? {
        guard !excludedSensitiveOrTransientKeys.contains(key) else { return nil }
        if let existing = BackupSettingFormatLimits.settingKinds[key] {
            return existing
        }
        switch key {
        case "tr_turnPageType":
            return .int
        case "bs_autoAddOnRead", "bs_tapCoverOpensDetail", "bookshelf.openAnimation",
             "sourceCheck.showBanner", "search.prioritizeUsedSources":
            return .bool
        default:
            return nil
        }
    }

    /// 从 `reader.globalAppearance` JSON 文本中拆分颜色/模式与日夜排版，不依赖 Presentation 层模型。
    static func splitGlobalAppearanceJSON(
        _ json: String
    ) -> (colors: BackupGlobalAppearanceColorRecord?, dayLayoutJSON: String?, nightLayoutJSON: String?) {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let day = object["day"] as? [String: Any],
              let night = object["night"] as? [String: Any] else {
            return (nil, nil, nil)
        }
        let enabled = object["enabled"] as? Bool ?? false
        let modeRaw = object["mode"] as? String ?? "system"
        let dayThemeIndex = (day["themeIndex"] as? NSNumber)?.intValue ?? 12
        let nightThemeIndex = (night["themeIndex"] as? NSNumber)?.intValue ?? 11
        let dayCustomID = day["customThemeID"] as? String
        let nightCustomID = night["customThemeID"] as? String
        let colors = BackupGlobalAppearanceColorRecord(
            enabled: enabled,
            modeRaw: modeRaw,
            dayThemeIndex: dayThemeIndex,
            dayCustomThemeID: dayCustomID,
            nightThemeIndex: nightThemeIndex,
            nightCustomThemeID: nightCustomID
        )
        let dayLayoutJSON = encodeJSONDictionary(day["layout"])
        let nightLayoutJSON = encodeJSONDictionary(night["layout"])
        return (colors, dayLayoutJSON, nightLayoutJSON)
    }

    /// 将颜色/模式或日夜排版选择性合并回现有 `reader.globalAppearance` JSON 字典。
    /// 调用方传给 `localFallbackDayLayoutJSON` / `localFallbackNightLayoutJSON` 的值只能来自本机当前有效排版，
    /// 不得传入未选中的备份排版。
    static func mergingGlobalAppearanceJSON(
        existingJSON: String?,
        colors: BackupGlobalAppearanceColorRecord?,
        dayLayoutJSON: String?,
        nightLayoutJSON: String?,
        localFallbackDayLayoutJSON: String? = nil,
        localFallbackNightLayoutJSON: String? = nil
    ) -> String? {
        var root: [String: Any]
        if let existingJSON,
           let data = existingJSON.data(using: .utf8),
           let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            root = parsed
        } else {
            root = [
                "enabled": colors?.enabled ?? false,
                "mode": colors?.modeRaw ?? "system",
                "day": ["themeIndex": 12],
                "night": ["themeIndex": 11]
            ]
        }

        var day = (root["day"] as? [String: Any]) ?? ["themeIndex": 12]
        var night = (root["night"] as? [String: Any]) ?? ["themeIndex": 11]

        if let colors {
            root["enabled"] = colors.enabled
            root["mode"] = colors.modeRaw
            day["themeIndex"] = colors.dayThemeIndex
            if let dayCustomID = colors.dayCustomThemeID, !dayCustomID.isEmpty {
                day["customThemeID"] = dayCustomID
            } else {
                day.removeValue(forKey: "customThemeID")
            }
            night["themeIndex"] = colors.nightThemeIndex
            if let nightCustomID = colors.nightCustomThemeID, !nightCustomID.isEmpty {
                night["customThemeID"] = nightCustomID
            } else {
                night.removeValue(forKey: "customThemeID")
            }
        }

        if let dayLayout = decodeJSONDictionary(dayLayoutJSON) {
            day["layout"] = dayLayout
        } else if day["layout"] == nil, let fallback = decodeJSONDictionary(localFallbackDayLayoutJSON) {
            day["layout"] = fallback
        }

        if let nightLayout = decodeJSONDictionary(nightLayoutJSON) {
            night["layout"] = nightLayout
        } else if night["layout"] == nil, let fallback = decodeJSONDictionary(localFallbackNightLayoutJSON) {
            night["layout"] = fallback
        }

        // ReaderBookAppearanceProfile 解码要求 day.layout 与 night.layout 同时存在。
        // 若用户仅选了阅读配色且本机此前从未创建全局外观配置，缺少 layout 时不写入残缺 JSON。
        guard day["layout"] != nil, night["layout"] != nil else {
            return nil
        }

        root["day"] = day
        root["night"] = night
        return encodeJSONDictionary(root)
    }

    private static func encodeJSONDictionary(_ value: Any?) -> String? {
        guard let value,
              JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeJSONDictionary(_ json: String?) -> [String: Any]? {
        guard let json,
              let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return object
    }
}
