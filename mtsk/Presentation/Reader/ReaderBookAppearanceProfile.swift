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
        var layout: ReaderLayoutPreferences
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
