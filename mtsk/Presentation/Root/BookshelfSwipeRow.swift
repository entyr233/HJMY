import SwiftUI

/// 书架列表行左滑露出「置顶 / 详情 / 删除」。书架是 ScrollView + LazyVGrid，用不了 List 的
/// swipeActions，这里自己实现：只认横向为主的拖动，竖向滑动交给外层 ScrollView；
/// 同一时间只展开一行（由外层传入的 revealedID 控制）。
struct BookshelfSwipeRow<Content: View>: View {
    let id: String
    let isPinned: Bool
    @Binding var revealedID: String?
    let onPin: () -> Void
    let onDetail: () -> Void
    let onDelete: () -> Void
    /// 打开书。由这里决定是否算点击：刚发生过横向拖动、或有任意行处于展开状态时都不打开。
    let onTap: () -> Void
    let onTapCover: (() -> Void)?
    @ViewBuilder let content: ((_ coverAction: (() -> Void)?) -> Content)

    private static var spring: Animation {
        .interactiveSpring(response: 0.28, dampingFraction: 0.88)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isGestureActive = false
    @State private var dragOffset: CGFloat = 0
    @State private var dragAnchorX: CGFloat = 0
    @State private var axisDecision: BookshelfDrawerPolicy.AxisDecision = .undecided
    @State private var closesOtherRowOnly = false

    private let buttonWidth: CGFloat = 68
    private var actionsWidth: CGFloat { buttonWidth * 3 }
    private var isRevealed: Bool { revealedID == id }

    private var restingOffset: CGFloat { isRevealed ? -actionsWidth : 0 }
    private var currentOffset: CGFloat {
        let raw = restingOffset + dragOffset
        if raw > 0 { return raw * 0.15 }
        if raw < -actionsWidth { return -actionsWidth + (raw + actionsWidth) * 0.25 }
        return raw
    }

    private var animatesCapsules: Bool {
        if #available(iOS 26.0, *) { return !reduceMotion }
        return false
    }

    private var swipeActions: some View {
        let visibleWidth = min(max(-currentOffset, 0), actionsWidth)
        // 以右缘为锚点，让三个胶囊随拖动一起放大、分开，松手时与书籍行共用弹簧动画。
        let scale = animatesCapsules ? visibleWidth / actionsWidth : 1
        return HStack(spacing: 0) {
            actionButton(title: isPinned ? String(localized: "取消置顶") : String(localized: "置顶"),
                         color: AppRowActionColor.pin, identifier: "bookshelf.swipe.pin", action: onPin)
            actionButton(title: String(localized: "详情"), color: AppRowActionColor.share,
                         identifier: "bookshelf.swipe.detail", action: onDetail)
            actionButton(title: String(localized: "删除"), color: AppRowActionColor.delete,
                         identifier: "bookshelf.swipe.delete", action: onDelete)
        }
        .frame(width: actionsWidth)
        .scaleEffect(scale, anchor: .trailing)
        .mask(alignment: .trailing) {
            Rectangle().frame(width: visibleWidth)
        }
        .allowsHitTesting(isRevealed && abs(dragOffset) < 1)
        .accessibilityHidden(!isRevealed)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            swipeActions

            content(onTapCover.map { action in { handleTap(action) } })
                .background(ShelfListAppearanceKind.active.hasTransparentBackground ? Color.clear : InkPaper.pageCanvas)
                .contentShape(Rectangle())
                .offset(x: currentOffset)
                // 点击与拖动分开处理：拖过的手势不会再被当成点击打开书；展开时点一下只收起。
                .onTapGesture {
                    handleTap(onTap)
                }
        }
        .clipped()
        .modifier(horizontalDrag)
        // 行被滚出、切到封面模式或换书架时不会走 close()：在这里收起并放开抽屉手势，
        // 否则全局 gate 一直为 true，之后所有右滑都拉不出抽屉。
        .onDisappear {
            axisDecision = .undecided
            dragAnchorX = 0
            closesOtherRowOnly = false
            dragOffset = 0
            if revealedID == id { revealedID = nil }
            if revealedID == nil { BookshelfSwipeGate.isBlockingDrawer = false }
        }
        .onChangeCompat(of: isGestureActive) { active in
            guard !active else { return }
            // 外层 ScrollView 接管滚动时会取消子视图 DragGesture 并跳过 onEnded，必须兜底归位。
            Task { @MainActor in
                await Task.yield()
                guard !isGestureActive, axisDecision != .undecided || dragOffset != 0 else { return }
                settleSwipe(translation: dragOffset, predicted: dragOffset)
            }
        }
        .accessibilityAction(named: Text(isPinned ? String(localized: "取消置顶") : String(localized: "置顶")), onPin)
        .accessibilityAction(named: Text("详情"), onDetail)
        .accessibilityAction(named: Text("删除"), onDelete)
    }

    private func handleTap(_ action: () -> Void) {
        guard !BookshelfSwipeGate.isDrawerDragging,
              !BookshelfSwipeGate.shouldSuppressTap(),
              axisDecision != .horizontal,
              abs(dragOffset) < 1 else { return }
        if revealedID != nil {
            withAnimation(Self.spring) {
                revealedID = nil
                dragOffset = 0
            }
            BookshelfSwipeGate.isBlockingDrawer = false
        } else {
            action()
        }
    }

    private var horizontalDrag: BookshelfHorizontalDrag {
        BookshelfHorizontalDrag(isActive: $isGestureActive, canBegin: { velocity in
            BookshelfDrawerPolicy.classifyRowSwipe(isRevealed: isRevealed,
                hasAnyRevealed: revealedID != nil, translation: velocity,
                isDrawerActive: BookshelfSwipeGate.isDrawerDragging) == .horizontal
        }, onChanged: { value in
                if axisDecision == .undecided {
                    let decision = BookshelfDrawerPolicy.classifyRowSwipe(
                        isRevealed: isRevealed,
                        hasAnyRevealed: revealedID != nil,
                        translation: value.translation,
                        isDrawerActive: BookshelfSwipeGate.isDrawerDragging
                    )
                    guard decision != .undecided else { return }
                    axisDecision = decision
                    if decision == .vertical {
                        // 对齐 UITableView：开始竖向滚动时自动收起已展开的行。
                        if revealedID != nil {
                            withAnimation(Self.spring) {
                                revealedID = nil
                                dragOffset = 0
                            }
                            BookshelfSwipeGate.isBlockingDrawer = false
                        }
                        return
                    }
                    dragAnchorX = value.translation.width
                    BookshelfSwipeGate.isBlockingDrawer = true
                    if let currentRevealed = revealedID, currentRevealed != id {
                        withAnimation(Self.spring) { revealedID = nil }
                        if value.translation.width > 0 {
                            closesOtherRowOnly = true
                            return
                        }
                    }
                }
                guard axisDecision == .horizontal, !closesOtherRowOnly else { return }
                let deltaX = value.translation.width - dragAnchorX
                if !isRevealed, deltaX > 0 {
                    dragOffset = 0
                    return
                }
                dragOffset = deltaX
        }, onEnded: { value in
            let deltaX = value.translation.width - dragAnchorX
            let predictedDeltaX = value.predictedEndTranslation.width - dragAnchorX
            settleSwipe(translation: deltaX, predicted: predictedDeltaX)
        })
    }

    private func settleSwipe(translation: CGFloat, predicted: CGFloat) {
        let wasHorizontal = axisDecision == .horizontal
        let onlyClosedOther = closesOtherRowOnly
        axisDecision = .undecided
        dragAnchorX = 0
        closesOtherRowOnly = false
        guard wasHorizontal else {
            if dragOffset != 0 {
                withAnimation(Self.spring) { dragOffset = 0 }
            }
            BookshelfSwipeGate.isBlockingDrawer = revealedID != nil
            return
        }
        BookshelfSwipeGate.noteHorizontalDragEnded()
        if onlyClosedOther {
            withAnimation(Self.spring) { dragOffset = 0 }
            BookshelfSwipeGate.isBlockingDrawer = revealedID != nil
            return
        }
        let current = restingOffset + translation
        let projected = restingOffset + predicted
        let shouldReveal: Bool
        if isRevealed {
            // 已展开状态：向右拖回超过 30% 或快速向右甩动即收起。
            let draggedClosed = current > -actionsWidth * 0.7
            let flickedClosed = translation > 16 && projected > -actionsWidth * 0.45
            shouldReveal = !(draggedClosed || flickedClosed)
        } else {
            // 增加第三个按钮后仍保持约 62pt 的展开距离。
            let draggedOpen = current <= -62
            let flickedOpen = translation <= -22 && projected <= -actionsWidth * 0.55
            shouldReveal = draggedOpen || flickedOpen
        }
        // 在同一个动画事务里同时更新 revealedID 和归零 dragOffset，消除松手瞬间的跳帧抖动。
        let animation: Animation = animatesCapsules && shouldReveal
            ? .interactiveSpring(response: 0.32, dampingFraction: 0.74)
            : Self.spring
        withAnimation(animation) {
            revealedID = shouldReveal ? id : (isRevealed ? nil : revealedID)
            dragOffset = 0
        }
        BookshelfSwipeGate.isBlockingDrawer = revealedID != nil
    }

    private func close() {
        withAnimation(Self.spring) {
            if revealedID == id { revealedID = nil }
            dragOffset = 0
        }
        BookshelfSwipeGate.isBlockingDrawer = false
    }

    private func actionButton(
        title: String,
        color: UIColor,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            close()
            action()
        } label: {
            Text(title)
                .font(.body)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(width: buttonWidth)
                .frame(maxHeight: .infinity)
                .background {
                    if #available(iOS 26.0, *) {
                        Capsule().fill(Color(uiColor: color))
                            .frame(maxHeight: 52)
                            .padding(3)
                    } else {
                        Color(uiColor: color)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// 书架行与负一屏抽屉手势的互斥门禁：
/// 1. 书籍行在横向拖动或已展开时，`isBlockingDrawer = true`，右滑收起行不会顺带拉出负一屏；
/// 2. 抽屉在拖动时，`isDrawerDragging = true`，书籍行不响应左滑或点击；
/// 3. 横向拖动刚结束的短暂窗口内抑制 `onTapGesture` 误触打开书籍。
@MainActor
enum BookshelfSwipeGate {
    static var isBlockingDrawer = false
    static var isDrawerDragging = false
    private static var lastHorizontalDragEndedAt: TimeInterval = 0

    static func noteHorizontalDragEnded() {
        lastHorizontalDragEndedAt = ProcessInfo.processInfo.systemUptime
    }

    static func shouldSuppressTap(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        now - lastHorizontalDragEndedAt < 0.15
    }
}

/// 书架置顶记录：按置顶先后保存书籍 ID，最近置顶的排在最前。
enum BookshelfPinStore {
    static let key = "bs_pinnedBookIDs"

    static func load(_ defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    static func toggle(_ bookID: String, in ids: [String]) -> [String] {
        var next = ids.filter { $0 != bookID }
        if next.count == ids.count { next.insert(bookID, at: 0) }
        return next
    }

    /// 置顶的书按置顶顺序排在前面，其余保持原有排序。
    static func applying(_ pinned: [String], to items: [BookshelfItemViewData]) -> [BookshelfItemViewData] {
        guard !pinned.isEmpty else { return items }
        let rank = Dictionary(pinned.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let top = items.filter { rank[$0.bookID] != nil }.sorted { rank[$0.bookID]! < rank[$1.bookID]! }
        return top + items.filter { rank[$0.bookID] == nil }
    }
}
