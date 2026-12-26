import SwiftUI
import UIKit

struct BookshelfDragValue {
    let isStartAllowed: Bool
    let translation: CGSize
    let predictedEndTranslation: CGSize
    let isCancelled: Bool
}

private struct HomeSwipeReservedFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// 首页中自带横滑操作的控件上报可见区域，不额外添加手势或拦截点击。
    func reservesHomeSwipe() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: HomeSwipeReservedFrames.self, value: [proxy.frame(in: .global)])
            }
            .allowsHitTesting(false)
        }
    }
}

/// 仅在手势起点查询。滚动改变位置时无需触发首页视图刷新。
private final class HomeSwipeRegions {
    var frames: [CGRect] = []
}

/// Reject vertical touches before recognition. Ignoring onChanged after a
/// SwiftUI drag has begun is too late to give a ScrollView its pan back.
struct BookshelfHorizontalDrag: ViewModifier {
    /// iOS 18 以下走 SwiftUI DragGesture：外层 ScrollView 接管时它会被取消且不调 onEnded，
    /// RootView 靠这个 GestureState 回落到 false 来兜底归位。
    let isActive: GestureState<Bool>
    let shouldReceiveTouch: (CGPoint, Bool) -> Bool
    let canBegin: (CGSize) -> Bool
    let onChanged: (BookshelfDragValue) -> Void
    let onEnded: (BookshelfDragValue) -> Void
    @State private var regions = HomeSwipeRegions()

    private func acceptsStart(_ point: CGPoint) -> Bool {
        shouldReceiveTouch(point, regions.frames.contains { $0.contains(point) })
    }

    func body(content: Content) -> some View {
        draggable(content)
            .onPreferenceChange(HomeSwipeReservedFrames.self) { [regions] in regions.frames = $0 }
    }

    @ViewBuilder
    private func draggable(_ content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(DirectionalPan(
                shouldReceiveTouch: acceptsStart,
                canBegin: canBegin,
                onChanged: onChanged,
                onEnded: onEnded
            ))
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .global)
                    .updating(isActive) { _, active, _ in active = true }
                    .onChanged {
                        onChanged(.init(
                            isStartAllowed: acceptsStart($0.startLocation),
                            translation: $0.translation,
                            predictedEndTranslation: $0.predictedEndTranslation,
                            isCancelled: false
                        ))
                    }
                    .onEnded {
                        onEnded(.init(
                            isStartAllowed: acceptsStart($0.startLocation),
                            translation: $0.translation,
                            predictedEndTranslation: $0.predictedEndTranslation,
                            isCancelled: false
                        ))
                    }
            )
        }
    }
}

@available(iOS 18.0, *)
private struct DirectionalPan: UIGestureRecognizerRepresentable {
    let shouldReceiveTouch: (CGPoint) -> Bool
    let canBegin: (CGSize) -> Bool
    let onChanged: (BookshelfDragValue) -> Void
    let onEnded: (BookshelfDragValue) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(shouldReceiveTouch: shouldReceiveTouch, canBegin: canBegin)
    }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.shouldReceiveTouch = shouldReceiveTouch
        context.coordinator.canBegin = canBegin
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let delta = pan.translation(in: pan.view)
        let velocity = pan.velocity(in: pan.view)
        let value = BookshelfDragValue(
            isStartAllowed: true,
            translation: CGSize(width: delta.x, height: delta.y),
            predictedEndTranslation: CGSize(width: delta.x + velocity.x * 0.2, height: delta.y + velocity.y * 0.2),
            isCancelled: false
        )
        switch pan.state {
        case .began, .changed:
            onChanged(value)
        case .ended:
            onEnded(value)
        case .cancelled, .failed:
            onEnded(.init(
                isStartAllowed: false,
                translation: value.translation,
                predictedEndTranslation: value.translation,
                isCancelled: true
            ))
        default: break
        }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var shouldReceiveTouch: (CGPoint) -> Bool
        var canBegin: (CGSize) -> Bool

        init(
            shouldReceiveTouch: @escaping (CGPoint) -> Bool,
            canBegin: @escaping (CGSize) -> Bool
        ) {
            self.shouldReceiveTouch = shouldReceiveTouch
            self.canBegin = canBegin
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer.numberOfTouches == 0, let window = gestureRecognizer.view?.window else { return false }
            return shouldReceiveTouch(touch.location(in: window))
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return canBegin(CGSize(width: velocity.x, height: velocity.y))
        }
    }
}

/// Scoped compatibility for iOS 16.0–16.3. It only touches the closest ancestor
/// scroll view; other tabs/readers keep their own scrolling policy.
struct BookshelfVerticalBounceProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.scheduleConfiguration() }
    final class Probe: UIView {
        override func didMoveToWindow() { super.didMoveToWindow(); scheduleConfiguration() }
        func scheduleConfiguration() {
            DispatchQueue.main.async { [weak self] in
                var candidate = self?.superview
                while let view = candidate {
                    if let scroll = view as? UIScrollView {
                        scroll.bounces = true
                        scroll.alwaysBounceVertical = true
                        return
                    }
                    candidate = view.superview
                }
            }
        }
    }
}

extension View {
    @ViewBuilder
    func bookshelfVerticalBounce() -> some View {
        if #available(iOS 16.4, *) { self.scrollBounceBehavior(.always, axes: .vertical) }
        else { self }
    }
}
