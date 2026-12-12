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
    case addBookmark
    case removeBookmark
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
        case .addBookmark: return "加入书签"
        case .removeBookmark: return "去除书签"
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

    public static func current(defaults: UserDefaults = .standard) -> Self {
        func read(_ dir: ReaderSwipeDirection) -> ReaderSwipeGestureAction {
            guard let raw = defaults.string(forKey: dir.storageKey),
                  let action = ReaderSwipeGestureAction(rawValue: raw) else {
                return .none
            }
            return action
        }
        return Self(
            up: read(.up),
            down: read(.down),
            left: read(.left),
            right: read(.right)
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

/// 文本阅读器「手势操作」设置页（支持模态 sheet 或 NavigationLink 推入）。
struct ReaderSwipeGestureEditor: View {
    @Environment(\.dismiss) private var dismiss
    var showsDoneButton: Bool = false

    @AppStorage(ReaderSwipeDirection.up.storageKey) private var upActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.down.storageKey) private var downActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.left.storageKey) private var leftActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage(ReaderSwipeDirection.right.storageKey) private var rightActionRaw = ReaderSwipeGestureAction.none.rawValue
    @AppStorage("tr_turnPageType") private var turnPageType = 0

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
                Text("默认均为「无须处理」，不干扰原有翻页。设为具体功能后，在隐藏菜单且非选字状态下朝对应方向滑动正文即可触发。")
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
    }

    @ViewBuilder
    private func gesturePickerRow(direction: ReaderSwipeDirection, rawBinding: Binding<String>) -> some View {
        let selected = ReaderSwipeGestureAction(rawValue: rawBinding.wrappedValue) ?? .none
        let conflicts = selected != .none && ReaderSwipeGesturePolicy.conflictsWithTurnPageType(direction, turnPageType: turnPageType)

        VStack(alignment: .leading, spacing: 4) {
            Picker(direction.title, selection: rawBinding) {
                ForEach(ReaderSwipeGestureAction.allCases) { action in
                    Text(action.title).tag(action.rawValue)
                }
            }
            .accessibilityIdentifier("reader.swipeGesture.\(direction.rawValue)")

            if conflicts {
                Text("当前翻页模式下将优先响应此手势，翻页可使用点击区域。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}
