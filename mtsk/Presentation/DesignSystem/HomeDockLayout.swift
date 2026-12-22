import SwiftUI
import Foundation

/// 悬浮导航栏里可放置的按键。
/// 新增按键只需在这里补一个 case，并在 `HomeDockView` 里接上对应动作。
enum HomeDockItemID: String, CaseIterable, Identifiable {
    case shelf
    case discover
    case stats
    case search
    case importBooks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: return String(localized: "书架")
        case .discover: return String(localized: "发现")
        case .stats: return String(localized: "统计")
        case .search: return String(localized: "搜索")
        case .importBooks: return String(localized: "添加书籍")
        }
    }

    var systemImage: String {
        switch self {
        case .shelf: return "books.vertical"
        case .discover: return "safari"
        case .stats: return "chart.bar.xaxis"
        case .search: return "magnifyingglass"
        case .importBooks: return "plus"
        }
    }

    /// 页面入口固定保留，避免用户把某个页面切没了。
    var isRequired: Bool { self == .shelf || self == .discover }

    /// 受「阅读统计」开关控制：关闭统计时自动隐藏，但不改用户保存的顺序。
    var requiresStatsEnabled: Bool { self == .stats }
}

/// 悬浮导航栏按键的显示方式。
enum HomeDockDisplayMode: Int, CaseIterable, Identifiable {
    /// 图标在上、文字在下。
    case iconAndText = 0
    /// 只有图标，每项 44pt 圆形热区。
    case iconOnly = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .iconAndText: return String(localized: "图标 + 文字")
        case .iconOnly: return String(localized: "仅图标")
        }
    }
}

/// 悬浮导航栏在屏幕上的停靠位置。
enum HomeDockPosition: Int, CaseIterable, Identifiable {
    case left = 0
    case center = 1
    case right = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .left: return String(localized: "居左")
        case .center: return String(localized: "居中")
        case .right: return String(localized: "居右")
        }
    }
}

/// 悬浮导航栏布局偏好：只存按键 ID 的顺序与展示参数，标题、图标、动作仍由共享层提供。
/// 所有键都在 UserDefaults，设置页与导航栏共用同一份 `@AppStorage`，改完立即生效。
enum HomeDockLayout {
    static let orderKey = "ui.homeDock.items.order.v1"
    static let displayModeKey = "ui.homeDock.displayMode.v1"
    static let positionKey = "ui.homeDock.position.v1"
    static let autoShrinkKey = "ui.homeDock.autoShrink.v1"

    static let defaultOrder: [HomeDockItemID] = [.shelf, .discover, .stats, .search, .importBooks]
    static let defaultOrderRaw = encode(defaultOrder)

    static func encode(_ items: [HomeDockItemID]) -> String {
        items.map(\.rawValue).joined(separator: ",")
    }

    /// 解码保存的顺序：去重、补齐必需项，未知值忽略（升级/降级都不至于把导航栏弄坏）。
    static func decode(_ raw: String) -> [HomeDockItemID] {
        var result: [HomeDockItemID] = []
        for part in raw.split(separator: ",") {
            guard let id = HomeDockItemID(rawValue: String(part)), !result.contains(id) else { continue }
            result.append(id)
        }
        for required in HomeDockItemID.allCases where required.isRequired && !result.contains(required) {
            result.insert(required, at: 0)
        }
        if result.isEmpty { return defaultOrder }
        return result
    }

    /// 实际渲染的按键：过滤掉关闭统计时的「统计」项。
    static func visible(from items: [HomeDockItemID], showsStats: Bool) -> [HomeDockItemID] {
        items.filter { !($0.requiresStatsEnabled && !showsStats) }
    }
}
