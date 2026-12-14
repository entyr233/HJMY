import SwiftUI
import UIKit

/// One canvas contract for slicing, drawing and adjacent-chapter caches.
/// Nonnegative widget offsets are absolute; negatives move out from the safe
/// baseline. Body margins add space beyond protected insets.
struct ReaderViewportLayout: Equatable {
    static let columnSpacing: CGFloat = 20
    static let footerHeight: CGFloat = 18
    let body: CGRect
    let title: CGRect
    let footer: CGRect
    let isDoubleColumn: Bool

    /// Layout equality that ignores floating-point noise. The safe-area insets are derived by
    /// converting window coordinates, which yields values like 39.99999999999994 vs 40.0 and
    /// 348.0000000000001 vs 348.0 for the very same layout. An exact `!=` treated that as a new
    /// viewport and repaginated the whole chapter, flipping back and forth on every page turn.
    func isApproximatelyEqual(to other: ReaderViewportLayout, tolerance: CGFloat = 0.01) -> Bool {
        func close(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
                && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
        }
        return isDoubleColumn == other.isDoubleColumn
            && close(body, other.body) && close(title, other.title) && close(footer, other.footer)
    }

    var columnSize: CGSize {
        CGSize(width: isDoubleColumn ? (body.width - Self.columnSpacing) / 2 : body.width, height: body.height)
    }

    /// Preserve legacy absolute positions for zero/positive values. Negative
    /// values intentionally enter the safe area, stopping at the physical edge.
    private static func verticalWidgetInset(_ value: CGFloat, safeArea: CGFloat, spacing: CGFloat) -> CGFloat {
        let safe = safeArea.isFinite ? max(0, safeArea) : 0
        let baseline = safe > 0 ? safe + spacing : 0
        guard value.isFinite else { return baseline }
        return value < 0 ? max(0, baseline + value) : max(value, baseline)
    }

    static func resolvedTitleTop(_ value: CGFloat, safeAreaTop: CGFloat) -> CGFloat {
        verticalWidgetInset(value, safeArea: safeAreaTop, spacing: 8)
    }

    static func resolvedFooterBottom(_ value: CGFloat, safeAreaBottom: CGFloat) -> CGFloat {
        verticalWidgetInset(value, safeArea: safeAreaBottom, spacing: 4)
    }

    /// SwiftUI footers sit inside the safe area; UIKit uses absolute positions.
    static func footerSafeAreaPadding(_ value: CGFloat, safeAreaBottom: CGFloat) -> CGFloat {
        resolvedFooterBottom(value, safeAreaBottom: safeAreaBottom) - safeAreaBottom
    }

    /// Dynamic footer height computed from `ReaderPageFooterLayoutMetrics`.
    /// Returns 0 when `!visibility.showsFooter`, 18pt at default 11pt single-row,
    /// and 2-row height on narrow screens with large fonts.
    static func resolvedFooterHeight(
        for visibility: ReaderPageInfoVisibility,
        availableWidth: CGFloat,
        snapshot: ReaderPageInfoSnapshot? = nil,
        sampleProgressText: String? = nil
    ) -> CGFloat {
        guard visibility.showsFooter else { return 0 }
        return ReaderPageFooterLayoutMetrics.conservativeSample(
            for: visibility,
            availableWidth: availableWidth,
            snapshot: snapshot,
            sampleProgressText: sampleProgressText
        ).totalHeight
    }

    /// Space the body always keeps clear of the status bar, home indicator and
    /// the page title/footer widgets. 上边距/下边距 are added on top of this.
    static func protectedInsets(safeAreaInsets: UIEdgeInsets, widgetInsets: ReaderPageWidgetInsets,
                                visibility: ReaderPageInfoVisibility, isScroll: Bool,
                                availableFooterWidth: CGFloat? = nil) -> (top: CGFloat, bottom: CGFloat) {
        let titleTop = resolvedTitleTop(widgetInsets.titleTop, safeAreaTop: safeAreaInsets.top)
        let footerBottom = resolvedFooterBottom(widgetInsets.bottom, safeAreaBottom: safeAreaInsets.bottom)
        var top = safeAreaInsets.top + 8
        var bottom = safeAreaInsets.bottom + 8
        if visibility.showChapterTitle {
            top = max(top, titleTop + visibility.headerStyle.height + ReaderPageLayout.titleToBodySpacing)
        }
        // Scroll mode has SwiftUI-owned widgets in the same absolute positions.
        if visibility.showsFooter {
            let dynamicFooterHeight = availableFooterWidth.map {
                resolvedFooterHeight(for: visibility, availableWidth: $0)
            } ?? visibility.footerStyle.singleLineHeight
            if dynamicFooterHeight > 0 {
                bottom = max(bottom, footerBottom + dynamicFooterHeight + 8)
            }
        }
        return (top, bottom)
    }

    /// Shared factory from `ReaderLayoutPreferences` so readers, live preview,
    /// and the unified typography editor (e.g. `titleParagraphSpacing` guard)
    /// all read the exact same `body.height` and widget rects.
    static func make(
        for layout: ReaderLayoutPreferences,
        bounds: CGRect,
        safeAreaInsets: UIEdgeInsets,
        allowsDoubleColumn: Bool = false,
        isScroll: Bool = false
    ) -> ReaderViewportLayout {
        ReaderViewportLayout(
            bounds: bounds,
            safeAreaInsets: safeAreaInsets,
            horizontalPadding: CGFloat(layout.horizontalPadding),
            topMargin: CGFloat(layout.topMargin),
            bottomMargin: CGFloat(layout.bottomMargin),
            widgetInsets: layout.widgetInsets,
            visibility: layout.pageInfoVisibility,
            allowsDoubleColumn: allowsDoubleColumn,
            fontSize: CGFloat(layout.fontSize),
            isScroll: isScroll
        )
    }

    static func availableBodyHeight(
        for layout: ReaderLayoutPreferences,
        viewportSize: CGSize,
        safeAreaInsets: UIEdgeInsets,
        allowsDoubleColumn: Bool = false,
        isScroll: Bool = false
    ) -> CGFloat {
        make(
            for: layout,
            bounds: CGRect(origin: .zero, size: viewportSize),
            safeAreaInsets: safeAreaInsets,
            allowsDoubleColumn: allowsDoubleColumn,
            isScroll: isScroll
        ).body.height
    }

    init(bounds: CGRect, safeAreaInsets: UIEdgeInsets, horizontalPadding: CGFloat,
         topMargin: CGFloat, bottomMargin: CGFloat, widgetInsets: ReaderPageWidgetInsets,
         visibility: ReaderPageInfoVisibility, allowsDoubleColumn: Bool, fontSize: CGFloat,
         isScroll: Bool = false) {
        let safe = bounds.inset(by: safeAreaInsets)
        // Narrow windows retain a usable canvas even with a wide-screen preset.
        // 大字号（最高 52）加大边距时，正文列至少容纳 3 个字，避免一行放不下一个字导致分页空转。
        let minimumBodyWidth = max(60, fontSize * 3)
        let horizontal = min(max(horizontalPadding, 0), max(0, (safe.width - minimumBodyWidth) / 2))
        let titleTop = Self.resolvedTitleTop(widgetInsets.titleTop, safeAreaTop: safeAreaInsets.top)
        let footerBottom = Self.resolvedFooterBottom(widgetInsets.bottom, safeAreaBottom: safeAreaInsets.bottom)

        // Guard extreme horizontal widget margins so header/footer rects retain a usable width
        // even on narrow screens when a user enters large left/right widget offsets.
        let minSafeLeft: CGFloat = safeAreaInsets.left > 0 ? safeAreaInsets.left + 8 : 0
        let minSafeRight: CGFloat = safeAreaInsets.right > 0 ? safeAreaInsets.right + 8 : 0
        let safeSpanWidth = max(0, bounds.width - minSafeLeft - minSafeRight)
        let minimumWidgetWidth = min(safeSpanWidth, max(80, min(120, safeSpanWidth * 0.5)))
        let maxFooterExtraHorizontal = max(0, safeSpanWidth - minimumWidgetWidth)

        let rawWidgetLeft = widgetInsets.left.isFinite ? max(widgetInsets.left, minSafeLeft) : minSafeLeft
        let rawWidgetRight = widgetInsets.right.isFinite ? max(widgetInsets.right, minSafeRight) : minSafeRight
        let requestedExtraLeft = max(0, rawWidgetLeft - minSafeLeft)
        let requestedExtraRight = max(0, rawWidgetRight - minSafeRight)
        let requestedExtraSum = requestedExtraLeft + requestedExtraRight
        let footerHorizontalScale: CGFloat = requestedExtraSum > maxFooterExtraHorizontal && requestedExtraSum > 0
            ? (maxFooterExtraHorizontal / requestedExtraSum)
            : 1
        let widgetLeft = minSafeLeft + requestedExtraLeft * footerHorizontalScale
        let widgetRight = minSafeRight + requestedExtraRight * footerHorizontalScale
        let footerWidth = max(0, bounds.width - widgetLeft - widgetRight)

        let rawTitleLeft = widgetInsets.titleLeft.isFinite ? max(widgetInsets.titleLeft, minSafeLeft) : minSafeLeft
        let maxTitleExtraLeft = max(0, safeSpanWidth - minimumWidgetWidth - (widgetRight - minSafeRight))
        let titleLeft = minSafeLeft + min(max(0, rawTitleLeft - minSafeLeft), maxTitleExtraLeft)
        let titleWidth = max(0, bounds.width - titleLeft - widgetRight)

        let dynamicFooterHeight = Self.resolvedFooterHeight(for: visibility, availableWidth: footerWidth)
        title = CGRect(x: bounds.minX + titleLeft, y: bounds.minY + titleTop,
                       width: titleWidth, height: visibility.headerStyle.height)
        footer = CGRect(x: bounds.minX + widgetLeft, y: bounds.maxY - footerBottom - dynamicFooterHeight,
                        width: footerWidth, height: dynamicFooterHeight)
        // Margins are extra body whitespace after protecting the safe area and
        // visible widgets. Taking max(margin, protectedInset) made ordinary
        // values inert on notched devices until they exceeded the whole inset.
        let protected = Self.protectedInsets(safeAreaInsets: safeAreaInsets, widgetInsets: widgetInsets,
                                             visibility: visibility, isScroll: isScroll,
                                             availableFooterWidth: footerWidth)
        let protectedTop = protected.top
        let protectedBottom = protected.bottom
        let requestedTop = max(0, topMargin)
        let requestedBottom = max(0, bottomMargin)
        let requestedTotal = requestedTop + requestedBottom
        // Extreme margins in a short landscape/split window must not erase the
        // text canvas. Keep widget protection and scale the optional space.
        let available = max(0, bounds.height - protectedTop - protectedBottom - max(40, fontSize * 2))
        let marginScale = requestedTotal > 0 ? min(1, available / requestedTotal) : 1
        var top = protectedTop + requestedTop * marginScale
        var bottom = protectedBottom + requestedBottom * marginScale
        // Clamp both distances within the bounds; never grow the canvas past it.
        top = min(top, max(0, bounds.height))
        bottom = min(bottom, max(0, bounds.height - top))
        body = CGRect(x: safe.minX + horizontal, y: bounds.minY + top,
                      width: max(0, safe.width - horizontal * 2), height: max(0, bounds.height - top - bottom))
        // A user-enabled wide layout applies to the current window, regardless of idiom/orientation.
        let minimumColumnWidth = max(280, fontSize * 14)
        isDoubleColumn = !isScroll && allowsDoubleColumn && body.width >= minimumColumnWidth * 2 + Self.columnSpacing
    }

    /// Resolve against the view's own window, including full-bleed SwiftUI hosts.
    @MainActor static func safeAreaInsets(in view: UIView) -> UIEdgeInsets {
        let physical = windowSafeAreaInsets(in: view)
        return UIEdgeInsets(top: max(view.safeAreaInsets.top, physical.top),
                            left: max(view.safeAreaInsets.left, physical.left),
                            bottom: max(view.safeAreaInsets.bottom, physical.bottom),
                            right: max(view.safeAreaInsets.right, physical.right))
    }

    /// Full-bleed reader content protects the window's cutout/home indicator,
    /// independently of the navigation host's temporary bar compensation.
    @MainActor static func windowSafeAreaInsets(in view: UIView) -> UIEdgeInsets {
        guard let window = view.window else { return view.safeAreaInsets }
        if view.bounds.width > 0, view.bounds.height > 0,
           abs(view.bounds.width - window.bounds.width) <= 1,
           abs(view.bounds.height - window.bounds.height) <= 1 {
            return window.safeAreaInsets
        }
        let safe = view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window).intersection(view.bounds)
        guard !safe.isNull else { return view.safeAreaInsets }
        return UIEdgeInsets(top: max(0, safe.minY - view.bounds.minY),
                            left: max(0, safe.minX - view.bounds.minX),
                            bottom: max(0, view.bounds.maxY - safe.maxY),
                            right: max(0, view.bounds.maxX - safe.maxX))
    }
}

/// Read geometry at the reader boundary, before its full-bleed content expands.
struct ReaderSafeAreaObserver: ViewModifier {
    @Binding var insets: EdgeInsets
    @Binding var hasMeasured: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    func body(content: Content) -> some View {
        content.background(GeometryReader { geometry in
            Color.clear
                .onAppear { update(geometry.safeAreaInsets) }
                .onChangeCompat(of: geometry.safeAreaInsets, perform: update)
                .onChangeCompat(of: scenePhase) { if $0 == .active { update(geometry.safeAreaInsets) } }
        })
    }

    private func update(_ proposed: EdgeInsets) {
        // System panels temporarily change geometry while the scene is inactive.
        // Reconcile the latest value on activation, including a legitimate zero.
        guard scenePhase == .active else { return }
        if !hasMeasured { hasMeasured = true }
        if let changed = ReaderSafeAreaInsetsPolicy.changedValue(from: insets, to: proposed, displayScale: displayScale) {
            insets = changed
        }
    }
}

extension View {
    @ViewBuilder
    func readerSafeAreaObservation(insets: Binding<EdgeInsets>, hasMeasured: Binding<Bool>, stabilizesChanges: Bool) -> some View {
        if stabilizesChanges {
            modifier(ReaderStabilizedSafeAreaObserver(insets: insets, hasMeasured: hasMeasured))
        } else {
            modifier(ReaderSafeAreaObserver(insets: insets, hasMeasured: hasMeasured))
        }
    }
}

private struct ReaderStabilizedSafeAreaObserver: ViewModifier {
    @Binding var insets: EdgeInsets
    @Binding var hasMeasured: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content.background(GeometryReader { geometry in
            Color.clear
                .onAppear { update(geometry.safeAreaInsets) }
                .onChangeCompat(of: geometry.safeAreaInsets, perform: update)
                .onChangeCompat(of: scenePhase) { if $0 == .active { update(geometry.safeAreaInsets) } }
        })
    }

    private func update(_ proposed: EdgeInsets) {
        // System panels temporarily change geometry while the scene is inactive.
        // Reconcile the latest value on activation, including a legitimate zero.
        guard scenePhase == .active else { return }
        if !hasMeasured { hasMeasured = true }
        guard let changed = ReaderSafeAreaInsetsPolicy.changedValue(
            from: insets, to: proposed, displayScale: displayScale
        ) else { return }
        insets = changed
    }
}

enum ReaderSafeAreaInsetsPolicy {
    static func changedValue(from current: EdgeInsets, to proposed: EdgeInsets, displayScale: CGFloat) -> EdgeInsets? {
        guard normalized(current, displayScale: displayScale) != normalized(proposed, displayScale: displayScale) else {
            return nil
        }
        // Preserve measured precision for the native renderer (including page curl).
        // Pixel alignment is only the equality policy, not a geometry transform.
        return proposed
    }

    /// Layout can report tiny negative or positive residues around zero. Feeding
    /// those back into layout can oscillate forever; safe areas use physical pixels.
    static func normalized(_ insets: EdgeInsets, displayScale: CGFloat) -> EdgeInsets {
        let scale = max(displayScale, 1)
        func pixelAligned(_ value: CGFloat) -> CGFloat {
            (max(value, 0) * scale).rounded() / scale
        }
        return EdgeInsets(top: pixelAligned(insets.top), leading: pixelAligned(insets.leading),
                          bottom: pixelAligned(insets.bottom), trailing: pixelAligned(insets.trailing))
    }
}
