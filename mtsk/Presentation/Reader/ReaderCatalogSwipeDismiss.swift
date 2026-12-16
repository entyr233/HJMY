import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 目录全屏覆层「任意位置左往右滑跟手退出」纯策略计算，供在线与本地小说阅读器共用。
public enum CatalogSwipeDismissPolicy {
    /// 水平位移/速度必须显著大于纵向分量，确保不干扰章节/书签/笔记纵向滚动。
    public static let horizontalRatio: CGFloat = 1.5
    /// 触发退出的最小横向位移比例（结合上下限，适配小屏 iPhone 到 iPad）。
    public static let dismissDistanceFraction: CGFloat = 0.28
    public static let minDismissDistance: CGFloat = 88
    public static let maxDismissDistance: CGFloat = 140
    /// 快速右甩时的最小位移与速度阈值。
    public static let flickMinTranslation: CGFloat = 24
    public static let flickMinVelocity: CGFloat = 650
    /// 松手时明显向左回拉的速度阈值（低于该值视为取消退出）。
    public static let cancelReverseVelocity: CGFloat = -120
    /// 跟手拖动期间底层正文阴影遮罩最大不透明度。
    public static let maxScrimOpacity: CGFloat = 0.14

    /// 判定当前拖动手势是否应由目录右滑退出接管。
    /// 严格要求从左往右（`x > 0`），避免拦截纵向滚动与右往左滑动删除。
    public static func shouldBegin(
        translation: CGPoint,
        velocity: CGPoint,
        hasHorizontalScrollConflict: Bool = false
    ) -> Bool {
        guard !hasHorizontalScrollConflict else { return false }
        let vector = (abs(translation.x) > 1 || abs(translation.y) > 1) ? translation : velocity
        guard vector.x > 0 else { return false }
        return vector.x > abs(vector.y) * horizontalRatio
    }

    /// 计算跟手横向偏移量（限制在 `[0, containerWidth]`）。
    public static func clampedOffset(translationX: CGFloat, containerWidth: CGFloat) -> CGFloat {
        guard containerWidth > 0 else { return max(0, translationX) }
        return min(max(0, translationX), containerWidth)
    }

    /// 计算底层正文遮罩不透明度（拖动越接近退出，遮罩越淡直至完全露出正文）。
    public static func scrimOpacity(for offsetX: CGFloat, containerWidth: CGFloat) -> Double {
        guard containerWidth > 0, offsetX > 0 else { return 0 }
        let progress = min(max(offsetX / containerWidth, 0), 1)
        return Double(maxScrimOpacity * (1 - progress))
    }

    /// 计算当前容器宽度对应的位移退出阈值。
    public static func dismissThreshold(for containerWidth: CGFloat) -> CGFloat {
        guard containerWidth > 0 else { return minDismissDistance }
        return min(max(containerWidth * dismissDistanceFraction, minDismissDistance), maxDismissDistance)
    }

    /// 松手时判断是否完成退出。
    public static func shouldCompleteDismiss(
        translationX: CGFloat,
        velocityX: CGFloat,
        containerWidth: CGFloat
    ) -> Bool {
        guard velocityX > cancelReverseVelocity else { return false }
        let clamped = max(0, translationX)
        if clamped >= dismissThreshold(for: containerWidth) {
            return true
        }
        return clamped >= flickMinTranslation && velocityX >= flickMinVelocity
    }
}

/// 在线及本地小说阅读器目录全屏覆层专用的交互式右滑退出容器。
/// 拖动期间目录整页跟手向右平移并透出底层真实正文，达阈值松手后平滑滑出并直接回到纯净正文。
struct ReaderCatalogSwipeDismissContainer<Content: View>: View {
    let isEnabled: Bool
    let onDismissCompleted: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var isCompletingDismiss = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let scrimOpacity = CatalogSwipeDismissPolicy.scrimOpacity(for: dragOffset, containerWidth: width)

            ZStack {
                if dragOffset > 0.5 && scrimOpacity > 0.001 {
                    Color.black
                        .opacity(scrimOpacity)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                if dragOffset > 0.5 {
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.16)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    // 只固定宽度，高度由外层铺满安全区的 frame 决定。这里原本写死
                    // proxy.size.height（安全区高度），外层又忽略了安全区，渐变会被
                    // 垂直居中，顶部状态栏和底部 Home 指示条处各缺一截。
                    .frame(width: 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .offset(x: dragOffset - 16)
                    .ignoresSafeArea(edges: .vertical)
                    .allowsHitTesting(false)
                }

                content()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .background(
                        CatalogSwipePanInstaller(
                            isEnabled: isEnabled && !isCompletingDismiss,
                            onBegan: {
                                dismissKeyboardIfNeeded()
                                isDragging = true
                            },
                            onChanged: { translationX in
                                guard !isCompletingDismiss else { return }
                                dragOffset = CatalogSwipeDismissPolicy.clampedOffset(
                                    translationX: translationX,
                                    containerWidth: width
                                )
                            },
                            onEnded: { translationX, velocityX in
                                finishDrag(
                                    translationX: translationX,
                                    velocityX: velocityX,
                                    containerWidth: width
                                )
                            },
                            onCancelled: {
                                resetDragOffset()
                            }
                        )
                    )
                    .offset(x: dragOffset)
            }
        }
    }

    private func finishDrag(translationX: CGFloat, velocityX: CGFloat, containerWidth: CGFloat) {
        isDragging = false
        guard !isCompletingDismiss else { return }
        if CatalogSwipeDismissPolicy.shouldCompleteDismiss(
            translationX: translationX,
            velocityX: velocityX,
            containerWidth: containerWidth
        ) {
            isCompletingDismiss = true
            dismissKeyboardIfNeeded()
            if reduceMotion {
                dragOffset = containerWidth
                onDismissCompleted()
                return
            }
            let remaining = max(0, containerWidth - dragOffset)
            let speed = max(velocityX, 900)
            let duration = min(max(Double(remaining / speed), 0.14), 0.24)
            withAnimation(.easeOut(duration: duration)) {
                dragOffset = containerWidth
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                onDismissCompleted()
            }
        } else {
            resetDragOffset()
        }
    }

    private func resetDragOffset() {
        isDragging = false
        guard !isCompletingDismiss else { return }
        if reduceMotion {
            dragOffset = 0
        } else {
            withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.88)) {
                dragOffset = 0
            }
        }
    }

    private func dismissKeyboardIfNeeded() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

#if canImport(UIKit)
/// 在目录容器所在的 UIKit 宿主视图上安装全屏右滑手势，通过 delegate 精准仲裁：
/// - 纵向滚动：立即放行给 `UITableView` / `ScrollView`；
/// - 右往左滑动：立即放行给书签/笔记行左滑删除等手势；
/// - 左往右滑动：接管拖动并抑制列表同时滚动，实现与系统设置页一致的跟手右滑退出。
private struct CatalogSwipePanInstaller: UIViewRepresentable {
    var isEnabled: Bool
    var onBegan: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat) -> Void
    var onCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isEnabled: isEnabled,
            onBegan: onBegan,
            onChanged: onChanged,
            onEnded: onEnded,
            onCancelled: onCancelled
        )
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onAttach = { [weak coordinator = context.coordinator] anchor in
            coordinator?.installIfNeeded(from: anchor)
        }
        view.onDetach = { [weak coordinator = context.coordinator] in
            coordinator?.uninstall()
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.isEnabled = isEnabled
        coordinator.onBegan = onBegan
        coordinator.onChanged = onChanged
        coordinator.onEnded = onEnded
        coordinator.onCancelled = onCancelled
        coordinator.updateEnabledState()
        coordinator.installIfNeeded(from: uiView)
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        uiView.onAttach = nil
        uiView.onDetach = nil
        coordinator.uninstall()
    }

    final class AnchorView: UIView {
        var onAttach: ((UIView) -> Void)?
        var onDetach: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                onAttach?(self)
            } else {
                onDetach?()
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var onBegan: () -> Void
        var onChanged: (CGFloat) -> Void
        var onEnded: (CGFloat, CGFloat) -> Void
        var onCancelled: () -> Void

        private weak var installedHostView: UIView?
        private var panGesture: UIPanGestureRecognizer?
        private var touchStartedInHorizontalScroll = false

        init(
            isEnabled: Bool,
            onBegan: @escaping () -> Void,
            onChanged: @escaping (CGFloat) -> Void,
            onEnded: @escaping (CGFloat, CGFloat) -> Void,
            onCancelled: @escaping () -> Void
        ) {
            self.isEnabled = isEnabled
            self.onBegan = onBegan
            self.onChanged = onChanged
            self.onEnded = onEnded
            self.onCancelled = onCancelled
        }

        func installIfNeeded(from anchor: UIView) {
            guard anchor.window != nil, let targetView = resolveGestureHostView(from: anchor) else { return }
            if installedHostView === targetView, let pan = panGesture {
                pan.isEnabled = isEnabled
                return
            }
            uninstall()
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = true
            pan.delegate = self
            pan.isEnabled = isEnabled
            targetView.addGestureRecognizer(pan)
            installedHostView = targetView
            panGesture = pan
        }

        func updateEnabledState() {
            panGesture?.isEnabled = isEnabled
        }

        func uninstall() {
            if let pan = panGesture, let host = installedHostView {
                host.removeGestureRecognizer(pan)
            }
            panGesture = nil
            installedHostView = nil
        }

        private func resolveGestureHostView(from anchor: UIView) -> UIView? {
            var current: UIView? = anchor.superview
            var best: UIView? = current
            while let view = current {
                if view.bounds.width >= 200 && view.bounds.height >= 200 {
                    best = view
                    // 优先停在当前最近的完整覆层视图或窗口内宿主，避免越过模态层级。
                    if String(describing: type(of: view)).contains("UIHostingView") {
                        return view
                    }
                }
                current = view.superview
            }
            return best
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isEnabled, gestureRecognizer === panGesture else { return false }
            if touch.view is UISlider { return false }
            touchStartedInHorizontalScroll = Self.hasScrollableHorizontalAncestor(from: touch.view, upTo: installedHostView)
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  pan === panGesture,
                  let host = installedHostView else {
                return false
            }
            return CatalogSwipeDismissPolicy.shouldBegin(
                translation: pan.translation(in: host),
                velocity: pan.velocity(in: host),
                hasHorizontalScrollConflict: touchStartedInHorizontalScroll
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard isEnabled,
                  gestureRecognizer === panGesture,
                  let host = installedHostView,
                  otherGestureRecognizer !== gestureRecognizer,
                  otherGestureRecognizer is UIPanGestureRecognizer,
                  let otherView = otherGestureRecognizer.view,
                  otherView.isDescendant(of: host) else {
                return false
            }
            // 让目录/书签/笔记内的 UIScrollView（UITableView/List/ScrollView）等待右滑判定，
            // 纵向滚动与左滑删除会在 shouldBegin 立即返回 false 时无缝放行。
            return otherView is UIScrollView
        }

        @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let host = installedHostView else { return }
            let translationX = pan.translation(in: host).x
            let velocityX = pan.velocity(in: host).x
            switch pan.state {
            case .began:
                onBegan()
                onChanged(translationX)
            case .changed:
                onChanged(translationX)
            case .ended:
                onEnded(translationX, velocityX)
            case .cancelled, .failed:
                onCancelled()
            default:
                break
            }
        }

        private static func hasScrollableHorizontalAncestor(from view: UIView?, upTo limit: UIView?) -> Bool {
            var current = view
            while let node = current, node !== limit {
                if let scrollView = node as? UIScrollView,
                   scrollView.isScrollEnabled,
                   scrollView.contentSize.width > scrollView.bounds.width + 1,
                   scrollView.contentOffset.x > 1 {
                    return true
                }
                current = node.superview
            }
            return false
        }
    }
}
#endif
