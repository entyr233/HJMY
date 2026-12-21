import Foundation

struct ReaderBookAppearanceScope: Equatable, Sendable {
    let bookID: String
    let systemIsDark: Bool

    static func onlineBookID(_ bookID: String) -> String { "online-book::" + bookID }
}

struct ReaderBookAppearanceProfile: Codable, Equatable, Sendable {
    enum Mode: String, Codable, CaseIterable, Sendable {
        case system, day, night

        var title: String {
            switch self {
            case .system: return String(localized: "跟随系统")
            case .day: return String(localized: "固定白天")
            case .night: return String(localized: "固定夜间")
            }
        }

        func isDark(systemIsDark: Bool) -> Bool {
            switch self {
            case .system: return systemIsDark
            case .day: return false
            case .night: return true
            }
        }
    }

    struct Variant: Codable, Equatable, Sendable {
        var themeIndex: Int
        var customThemeID: String?
        var layout: ReaderLayoutPreferences

        init(themeIndex: Int, customThemeID: String? = nil, layout: ReaderLayoutPreferences) {
            self.themeIndex = themeIndex
            self.customThemeID = customThemeID
            self.layout = layout
        }
    }

    var enabled: Bool
    var mode: Mode
    var day: Variant
    var night: Variant

    subscript(isDark: Bool) -> Variant {
        get { isDark ? night : day }
        set {
            if isDark { night = newValue }
            else { day = newValue }
        }
    }

    /// 白天与夜间共用同一套排版（以白天 `day.layout` 为准），日夜方案仅区分背景配色。
    var unifiedLayout: ReaderLayoutPreferences {
        get { day.layout }
        set {
            day.layout = newValue
            night.layout = newValue
        }
    }

    /// 将历史方案中可能分叉的夜间排版同步为白天排版，确保昼夜排版统一。
    func synchronizingLayoutToDay() -> ReaderBookAppearanceProfile {
        guard night.layout != day.layout else { return self }
        var copy = self
        copy.night.layout = copy.day.layout
        return copy
    }
}

struct ReaderBookAppearanceDraft: Identifiable, Sendable {
    enum ScopeTab: String, CaseIterable, Identifiable, Sendable {
        case global
        case book

        var id: String { rawValue }

        var title: String {
            switch self {
            case .global: return String(localized: "全部书籍")
            case .book: return String(localized: "仅当前书")
            }
        }
    }

    let bookID: String?
    let systemIsDark: Bool
    let globalProfileAtOpen: ReaderBookAppearanceProfile?
    var globalProfile: ReaderBookAppearanceProfile
    let bookProfileAtOpen: ReaderBookAppearanceProfile?
    var bookProfile: ReaderBookAppearanceProfile
    var initialTab: ScopeTab

    var id: String { bookID ?? "global" }
}

struct BackupGlobalAppearanceRestoreFallback: Equatable, Sendable {
    var dayFellBack: Bool = false
    var nightFellBack: Bool = false

    var hasFallback: Bool { dayFellBack || nightFellBack }

    var noticeMessage: String? {
        switch (dayFellBack, nightFellBack) {
        case (true, true):
            return String(localized: "全局白天和夜间自定义背景在本机未找到对应资源，已自动回退为默认预设")
        case (true, false):
            return String(localized: "全局白天自定义背景在本机未找到对应资源，已自动回退为默认预设")
        case (false, true):
            return String(localized: "全局夜间自定义背景在本机未找到对应资源，已自动回退为默认预设")
        case (false, false):
            return nil
        }
    }
}
