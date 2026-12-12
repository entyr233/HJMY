import CoreGraphics
import Foundation
import SwiftUI

/// 小说正文四向拉动手势方向（上拉 / 下拉 / 左拉 / 右拉）。
public enum ReaderSwipeDirection: String, CaseIterable, Identifiable, Sendable {
    case up
    case down
    case left
    case right

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .up: return "上拉"
        case .down: return "下拉"
        case .left: return "左拉"
        case .right: return "右拉"
        }
    }

    public var storageKey: String {
        "reader.swipeGesture.\(rawValue)"
    }
}

/// 小说正文四向拉动手势可绑定的功能动作。
public enum ReaderSwipeGestureAction: String, CaseIterable, Identifiable, Sendable {
    case none
    case exitReader
    case toggleBookmark
    case openCatalog
    case openSourceSwitch
    case toggleNightMode
    case toggleReadAloud
    case toggleMenu

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "无须处理"
        case .exitReader: return "退出阅读"
        case .toggleBookmark: return "加入/去除书签"
        case .openCatalog: return "打开目录"
        case .openSourceSwitch: return "换源"
        case .toggleNightMode: return "切换日/夜间模式"
        case .toggleReadAloud: return "朗读/听书"
        case .toggleMenu: return "呼出菜单"
        }
    }
}

public struct ReaderSwipeGestureConfiguration: Equatable, Sendable {
    public let up: ReaderSwipeGestureAction
    public let down: ReaderSwipeGestureAction
    public let left: ReaderSwipeGestureAction
    public let right: ReaderSwipeGestureAction

    public init(
        up: ReaderSwipeGestureAction = .none,
        down: ReaderSwipeGestureAction = .none,
        left: ReaderSwipeGestureAction = .none,
        right: ReaderSwipeGestureAction = .none
    ) {
        self.up = up
        self.down = down
        self.left = left
        self.right = right
    }

    /// 兼容旧版持久化值（addBookmark / removeBookmark 统一合并为 toggleBookmark）。
    public static func resolvedAction(from rawValue: String?) -> ReaderSwipeGestureAction {
        guard let rawValue else { return .none }
        if rawValue == "addBookmark" || rawValue == "removeBookmark" {
            return .toggleBookmark
        }
        return ReaderSwipeGestureAction(rawValue: rawValue) ?? .none
    }

    public static func current(defaults: UserDefaults = .standard) -> Self {
        return Self(
            up: resolvedAction(from: defaults.string(forKey: ReaderSwipeDirection.up.storageKey)),
            down: resolvedAction(from: defaults.string(forKey: ReaderSwipeDirection.down.storageKey)),
            left: resolvedAction(from: defaults.string(forKey: ReaderSwipeDirection.left.storageKey)),
            right: resolvedAction(from: defaults.string(forKey: ReaderSwipeDirection.right.storageKey))
        )
    }

    public func filtering(supportedActions: Set<ReaderSwipeGestureAction>) -> Self {
        func keep(_ action: ReaderSwipeGestureAction) -> ReaderSwipeGestureAction {
            action != .none && supportedActions.contains(action) ? action : .none
        }
        return Self(
            up: keep(up),
            down: keep(down),
            left: keep(left),
            right: keep(right)
        )
    }

    public func action(for direction: ReaderSwipeDirection) -> ReaderSwipeGestureAction {
        switch direction {
        case .up: return up
        case .down: return down
        case .left: return left
        case .right: return right
        }
    }

    public var hasAnyAction: Bool {
        up != .none || down != .none || left != .none || right != .none
    }

    public var hasVerticalAction: Bool {
        up != .none || down != .none
    }

    public var hasHorizontalAction: Bool {
        left != .none || right != .none
    }

    public var activeSummaryText: String {
        let pairs: [(ReaderSwipeDirection, ReaderSwipeGestureAction)] = [
            (.up, up), (.down, down), (.left, left), (.right, right)
        ].filter { $0.1 != .none }
        guard !pairs.isEmpty else { return "均保持默认翻页" }
        return pairs.map { "\($0.0.title)：\($0.1.title)" }.joined(separator: " · ")
    }
}

public enum ReaderSwipeGesturePolicy {
    /// 抬手生效所需最小位移。
    static let triggerDistance: CGFloat = 56
    /// 快速轻拂时的最小位移与速度。
    static let flickDistance: CGFloat = 36
    static let flickVelocity: CGFloat = 750
    /// 主方向必须显著大于副方向，避免斜向翻页误触。
    static let directionRatio: CGFloat = 1.35

    public static func conflictsWithTurnPageType(_ direction: ReaderSwipeDirection, turnPageType: Int) -> Bool {
        let isVerticalPaging = (turnPageType == 2 || turnPageType == 3)
        switch direction {
        case .up, .down:
            return isVerticalPaging
        case .left, .right:
            return !isVerticalPaging
        }
    }

    /// 手势开始判定方向：translation 为零时回退用 velocity。
    public static func detectedDirection(translation: CGPoint, velocity: CGPoint) -> ReaderSwipeDirection? {
        let vector = (abs(translation.x) > 1 || abs(translation.y) > 1) ? translation : velocity
        let ax = abs(vector.x)
        let ay = abs(vector.y)
        guard ax > 0 || ay > 0 else { return nil }
        if ay >= ax * directionRatio {
            return vector.y < 0 ? .up : .down
        }
        if ax >= ay * directionRatio {
            return vector.x < 0 ? .left : .right
        }
        return nil
    }

    /// 手势结束时核对位移/速度阈值，返回生效方向与动作。
    public static func resolvedAction(
        translation: CGPoint,
        velocity: CGPoint,
        configuration: ReaderSwipeGestureConfiguration
    ) -> (ReaderSwipeDirection, ReaderSwipeGestureAction)? {
        guard let direction = detectedDirection(translation: translation, velocity: .zero) else {
            return nil
        }
        let action = configuration.action(for: direction)
        guard action != .none else { return nil }

        let primaryTravel: CGFloat
        let primaryVelocity: CGFloat
        switch direction {
        case .up:
            primaryTravel = -translation.y
            primaryVelocity = -velocity.y
        case .down:
            primaryTravel = translation.y
            primaryVelocity = velocity.y
        case .left:
            primaryTravel = -translation.x
            primaryVelocity = -velocity.x
        case .right:
            primaryTravel = translation.x
            primaryVelocity = velocity.x
        }

        // 若抬手时用户已明显反向回拉，视为取消本次手势。
        guard primaryVelocity >= -120 else { return nil }
        if primaryTravel >= triggerDistance {
            return (direction, action)
        }
        if primaryTravel >= flickDistance && primaryVelocity >= flickVelocity {
            return (direction, action)
        }
        return nil
    }
}

/// 工具栏展开时正文被遮罩覆盖，拖动仍使用正文的方向、阈值和动作。
struct TextReaderChromeSurface: View {
    var supportedActions: Set<ReaderSwipeGestureAction> = Set(ReaderSwipeGestureAction.allCases)
    let onHideChrome: () -> Void
    let onSwipe: (ReaderSwipeDirection, ReaderSwipeGestureAction) -> Void

    var body: some View {
        Color.black.opacity(0.001)
            .contentShape(Rectangle())
            .onTapGesture(perform: onHideChrome)
            .gesture(
                DragGesture(minimumDistance: 18).onEnded { value in
                    let translation = CGPoint(x: value.translation.width, y: value.translation.height)
                    let velocity: CGPoint
                    if #available(iOS 17.0, *) {
                        velocity = CGPoint(x: value.velocity.width, y: value.velocity.height)
                    } else {
                        velocity = .zero
                    }
                    let config = ReaderSwipeGestureConfiguration.current().filtering(supportedActions: supportedActions)
                    if let (direction, action) = ReaderSwipeGesturePolicy.resolvedAction(
                        translation: translation, velocity: velocity, configuration: config
                    ) {
                        onSwipe(direction, action)
                    }
                }
            )
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// 文本阅读器「手势操作」设置页（支持模态 sheet 或 NavigationLink 推入）。
struct ReaderSwipeGestureEditor: View {
    @Environment(\.dismiss) private var dismiss
    var showsDoneButton: Bool = false
    var allowsSourceSwitch: Bool = true
    var allowsBookmark: Bool = true
    var onShowTutorial: (() -> Void)? = nil

    @AppStorage(ReaderSwipeDirection.up.storageKey) private var upActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.down.storageKey) private var downActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.left.storageKey) private var leftActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.right.storageKey) private var rightActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage("tr_turnPageType") private var turnPageType = 0

    private var availableActions: [ReaderSwipeGestureAction] {
        ReaderSwipeGestureAction.allCases.filter { action in
            if !allowsSourceSwitch && action == .openSourceSwitch { return false }
            if !allowsBookmark && action == .toggleBookmark { return false }
            return true
        }
    }

    var body: some View {
        Form {
            Section {
                gesturePickerRow(direction: .up, rawBinding: $upActionRaw)
                gesturePickerRow(direction: .down, rawBinding: $downActionRaw)
                gesturePickerRow(direction: .left, rawBinding: $leftActionRaw)
                gesturePickerRow(direction: .right, rawBinding: $rightActionRaw)
            } header: {
                Text("正文滑动手势")
            } footer: {
                Text("工具栏展开或收起时，滑动正文都按这里的设置执行。只有设为「退出阅读」的方向才会退出。也可轻点工具栏左上角的返回按钮。")
            }

            if let onShowTutorial {
                Section {
                    Button("查看基础阅读手势说明") {
                        dismiss()
                        onShowTutorial()
                    }
                    .accessibilityIdentifier("reader.swipeGesture.tutorial")
                }
            }

            Section {
                Button("全部重置为无须处理", role: .destructive) {
                    upActionRaw = ReaderSwipeGestureAction.none.rawValue
                    downActionRaw = ReaderSwipeGestureAction.none.rawValue
                    leftActionRaw = ReaderSwipeGestureAction.none.rawValue
                    rightActionRaw = ReaderSwipeGestureAction.none.rawValue
                }
                .accessibilityIdentifier("reader.swipeGesture.reset")
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle("手势操作")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if showsDoneButton {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            normalizeLegacyStoredValues()
        }
    }

    private func normalizeLegacyStoredValues() {
        let pairs: [Binding<String>] = [$upActionRaw, $downActionRaw, $leftActionRaw, $rightActionRaw]
        for binding in pairs {
            let resolved = ReaderSwipeGestureConfiguration.resolvedAction(from: binding.wrappedValue).rawValue
            if binding.wrappedValue != resolved {
                binding.wrappedValue = resolved
            }
        }
    }

    @ViewBuilder
    private func gesturePickerRow(direction: ReaderSwipeDirection, rawBinding: Binding<String>) -> some View {
        let selected = ReaderSwipeGestureConfiguration.resolvedAction(from: rawBinding.wrappedValue)
        let isUnsupportedInCurrentContext = selected != .none && !availableActions.contains(selected)
        let conflicts = selected != .none && !isUnsupportedInCurrentContext
            && ReaderSwipeGesturePolicy.conflictsWithTurnPageType(direction, turnPageType: turnPageType)
        let pickerBinding = Binding<String>(
            get: { isUnsupportedInCurrentContext ? ReaderSwipeGestureAction.none.rawValue : selected.rawValue },
            set: { rawBinding.wrappedValue = $0 }
        )

        VStack(alignment: .leading, spacing: 4) {
            Picker(direction.title, selection: pickerBinding) {
                ForEach(availableActions) { action in
                    Text(action.title).tag(action.rawValue)
                }
            }
            .accessibilityIdentifier("reader.swipeGesture.\(direction.rawValue)")

            if isUnsupportedInCurrentContext {
                Text("当前已设为「\(selected.title)」，本地书籍中会自动忽略；可在此改为其他功能。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if conflicts {
                Text("当前翻页模式下将优先响应「\(selected.title)」，翻页可使用点击区域。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// 交互面板内实时展示四向滑动手势绑定摘要。
struct ReaderSwipeGestureSummaryGrid: View {
    @AppStorage(ReaderSwipeDirection.up.storageKey) private var upActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.down.storageKey) private var downActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.left.storageKey) private var leftActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.right.storageKey) private var rightActionRaw = ReaderSwipeGestureAction.none.rawValue

    private var configuration: ReaderSwipeGestureConfiguration {
        ReaderSwipeGestureConfiguration(
            up: ReaderSwipeGestureConfiguration.resolvedAction(from: upActionRaw),
            down: ReaderSwipeGestureConfiguration.resolvedAction(from: downActionRaw),
            left: ReaderSwipeGestureConfiguration.resolvedAction(from: leftActionRaw),
            right: ReaderSwipeGestureConfiguration.resolvedAction(from: rightActionRaw)
        )
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(ReaderSwipeDirection.allCases) { direction in
                let action = configuration.action(for: direction)
                let isConfigured = action != .none
                HStack(spacing: 6) {
                    Text(direction.title)
                        .appChromeFont(size: 12, weight: .medium)
                        .foregroundStyle(ReadingChromeStyle.onChrome(0.58))
                    Spacer(minLength: 4)
                    Text(action.title)
                        .appChromeFont(size: 12, weight: isConfigured ? .semibold : .regular)
                        .foregroundStyle(isConfigured ? ReaderSettingsStyle.accent : ReadingChromeStyle.onChrome(0.75))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isConfigured ? ReaderSettingsStyle.accent.opacity(0.10) : ReadingChromeStyle.wellFill)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(direction.title)，\(action.title)")
            }
        }
    }
}
