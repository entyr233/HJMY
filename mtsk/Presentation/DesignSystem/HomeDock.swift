import SwiftUI
import Foundation

// MARK: - 全新书架界面开关

/// 全新书架界面（底部 Dock + 沉浸顶栏）的开关模式。
/// - automatic：跟随系统——iOS 26+ 自动开启，更低版本自动关闭（默认）。
/// - on：始终开启（仍受系统版本下限约束，iOS 25 及以下无法开启）。
/// - off：始终关闭，界面回到加入新界面之前的样子。
enum HomeDockMode: Int, CaseIterable {
    case automatic = 0
    case on = 1
    case off = 2

    var title: String {
        switch self {
        case .automatic: return String(localized: "自动（iOS 26+）")
        case .on: return String(localized: "始终开启")
        case .off: return String(localized: "关闭")
        }
    }
}

/// 全新界面的统一设置与系统能力判定。
enum HomeDockSettings {
    // v2：旧 key(ui.homeDock.mode) 在老版本默认 automatic，覆盖安装的真机上会残留
    // 开启值，导致打磨中的新界面被意外激活并白屏。换新 key 让旧残留彻底失效，
    // 覆盖安装也必然按默认(.off)走；用户仍可在设置里手动开启（写入 v2 key）。
    static let modeKey = "ui.homeDock.mode.v2"
    /// 默认跟随系统：iOS 26+ 自动开启，更低版本自动关闭；用户仍可在设置里强制开关。
    static let defaultMode: HomeDockMode = .automatic

    /// 新界面所需下限 iOS 26（全屏手势 + 新液态玻璃）。
    static var systemSupportsNewUI: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    static func isEnabled(mode: HomeDockMode) -> Bool {
        guard systemSupportsNewUI else { return false }
        return mode != .off
    }

    static func mode(fromRaw raw: Int) -> HomeDockMode {
        HomeDockMode(rawValue: raw) ?? defaultMode
    }
}

// MARK: - 导航栏图标与配色（跟随主题）

/// 悬浮导航栏的图标随主题更换：按主题 id 取一套 SF Symbol。
/// 只登记四套内置主题；导入主题或以后新增的主题自动回落纸墨，不会缺图标。
enum HomeDockThemeIcons {
    /// 纸墨：打开的书 / 指南针 / 柱状图。
    static let refinedIcons: [HomeDockItemID: String] = [
        .shelf: "book",
        .discover: "safari",
        .stats: "chart.bar.xaxis",
        .search: "magnifyingglass",
        .importBooks: "plus"
    ]

    /// 经典：三本书 / 地球 / 折线图。
    static let classicIcons: [HomeDockItemID: String] = [
        .shelf: "books.vertical",
        .discover: "globe",
        .stats: "chart.line.uptrend.xyaxis",
        .search: "magnifyingglass",
        .importBooks: "plus"
    ]

    /// 灯下：书签书 / 方位罗盘 / 实心柱状图。
    static let dengxiaIcons: [HomeDockItemID: String] = [
        .shelf: "bookmark",
        .discover: "location.circle",
        .stats: "chart.bar.fill",
        .search: "magnifyingglass",
        .importBooks: "plus"
    ]

    /// 夜阑：合上的书 / 星芒 / 饼图。
    static let yelanIcons: [HomeDockItemID: String] = [
        .shelf: "book.closed",
        .discover: "sparkles",
        .stats: "chart.pie",
        .search: "magnifyingglass",
        .importBooks: "plus"
    ]

    static func set(for themeID: String) -> [HomeDockItemID: String] {
        switch themeID {
        case AppTheme.classic.id: return classicIcons
        case AppTheme.dengxiaID: return dengxiaIcons
        case AppTheme.yelanID: return yelanIcons
        default: return refinedIcons
        }
    }

    /// 图标线重也跟主题走：经典偏粗、夜阑偏细，搜索与加号靠它区分。
    static func weight(for themeID: String) -> Font.Weight {
        switch themeID {
        case AppTheme.classic.id: return .semibold
        case AppTheme.dengxiaID: return .medium
        case AppTheme.yelanID: return .light
        default: return .regular
        }
    }

    static func symbol(for item: HomeDockItemID, themeID: String = AppTheme.current.id) -> String {
        set(for: themeID)[item] ?? refinedIcons[item] ?? item.systemImage
    }
}

// MARK: - 底部 Dock

/// 底部胶囊操作栏：书架 / 发现 / 统计 + 搜索 + 添加。
/// - 选中态：与导航栏同 r 角的椭圆胶囊，刚好包住图标和文字，在按键之间弹簧滑动；
/// - 间距：按键等分可用宽度，增删按键或换机型自动重算；
/// - 收缩态：上滑收成当前页图标（不是加号），点一下展开；
/// - 图标与配色跟随当前主题。
struct HomeDockView: View {
    @Binding var mode: HomeMode
    /// 是否显示「统计」标签（跟随原设置，"关闭阅读统计"时隐藏，保持功能一致）。
    let showsStats: Bool
    let onSearch: () -> Void
    /// 导入动作：展开态的「+」用原生 Menu 展示（带图标、锚定按钮、原生弹出动画）。
    let importActions: HomeImportActions
    /// 收缩态：由父层按页面滚动方向驱动——内容向上滑（往下看）收起，向下滑（往回看）展开。
    @Binding var shrunk: Bool
    /// 导航栏可用宽度（屏幕宽减去左右留白），用来按按键数量均分间距。
    var availableWidth: CGFloat = 340

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace

    @AppStorage(HomeDockLayout.orderKey) private var orderRaw = HomeDockLayout.defaultOrderRaw
    @AppStorage(HomeDockLayout.displayModeKey) private var displayModeRaw = HomeDockDisplayMode.iconAndText.rawValue

    /// 当前主题 id：主题切换时 RootView 会按 renderIdentity 重建内容树，这里读到的必然是新主题。
    private var themeID: String { AppTheme.current.id }
    private var iconWeight: Font.Weight { HomeDockThemeIcons.weight(for: themeID) }

    private func symbol(_ item: HomeDockItemID) -> String {
        HomeDockThemeIcons.symbol(for: item, themeID: themeID)
    }

    /// 可切换的页面顺序（滑动选中用），统计关闭时不含统计。
    private var switchableModes: [HomeMode] {
        showsStats ? [.bookshelf, .discover, .stats] : [.bookshelf, .discover]
    }

    /// 当前要渲染的按键（顺序来自设置页；关闭统计时隐藏统计项）。
    private var visibleItems: [HomeDockItemID] {
        HomeDockLayout.visible(from: HomeDockLayout.decode(orderRaw), showsStats: showsStats)
    }

    /// 除「添加书籍」外的按键（它是 46pt 的圆形加号，不参与等分）。
    private var actionItems: [HomeDockItemID] {
        visibleItems.filter { $0 != .importBooks }
    }

    private var showsAddButton: Bool { visibleItems.contains(.importBooks) }

    private var displayMode: HomeDockDisplayMode {
        HomeDockDisplayMode(rawValue: displayModeRaw) ?? .iconAndText
    }

    /// 每个按键的宽度：按可用宽度与按键数量均分，夹在 44…72 之间。
    private var itemWidth: CGFloat {
        let count = max(1, actionItems.count)
        let gaps = CGFloat(max(0, count - 1)) * 2 + (showsAddButton ? 2 : 0)
        let reserved = 20 + (showsAddButton ? 46 : 0) + gaps
        let usable = max(0, availableWidth - reserved)
        let minWidth: CGFloat = displayMode == .iconOnly ? 44 : 46
        return min(72, max(minWidth, floor(usable / CGFloat(count))))
    }

    private var dockAnimation: Animation {
        reduceMotion ? AppMotion.navigation(reduceMotion: true) : .spring(response: 0.45, dampingFraction: 0.72)
    }

    private var selectionAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.62)
    }

    /// 收缩态显示当前所在页面的图标。
    private var currentPageSymbol: String {
        switch mode {
        case .bookshelf: return symbol(.shelf)
        case .discover: return symbol(.discover)
        case .stats: return symbol(.stats)
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            if shrunk {
                // 收缩态只留当前页图标，点它展开。
                shrunkButton
            } else {
                ForEach(visibleItems) { item in
                    switch item {
                    case .shelf:
                        dockTab(item, page: .bookshelf)
                    case .discover:
                        dockTab(item, page: .discover)
                    case .stats:
                        dockTab(item, page: .stats)
                    case .search:
                        dockAction(item, action: onSearch)
                    case .importBooks:
                        addButton
                    }
                }
            }
        }
        // 收缩态：44 圆钮 + 左右各 7 padding = 58，宽高相等 → 正圆。
        .padding(.horizontal, shrunk ? 7 : 10)
        .frame(height: shrunk ? 58 : 66)
        // 只裁剪内容；玻璃背景用全 App 统一的 appGlass（原生玻璃 / 按 iOS 版本兜底）。
        .clipShape(Capsule(style: .continuous))
        .appGlass(in: Capsule(style: .continuous))
        .animation(dockAnimation, value: shrunk)
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onEnded { value in
                    // 收缩态只有当前页图标，不参与页面切换。
                    guard !shrunk else { return }
                    let dx = value.translation.width
                    if dx < -36 {
                        switchMode(by: 1)   // 左滑 → 下一个
                    } else if dx > 36 {
                        switchMode(by: -1)  // 右滑 → 上一个
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.dock")
    }

    // MARK: 按键

    /// 页面入口（书架 / 发现 / 统计）：图标在上、文字在下；选中时整项被椭圆胶囊包住。
    @ViewBuilder
    private func dockTab(_ item: HomeDockItemID, page: HomeMode) -> some View {
        let selected = mode == page
        Button {
            select(page)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol(item))
                    .font(.system(size: 20, weight: iconWeight))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(selected ? HomeDockTokens.accent : HomeDockTokens.iconIdle)
                    .frame(height: 23)
                    .scaleEffect(selected && !reduceMotion ? 1.06 : 1)
                if displayMode == .iconAndText {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? HomeDockTokens.accent : HomeDockTokens.iconIdle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(width: itemWidth, height: displayMode == .iconAndText ? 54 : 44)
            .background { selectionCapsule(isSelected: selected) }
            .contentShape(Rectangle())
        }
        .buttonStyle(HomeDockPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("home.dock.\(page.accessibilityKey)")
    }

    /// 选中态胶囊：与导航栏同心同 r 角；图标 + 文字模式包住整项，仅图标模式是一枚 44pt 圆。
    @ViewBuilder
    private func selectionCapsule(isSelected: Bool) -> some View {
        if isSelected {
            if displayMode == .iconOnly {
                Capsule(style: .continuous)
                    .fill(HomeDockTokens.accentSoft)
                    .appGlass(in: Capsule(style: .continuous))
                    .frame(width: 44, height: 44)
                    .matchedGeometryEffect(id: "home.dock.selection", in: selectionNamespace)
            } else {
                Capsule(style: .continuous)
                    .fill(HomeDockTokens.accentSoft)
                    .appGlass(in: Capsule(style: .continuous))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 4)
                    .matchedGeometryEffect(id: "home.dock.selection", in: selectionNamespace)
            }
        }
    }

    /// 动作键（搜索）：只显示图标，但占一个等宽的格子，间距才均匀。
    @ViewBuilder
    private func dockAction(_ item: HomeDockItemID, action: @escaping () -> Void) -> some View {
        Button {
            AppHaptics.light()
            action()
        } label: {
            Image(systemName: symbol(item))
                .font(.system(size: 20, weight: iconWeight))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(HomeDockTokens.iconActive)
                .frame(width: itemWidth, height: displayMode == .iconAndText ? 54 : 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(HomeDockPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("home.dock.search")
    }

    /// 展开态的加号：原生 Menu，从按钮位置弹出带图标的菜单。
    private var addButton: some View {
        Menu {
            HomeImportMenuItems(actions: importActions)
        } label: {
            addPlusGlyph
        }
        .accessibilityLabel(String(localized: "添加"))
        .accessibilityIdentifier("home.dock.add")
    }

    private var addPlusGlyph: some View {
        Image(systemName: symbol(.importBooks))
            .font(.system(size: 22, weight: iconWeight))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(Circle().fill(HomeDockTokens.accent))
            .contentShape(Circle())
    }

    /// 收缩态：显示当前页图标，点按展开。
    private var shrunkButton: some View {
        Button {
            expand()
        } label: {
            Image(systemName: currentPageSymbol)
                .font(.system(size: 21, weight: iconWeight))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(HomeDockTokens.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(HomeDockTokens.accentSoft))
                .contentShape(Circle())
        }
        .buttonStyle(HomeDockPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(String(localized: "展开"))
        .accessibilityIdentifier("home.dock.add")
    }

    // MARK: 行为

    private func select(_ page: HomeMode) {
        guard mode != page else { return }
        if reduceMotion {
            mode = page
        } else {
            withAnimation(selectionAnimation) { mode = page }
        }
        AppHaptics.light()
    }

    /// 在 Dock 上横向滑动切换页面：左滑下一个、右滑上一个，跨过阈值即生效。
    private func switchMode(by delta: Int) {
        guard let current = switchableModes.firstIndex(of: mode) else { return }
        let target = min(max(current + delta, 0), switchableModes.count - 1)
        guard target != current else { return }
        select(switchableModes[target])
        expand()
    }

    private func expand() {
        guard shrunk else { return }
        withAnimation(dockAnimation) { shrunk = false }
    }
}

/// 监听页面滚动方向并驱动 Dock 滑动收缩：
/// - 手指上滑（内容往下看）→ `onChange(true)`，Dock 收起成当前页图标；
/// - 手指下滑（往回看）→ `onChange(false)`，Dock 展开。
/// 用 ScrollGeometry 读偏移变化，不挂任何手势，避免和抽屉右滑、列表横滑抢手势。
struct DockScrollCollapseModifier: ViewModifier {
    let onChange: ((Bool) -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let onChange {
            if #available(iOS 18.0, *) {
                content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { oldValue, newValue in
                    let delta = newValue - oldValue
                    if delta > 1 {
                        onChange(true)
                    } else if delta < -1 {
                        onChange(false)
                    }
                }
            } else {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - 样式 token

/// 全部取当前主题的色板：强调色用 inkAccent，次级文字色用 inkSecondary。
/// 主题切换会重建内容树，这里读到的一定是新主题的颜色。
private enum HomeDockTokens {
    static var accent: Color { InkPaper.accent }
    static var accentSoft: Color { InkPaper.accentSoft }
    static var iconIdle: Color { InkPaper.inkSecondary }
    static var iconActive: Color { InkPaper.ink }
}

/// 果冻按压：按下时横向略宽、纵向略矮（像被捏扁），松手用欠阻尼弹簧回弹。
/// 跟随系统减弱动态效果设置，开启后不再形变。
private struct HomeDockPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                x: configuration.isPressed ? (reduceMotion ? 1 : 1.06) : 1,
                y: configuration.isPressed ? (reduceMotion ? 1 : 0.90) : 1
            )
            .animation(.spring(response: 0.42, dampingFraction: 0.45), value: configuration.isPressed)
    }
}

// MARK: - 沉浸式顶栏（标题 + 菜单）

/// 新界面统一沉浸式顶栏：左侧大标题 + 可选副标题，右侧独立玻璃按钮。
/// 三页（书架/发现/统计）共用，保证每一页都是同一套沉浸外观。
struct HomeDockHeader: View {
    let title: String
    var subtitle: String? = String(localized: "晚上好，接着读吧")
    /// 右侧按钮；传 nil 则不显示（统计页用）。
    var actionIcon: String? = "line.3.horizontal"
    var actionLabel: String = String(localized: "打开菜单")
    var actionIdentifier: String = "root.drawer.button"
    let onAction: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                if HomeHeaderAppearanceKind.active.usesSerifHomeTitle {
                    Text(title)
                        .dengxiaTitle(size: 30, bold: true)
                        .foregroundStyle(HomeDockTokens.iconActive)
                } else {
                    Text(title)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(HomeDockTokens.iconActive)
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let actionIcon {
                Button(action: onAction) {
                    Image(systemName: actionIcon)
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(HomeDockTokens.iconActive)
                        .frame(width: 42, height: 42)
                        // 纯系统原生液态玻璃：不叠手绘描边/投影，保留原生色散折射，
                        // 与「列表/精选」system segmented 质感一致。
                        .appGlass(in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(HomeDockPressStyle(reduceMotion: reduceMotion))
                .accessibilityLabel(actionLabel)
                .accessibilityIdentifier(actionIdentifier)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }
}
