//
//  BackupSettingModels.swift
//  mtsk
//
//  备份设置记录、校验限制与设置键类型字典（纯 Foundation，不依赖 MeViewModel 或 Presentation 层）。
//

import Foundation

enum BackupSettingKind: String, Codable, Sendable {
    case string
    case bool
    case int
    case double
    case stringArray
    /// 以 Base64 文本存放的小型偏好对象（与 `ConfigTransferValueKind.data` 对齐）。
    case data
}

struct BackupSettingRecord: Codable, Hashable, Sendable {
    let key: String
    let kind: BackupSettingKind
    let value: String
}

enum BackupSettingFormatLimits {
    static let maxDataBytes = 50 * 1_024 * 1_024
    static let maxSourceCount = 20_000
    static let maxProgressCount = 100_000
    static let maxSearchHistoryCount = 5_000
    static let maxSettingCount = 512
    static let maxSearchKeywordBytes = 2_048
    static let maxSettingValueBytes = 8 * 1_024 * 1_024
    static let maxRSSArticlesValueBytes = maxDataBytes
    static let maxTotalSettingValueBytes = maxDataBytes
    static let maxStringArrayCount = 100_000
    static let dateFormat = "yyyyMMdd-HHmmss"
    static let rssSubscriptionsKey = "rss.subscriptions"
    static let rssArticlesKey = "rss.articles"

    /// 与 `ConfigTransferCatalog` 保持一致的设置项类型清单（纯键名字符串，供 Core/Application 共用）。
    static let settingKinds: [String: BackupSettingKind] = [
        "reader.theme.index": .int,
        "reader.globalAppearance": .string,
        "reader.brightness.followsSystem": .bool,
        "reader.brightness.manualValue": .double,
        "reader.layout.presetLibrary.v1": .string,
        "tr_fontName": .string,
        "tr_fontSize": .double,
        "reader.line.spacing": .double,
        "reader.layout.presetID": .string,
        "reader.layout.topMargin": .double,
        "reader.layout.bottomMargin": .double,
        "reader.layout.marginsAreExtraSpace.v1": .bool,
        "reader.layout.widgetVerticalMarginsAreRelative.v1": .bool,
        "reader.layout.widgetLeft": .double,
        "reader.layout.widgetRight": .double,
        "reader.layout.widgetBottom": .double,
        "reader.layout.widgetTitleLeft": .double,
        "reader.layout.widgetTitleTop": .double,
        "reader.layout.headerHorizontalFollowsBody": .bool,
        "reader.layout.footerHorizontalFollowsBody": .bool,
        "reader.padding.horizontal": .double,
        "reader.padding.vertical": .double,
        "reader.typography.headIndentCharacters": .double,
        "reader.typography.fontWeight": .double,
        "reader.typography.wordSpacing": .double,
        "reader.typography.paragraphSpacing": .double,
        "reader.typography.titleWordSpacing": .double,
        "reader.typography.titleLineSpacing": .double,
        "reader.typography.titleTopSpacing": .double,
        "reader.typography.titleBottomSpacing": .double,
        "reader.typography.titleParagraphSpacing": .double,
        "reader.typography.titleFontWeight": .double,
        "reader.typography.titleFontSizeOffset": .double,
        "reader.typography.titleAlignment": .int,
        "reader.alignment": .int,
        "reader.typeset.style": .int,
        "reader.header.fontSize": .double,
        "reader.header.fontWeight": .double,
        "reader.footer.fontSize": .double,
        "reader.footer.fontWeight": .double,
        "tr_speakType": .int,
        "tr_speechRate": .double,
        "tr_speechPitch": .double,
        "tr_speechVoiceIdentifier": .string,
        "tr_speechEngine": .int,
        "tr_speechHTTPEndpoint": .string,
        "tr_speechHTTPMethod": .string,
        "tr_speechHTTPContentType": .string,
        "tr_speechHTTPAuthTemplate": .string,
        "tr_speechHTTPVoice": .string,
        "tr_speechHTTPVoiceListURL": .string,
        "tr_speechHTTPVoiceListCache": .string,
        "tr_speechHTTPBodyTemplate": .string,
        "fanjianZi": .int,
        "tr_iPadDoubleCol": .bool,
        "changLiang": .bool,
        "tr_autoDarkModel": .bool,
        "tr_autoHomeIndicator": .bool,
        "r_statusBarStatus": .int,
        "r_statusBarVisibility": .int,
        "r_popGestureType": .int,
        "cr_popGestureType": .int,
        "reader.swipeGesture.up": .string,
        "reader.swipeGesture.down": .string,
        "reader.swipeGesture.left": .string,
        "reader.swipeGesture.right": .string,
        "reader.swipeGesture.showHint": .bool,
        "reader.tapZones": .string,
        "reader.page.turn.animation": .bool,
        "reader.page.turn.followSystemReduceMotion": .bool,
        "tr_showTime": .bool,
        "tr_showBatView": .bool,
        "tr_showBatLabel": .bool,
        "tr_showCpTitle": .bool,
        "tr_showProgress": .bool,
        "tr_showFProgress": .bool,
        "tr_useLongPress": .bool,
        "reader.selectionMenu.configuration.v1": .string,
        "search_showHis": .bool,
        "search_showRel": .bool,
        "search_showFilterTip": .bool,
        "search_filterSourceT": .string,
        "search_filterResultT": .string,
        "bs_shiDu": .bool,
        "autoRead": .bool,
        "bs_sortType": .string,
        "bs_shelfRowCustomization": .string,
        "bs_updateType": .string,
        "bs_showUpdateBadge": .bool,
        "home.showReadingStatsTab": .bool,
        "bs_notifyOnUpdate": .bool,
        "bookshelf.display.mode": .string,
        "bookshelf.resumeCardMode": .string,
        "discover.displayMode": .string,
        "bookshelf.customGroups": .string,
        "bookshelf.filter.finishedOnly": .bool,
        "autoCloud": .bool,
        "incCloud": .bool,
        "webdav.endpoint": .string,
        "webdav.username": .string,
        "webdav.autoSync": .bool,
        "webdav.autoSyncIntervalHours": .int,
        "webdav.lastAutoSyncAt": .double,
        rssSubscriptionsKey: .string,
        rssArticlesKey: .string,
        "mtsk.bookReadingModeOverride.v1": .string,
        "reader.bookmarks": .stringArray,
        // 从配置迁移整合的安全偏好键（不含 `icloud.backup.automatic` / `webdav.autoSync`）
        "app.skin": .string,
        "yelan.appearance": .string,
        "app.haptics.enabled": .bool,
        "cr_pageType": .string,
        "comic_prefetchingEnabled": .bool,
        "comic.chapter.fontSize": .double,
        "comic.chapter.fontWeight": .double,
        "cr_showCpTitle": .bool,
        "cr_showPProgress": .bool,
        "cr_showFProgress": .bool,
        "cr_fastS": .bool,
        "cr_showS": .bool,
        "cr_showSI": .bool,
        "reader.dialogueHighlightDefault": .data,
        "reader.prefetch.forwardCount": .int,
        "reader.tutorial.never.show": .bool,
        "reader.listening.startPositionPreference": .string,
        "reader.listening.defaultsForNewBooks": .data,
        "com.mtsk.readaloud.pill_compact": .bool,
        "com.mtsk.readaloud.pill_edge": .string,
        "com.mtsk.readaloud.pill_fraction": .double,
        "com.mtsk.audiobook.display_mode": .string,
        "bookshelf.active.shelf": .string,
        "bookshelf.batchExportFormat": .string,
        "dengxia.discover.listGrid": .bool,
        "sourceSwitch.relaxAuthorMatch": .bool,
        "icloud.backup.includeLocalBooks": .bool,
        "icloud.backup.intervalHours": .int,
        "webdav.restoreStrategy": .string
    ]
}

struct BackupSettingValidationLimits: Equatable, Sendable {
    let maxGenericValueBytes: Int
    let maxRSSArticlesValueBytes: Int
    let maxTotalValueBytes: Int
    let maxStringArrayCount: Int

    static let production = BackupSettingValidationLimits(
        maxGenericValueBytes: BackupSettingFormatLimits.maxSettingValueBytes,
        maxRSSArticlesValueBytes: BackupSettingFormatLimits.maxRSSArticlesValueBytes,
        maxTotalValueBytes: BackupSettingFormatLimits.maxTotalSettingValueBytes,
        maxStringArrayCount: BackupSettingFormatLimits.maxStringArrayCount
    )

    static let iCloud = BackupSettingValidationLimits(
        maxGenericValueBytes: BackupSettingFormatLimits.maxSettingValueBytes,
        maxRSSArticlesValueBytes: ICloudBackupPackage.maximumDataBytes,
        maxTotalValueBytes: ICloudBackupPackage.maximumDataBytes,
        maxStringArrayCount: BackupSettingFormatLimits.maxStringArrayCount
    )
}
