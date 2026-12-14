//
//  ReaderPageInfo.swift
//  mtsk
//
//  页内信息（章节标题 / 章节页进度 / 全书百分比 / 时间 / 电池 / 电量）的唯一可见性契约。
//
//  背景：这套开关此前只接到 SwiftUI 外层的 compactStatusOverlay，UIKit 阅读内核
//  （MTSKReadPageViewController）自己又无条件画了一套标题/时间/电池/页数/百分比，
//  于是分页模式下两套页内信息同时渲染。这里把可见性收敛成一份配置，由 SwiftUI
//  表层一路传到阅读内核，两个渲染层共用同一份真相。
//

import Foundation
import UIKit

/// 页眉字号与字重独立于章首大标题；共享给布局和实际绘制。
public struct ReaderPageHeaderStyle: Equatable, Hashable, Codable, Sendable {
    public static let fontSizeRange: ClosedRange<Double> = 10...24
    public static let fontWeightRange: ClosedRange<Double> = -3...5
    public let fontSize: Double
    public let fontWeight: Double

    public init(fontSize: Double = 12, fontWeight: Double = 0) {
        self.fontSize = fontSize.isFinite ? min(max(fontSize, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound) : 12
        self.fontWeight = fontWeight.isFinite ? min(max(fontWeight, Self.fontWeightRange.lowerBound), Self.fontWeightRange.upperBound) : 0
    }

    private enum CodingKeys: String, CodingKey {
        case fontSize
        case fontWeight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 12
        let rawWeight = try container.decodeIfPresent(Double.self, forKey: .fontWeight) ?? 0
        self.init(fontSize: rawSize, fontWeight: rawWeight)
    }

    public var font: UIFont {
        .systemFont(ofSize: fontSize, weight: ReaderFontWeightResolver.uiFontWeight(for: fontWeight))
    }

    var height: CGFloat { max(ReaderPageLayout.titleHeight, ceil(font.lineHeight)) }
}

/// 页脚字号与字重独立于正文和页眉；共享给分页、滚动、预览与正文保护区。
public struct ReaderPageFooterStyle: Equatable, Hashable, Codable, Sendable {
    public static let fontSizeRange: ClosedRange<Double> = 10...24
    public static let fontWeightRange: ClosedRange<Double> = -3...5
    public static let defaultFontSize: Double = 11
    public static let defaultFontWeight: Double = 0
    public static let baselineBatterySize = CGSize(width: 20, height: 9)
    public static let baselineBatteryNubSize = CGSize(width: 1.5, height: 4.2)

    public let fontSize: Double
    public let fontWeight: Double

    public init(fontSize: Double = 11, fontWeight: Double = 0) {
        self.fontSize = fontSize.isFinite
            ? min(max(fontSize, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
            : Self.defaultFontSize
        self.fontWeight = fontWeight.isFinite
            ? min(max(fontWeight, Self.fontWeightRange.lowerBound), Self.fontWeightRange.upperBound)
            : Self.defaultFontWeight
    }

    private enum CodingKeys: String, CodingKey {
        case fontSize
        case fontWeight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? Self.defaultFontSize
        let rawWeight = try container.decodeIfPresent(Double.self, forKey: .fontWeight) ?? Self.defaultFontWeight
        self.init(fontSize: rawSize, fontWeight: rawWeight)
    }

    public var font: UIFont {
        .systemFont(ofSize: fontSize, weight: ReaderFontWeightResolver.uiFontWeight(for: fontWeight))
    }

    public func font(scaledBy factor: CGFloat) -> UIFont {
        let clampedScale = factor.isFinite ? max(0, min(1, factor)) : 1
        let resolvedSize = max(9, CGFloat(fontSize) * clampedScale)
        return .systemFont(ofSize: resolvedSize, weight: ReaderFontWeightResolver.uiFontWeight(for: fontWeight))
    }

    public var singleLineHeight: CGFloat {
        max(18, ceil(font.lineHeight) + 4)
    }

    public static func batteryScale(forFontSize size: CGFloat) -> CGFloat {
        guard size.isFinite, size > 0 else { return 1 }
        return max(0.82, size / CGFloat(defaultFontSize))
    }

    public static func batterySize(forFontSize size: CGFloat) -> CGSize {
        let scale = batteryScale(forFontSize: size)
        return CGSize(
            width: baselineBatterySize.width * scale,
            height: baselineBatterySize.height * scale
        )
    }

    public static func batteryNubSize(forFontSize size: CGFloat) -> CGSize {
        let scale = batteryScale(forFontSize: size)
        return CGSize(
            width: baselineBatteryNubSize.width * scale,
            height: baselineBatteryNubSize.height * scale
        )
    }

    public var batteryScale: CGFloat {
        Self.batteryScale(forFontSize: CGFloat(fontSize))
    }

    public var batterySize: CGSize {
        Self.batterySize(forFontSize: CGFloat(fontSize))
    }

    public var batteryNubSize: CGSize {
        Self.batteryNubSize(forFontSize: CGFloat(fontSize))
    }
}

/// 页脚自适应排版结果。
/// 分页、滚动、预览和正文保护区共用同一套排布规则：
/// 1. 单行标准间距（项间距 6pt，左右最小间隔 12pt，原字号）
/// 2. 单行压缩间距（项间距 3pt，左右最小间隔 6pt，原字号）
/// 3. 单行略微缩放字号（最低 0.85 且不低于 9pt）+ 压缩间距
/// 4. 左右同时存在且仍放不下时分两行（首行左侧左对齐、次行右侧右对齐），并重新计算总高度。
public struct ReaderPageFooterLayoutMetrics: Equatable, Sendable {
    public static let standardItemSpacing: CGFloat = 6
    public static let compressedItemSpacing: CGFloat = 3
    public static let standardGroupGap: CGFloat = 12
    public static let compressedGroupGap: CGFloat = 6
    public static let minimumFontScale: CGFloat = 0.85
    public static let minimumFontSize: CGFloat = 9
    public static let twoRowSpacing: CGFloat = 2

    public let lineCount: Int
    public let rowHeight: CGFloat
    public let rowSpacing: CGFloat
    public let totalHeight: CGFloat
    public let itemSpacing: CGFloat
    public let minGroupGap: CGFloat
    public let fontScale: CGFloat
    public let leadingFontScale: CGFloat
    public let trailingFontScale: CGFloat
    public let resolvedFontSize: CGFloat
    public let leadingFontSize: CGFloat
    public let trailingFontSize: CGFloat
    public let batterySize: CGSize
    public let batteryScale: CGFloat
    public let timeWidth: CGFloat
    public let batteryLevelWidth: CGFloat
    public let progressWidth: CGFloat
    public let leadingWidth: CGFloat
    public let trailingWidth: CGFloat
    public let hasLeading: Bool
    public let hasTrailing: Bool
    public let style: ReaderPageFooterStyle

    public var resolvedFont: UIFont {
        .systemFont(ofSize: resolvedFontSize, weight: ReaderFontWeightResolver.uiFontWeight(for: style.fontWeight))
    }

    public var leadingFont: UIFont {
        .systemFont(ofSize: leadingFontSize, weight: ReaderFontWeightResolver.uiFontWeight(for: style.fontWeight))
    }

    public var trailingFont: UIFont {
        .systemFont(ofSize: trailingFontSize, weight: ReaderFontWeightResolver.uiFontWeight(for: style.fontWeight))
    }

    public static func empty(style: ReaderPageFooterStyle = ReaderPageFooterStyle()) -> ReaderPageFooterLayoutMetrics {
        ReaderPageFooterLayoutMetrics(
            lineCount: 0,
            rowHeight: 0,
            rowSpacing: 0,
            totalHeight: 0,
            itemSpacing: 0,
            minGroupGap: 0,
            fontScale: 1,
            leadingFontScale: 1,
            trailingFontScale: 1,
            resolvedFontSize: CGFloat(style.fontSize),
            leadingFontSize: CGFloat(style.fontSize),
            trailingFontSize: CGFloat(style.fontSize),
            batterySize: .zero,
            batteryScale: style.batteryScale,
            timeWidth: 0,
            batteryLevelWidth: 0,
            progressWidth: 0,
            leadingWidth: 0,
            trailingWidth: 0,
            hasLeading: false,
            hasTrailing: false,
            style: style
        )
    }

    public static func solve(
        availableWidth: CGFloat,
        timeText: String?,
        showsBattery: Bool,
        batteryLevelText: String?,
        progressText: String?,
        style: ReaderPageFooterStyle,
        maximumHeight: CGFloat? = nil
    ) -> ReaderPageFooterLayoutMetrics {
        let time = (timeText?.isEmpty == false) ? timeText : nil
        let batteryText = (batteryLevelText?.isEmpty == false) ? batteryLevelText : nil
        let progress = (progressText?.isEmpty == false) ? progressText : nil
        let hasLeading = (time != nil) || showsBattery || (batteryText != nil)
        let hasTrailing = (progress != nil)

        guard hasLeading || hasTrailing else {
            return .empty(style: style)
        }

        let maxHeightLimit: CGFloat?
        if let rawMaxHeight = maximumHeight, rawMaxHeight.isFinite {
            guard rawMaxHeight > 0 else {
                return .empty(style: style)
            }
            maxHeightLimit = rawMaxHeight
        } else {
            maxHeightLimit = nil
        }

        let safeWidth = availableWidth.isFinite ? max(0, availableWidth) : CGFloat.greatestFiniteMagnitude
        let baseFontSize = CGFloat(style.fontSize)
        let weight = ReaderFontWeightResolver.uiFontWeight(for: style.fontWeight)
        let singleRowMinScale = min(1, max(minimumFontScale, minimumFontSize / max(baseFontSize, 1)))
        let hardMinScale = min(1, minimumFontSize / max(baseFontSize, 1))
        let minimumTwoRowHeight: CGFloat = 18 * 2 + twoRowSpacing

        func measureText(_ string: String?, fontSize: CGFloat) -> CGFloat {
            guard let string, !string.isEmpty else { return 0 }
            let font = UIFont.systemFont(ofSize: fontSize, weight: weight)
            return ceil((string as NSString).size(withAttributes: [.font: font]).width)
        }

        func naturalRowHeight(forFontSize fontSize: CGFloat) -> CGFloat {
            let font = UIFont.systemFont(ofSize: fontSize, weight: weight)
            return max(18, ceil(font.lineHeight) + 4)
        }

        func clampedFontSize(from preferredSize: CGFloat, maxRowHeight: CGFloat?) -> CGFloat {
            guard let maxRowHeight else { return preferredSize }
            func fits(_ size: CGFloat) -> Bool {
                let font = UIFont.systemFont(ofSize: size, weight: weight)
                let needed = maxRowHeight >= 18 ? max(18, ceil(font.lineHeight) + 4) : ceil(font.lineHeight)
                return needed <= maxRowHeight
            }
            if fits(preferredSize) { return preferredSize }
            if !fits(minimumFontSize) { return minimumFontSize }
            var lo = minimumFontSize
            var hi = preferredSize
            for _ in 0..<8 {
                let mid = (lo + hi) * 0.5
                if fits(mid) { lo = mid } else { hi = mid }
            }
            return floor(lo * 2) / 2
        }

        func measureLeading(
            fontSize: CGFloat,
            itemSpacing: CGFloat,
            maxRowHeight: CGFloat? = nil
        ) -> (timeW: CGFloat, batterySize: CGSize, batteryScale: CGFloat, batteryTextW: CGFloat, totalW: CGFloat) {
            let timeW = measureText(time, fontSize: fontSize)
            var bScale = ReaderPageFooterStyle.batteryScale(forFontSize: fontSize)
            var bSize = showsBattery ? ReaderPageFooterStyle.batterySize(forFontSize: fontSize) : .zero
            if showsBattery, let maxRowHeight, maxRowHeight > 0, bSize.height > maxRowHeight, bSize.height > 0 {
                let ratio = maxRowHeight / bSize.height
                bScale *= ratio
                bSize = CGSize(width: bSize.width * ratio, height: maxRowHeight)
            }
            let batteryTextW = measureText(batteryText, fontSize: fontSize)
            var count = 0
            var width: CGFloat = 0
            if time != nil { width += timeW; count += 1 }
            if showsBattery { width += bSize.width; count += 1 }
            if batteryText != nil { width += batteryTextW; count += 1 }
            if count > 1 {
                width += itemSpacing * CGFloat(count - 1)
            }
            return (timeW, bSize, bScale, batteryTextW, width)
        }

        func singleRowMetrics(scale: CGFloat, itemSpacing: CGFloat, minGroupGap: CGFloat) -> (metrics: ReaderPageFooterLayoutMetrics, requiredWidth: CGFloat) {
            let rawFontSize = max(minimumFontSize, baseFontSize * scale)
            let fontSize = clampedFontSize(from: rawFontSize, maxRowHeight: maxHeightLimit)
            let resolvedScale = baseFontSize > 0 ? min(1, fontSize / baseFontSize) : scale
            let rawRowHeight = naturalRowHeight(forFontSize: fontSize)
            let rowHeight = maxHeightLimit.map { min(rawRowHeight, $0) } ?? rawRowHeight
            let leading = measureLeading(fontSize: fontSize, itemSpacing: itemSpacing, maxRowHeight: rowHeight)
            let trailingW = measureText(progress, fontSize: fontSize)
            let requiredWidth: CGFloat
            if hasLeading && hasTrailing {
                requiredWidth = leading.totalW + minGroupGap + trailingW
            } else {
                requiredWidth = leading.totalW + trailingW
            }
            let metrics = ReaderPageFooterLayoutMetrics(
                lineCount: 1,
                rowHeight: rowHeight,
                rowSpacing: 0,
                totalHeight: rowHeight,
                itemSpacing: itemSpacing,
                minGroupGap: minGroupGap,
                fontScale: resolvedScale,
                leadingFontScale: resolvedScale,
                trailingFontScale: resolvedScale,
                resolvedFontSize: fontSize,
                leadingFontSize: fontSize,
                trailingFontSize: fontSize,
                batterySize: leading.batterySize,
                batteryScale: leading.batteryScale,
                timeWidth: leading.timeW,
                batteryLevelWidth: leading.batteryTextW,
                progressWidth: trailingW,
                leadingWidth: leading.totalW,
                trailingWidth: trailingW,
                hasLeading: hasLeading,
                hasTrailing: hasTrailing,
                style: style
            )
            return (metrics, requiredWidth)
        }

        // Priority 1: Single row, standard spacing, full font size.
        let p1 = singleRowMetrics(scale: 1, itemSpacing: standardItemSpacing, minGroupGap: standardGroupGap)
        if p1.requiredWidth <= safeWidth {
            return p1.metrics
        }

        // Priority 2: Single row, compressed spacing, full font size.
        let p2 = singleRowMetrics(scale: 1, itemSpacing: compressedItemSpacing, minGroupGap: compressedGroupGap)
        if p2.requiredWidth <= safeWidth {
            return p2.metrics
        }

        // Priority 3: Single row, slightly scaled font (down to 0.85, floor 9pt), compressed spacing.
        if singleRowMinScale < 1, p2.requiredWidth > 0 {
            let estimatedScale = min(1, max(singleRowMinScale, (safeWidth / p2.requiredWidth) * 0.98))
            let candidate = singleRowMetrics(scale: estimatedScale, itemSpacing: compressedItemSpacing, minGroupGap: compressedGroupGap)
            if candidate.requiredWidth <= safeWidth {
                return candidate.metrics
            }
            let floored = singleRowMetrics(scale: singleRowMinScale, itemSpacing: compressedItemSpacing, minGroupGap: compressedGroupGap)
            if floored.requiredWidth <= safeWidth {
                return floored.metrics
            }
        }

        // Priority 4: If both leading and trailing exist and still exceed availableWidth, split into 2 rows
        // when maximumHeight permits two rows; otherwise stay on a single height-constrained row so drawn
        // items never clip outside or overlap the body canvas.
        let allowsTwoRows = maxHeightLimit.map { $0 >= minimumTwoRowHeight } ?? true
        if hasLeading && hasTrailing && allowsTwoRows {
            let maxRowHeight = maxHeightLimit.map { max(18, floor(($0 - twoRowSpacing) / 2)) }
            let rowCapFontSize = clampedFontSize(from: baseFontSize, maxRowHeight: maxRowHeight)

            // Solve leading row (row 1, left-aligned)
            var leadingSpacing = standardItemSpacing
            var leadingFontSize = rowCapFontSize
            var leading = measureLeading(fontSize: leadingFontSize, itemSpacing: leadingSpacing, maxRowHeight: maxRowHeight)
            if leading.totalW > safeWidth {
                leadingSpacing = compressedItemSpacing
                leading = measureLeading(fontSize: leadingFontSize, itemSpacing: leadingSpacing, maxRowHeight: maxRowHeight)
            }
            if leading.totalW > safeWidth, hardMinScale < 1, leading.totalW > 0 {
                let candidateScale = min(1, max(hardMinScale, (safeWidth / leading.totalW) * 0.98))
                let candidateSize = min(rowCapFontSize, max(minimumFontSize, baseFontSize * candidateScale))
                let candidateLeading = measureLeading(fontSize: candidateSize, itemSpacing: leadingSpacing, maxRowHeight: maxRowHeight)
                if candidateLeading.totalW <= safeWidth {
                    leadingFontSize = candidateSize
                    leading = candidateLeading
                } else {
                    leadingFontSize = min(rowCapFontSize, max(minimumFontSize, baseFontSize * hardMinScale))
                    leading = measureLeading(fontSize: leadingFontSize, itemSpacing: leadingSpacing, maxRowHeight: maxRowHeight)
                }
            }
            let leadingScale = baseFontSize > 0 ? min(1, leadingFontSize / baseFontSize) : 1

            // Solve trailing row (row 2, right-aligned)
            var trailingFontSize = rowCapFontSize
            var trailingW = measureText(progress, fontSize: trailingFontSize)
            if trailingW > safeWidth, hardMinScale < 1, trailingW > 0 {
                let candidateScale = min(1, max(hardMinScale, (safeWidth / trailingW) * 0.98))
                let candidateSize = min(rowCapFontSize, max(minimumFontSize, baseFontSize * candidateScale))
                let candidateTrailing = measureText(progress, fontSize: candidateSize)
                if candidateTrailing <= safeWidth {
                    trailingFontSize = candidateSize
                    trailingW = candidateTrailing
                } else {
                    trailingFontSize = min(rowCapFontSize, max(minimumFontSize, baseFontSize * hardMinScale))
                    trailingW = measureText(progress, fontSize: trailingFontSize)
                }
            }
            let trailingScale = baseFontSize > 0 ? min(1, trailingFontSize / baseFontSize) : 1

            let leadingFont = UIFont.systemFont(ofSize: leadingFontSize, weight: weight)
            let trailingFont = UIFont.systemFont(ofSize: trailingFontSize, weight: weight)
            let rawRowHeight = max(18, ceil(max(leadingFont.lineHeight, trailingFont.lineHeight)) + 4)
            let rowHeight = maxRowHeight.map { min(rawRowHeight, $0) } ?? rawRowHeight
            let rowSpacing = twoRowSpacing
            let rawTotalHeight = rowHeight * 2 + rowSpacing
            let totalHeight = maxHeightLimit.map { min(rawTotalHeight, $0) } ?? rawTotalHeight

            return ReaderPageFooterLayoutMetrics(
                lineCount: 2,
                rowHeight: rowHeight,
                rowSpacing: rowSpacing,
                totalHeight: totalHeight,
                itemSpacing: leadingSpacing,
                minGroupGap: 0,
                fontScale: min(leadingScale, trailingScale),
                leadingFontScale: leadingScale,
                trailingFontScale: trailingScale,
                resolvedFontSize: min(leadingFontSize, trailingFontSize),
                leadingFontSize: leadingFontSize,
                trailingFontSize: trailingFontSize,
                batterySize: leading.batterySize,
                batteryScale: leading.batteryScale,
                timeWidth: leading.timeW,
                batteryLevelWidth: leading.batteryTextW,
                progressWidth: trailingW,
                leadingWidth: leading.totalW,
                trailingWidth: trailingW,
                hasLeading: true,
                hasTrailing: true,
                style: style
            )
        }

        // Only one side exists or maximumHeight disallows 2 rows: stay single row at hardMinScale (floor 9pt).
        let clamped = singleRowMetrics(scale: hardMinScale, itemSpacing: compressedItemSpacing, minGroupGap: compressedGroupGap)
        return clamped.metrics
    }

    /// 保守样本求解：用于正文保护区与视口预留高度，覆盖 12 小时制 AM/PM 时钟、100% 电量与四位页码，
    /// 确保窄屏+大字号+全开时提前留出充足行高，且不会因样本缩字而低于短文案的实际行高；页脚全关时返回 0。
    public static func conservativeSample(
        for visibility: ReaderPageInfoVisibility,
        availableWidth: CGFloat,
        snapshot: ReaderPageInfoSnapshot? = nil,
        sampleProgressText: String? = nil
    ) -> ReaderPageFooterLayoutMetrics {
        guard visibility.showsFooter else {
            return .empty(style: visibility.footerStyle)
        }
        let timeText: String?
        if visibility.showTime {
            if let clock = snapshot?.clockText, !clock.isEmpty {
                timeText = clock
            } else {
                timeText = "12:59 PM"
            }
        } else {
            timeText = nil
        }

        let batteryKnown = snapshot == nil || snapshot?.batteryLevel != nil
        let showsBattery = visibility.showBattery && batteryKnown
        let batteryLevelText: String?
        if visibility.showBatteryLevel, batteryKnown {
            if let level = snapshot?.batteryLevel {
                batteryLevelText = ReaderPageInfoText.batteryLevel(level)
            } else {
                batteryLevelText = "100%"
            }
        } else {
            batteryLevelText = nil
        }

        let progressText: String?
        if let sampleProgressText {
            progressText = sampleProgressText.isEmpty ? nil : sampleProgressText
        } else {
            let formatted = ReaderPageInfoText.progress(
                chapterPageText: "9999/9999",
                bookProgressText: "99.9%",
                visibility: visibility
            )
            progressText = formatted.isEmpty ? nil : formatted
        }

        let solved = solve(
            availableWidth: availableWidth,
            timeText: timeText,
            showsBattery: showsBattery,
            batteryLevelText: batteryLevelText,
            progressText: progressText,
            style: visibility.footerStyle
        )
        guard solved.lineCount > 0 else { return solved }

        // Reserve at least full unscaled singleLineHeight per row so a shorter real string
        // (which doesn't scale down) never exceeds the reserved footer height.
        let reservedRowHeight = max(solved.rowHeight, visibility.footerStyle.singleLineHeight)
        let reservedTotalHeight = solved.lineCount == 2
            ? reservedRowHeight * 2 + solved.rowSpacing
            : reservedRowHeight
        guard abs(reservedRowHeight - solved.rowHeight) > 0.01
            || abs(reservedTotalHeight - solved.totalHeight) > 0.01 else {
            return solved
        }

        return ReaderPageFooterLayoutMetrics(
            lineCount: solved.lineCount,
            rowHeight: reservedRowHeight,
            rowSpacing: solved.rowSpacing,
            totalHeight: reservedTotalHeight,
            itemSpacing: solved.itemSpacing,
            minGroupGap: solved.minGroupGap,
            fontScale: solved.fontScale,
            leadingFontScale: solved.leadingFontScale,
            trailingFontScale: solved.trailingFontScale,
            resolvedFontSize: solved.resolvedFontSize,
            leadingFontSize: solved.leadingFontSize,
            trailingFontSize: solved.trailingFontSize,
            batterySize: solved.batterySize,
            batteryScale: solved.batteryScale,
            timeWidth: solved.timeWidth,
            batteryLevelWidth: solved.batteryLevelWidth,
            progressWidth: solved.progressWidth,
            leadingWidth: solved.leadingWidth,
            trailingWidth: solved.trailingWidth,
            hasLeading: solved.hasLeading,
            hasTrailing: solved.hasTrailing,
            style: solved.style
        )
    }
}

/// 页内信息可见性。六个开关与「设置 → 页内信息」一一对应。
public struct ReaderPageInfoVisibility: Equatable, Hashable, Sendable {
    public var showChapterTitle: Bool
    public var showChapterProgress: Bool
    public var showBookProgress: Bool
    public var showTime: Bool
    public var showBattery: Bool
    public var showBatteryLevel: Bool
    public var headerStyle: ReaderPageHeaderStyle
    public var footerStyle: ReaderPageFooterStyle

    public init(
        showChapterTitle: Bool = true,
        showChapterProgress: Bool = true,
        showBookProgress: Bool = true,
        showTime: Bool = true,
        showBattery: Bool = true,
        showBatteryLevel: Bool = true,
        headerStyle: ReaderPageHeaderStyle = ReaderPageHeaderStyle(),
        footerStyle: ReaderPageFooterStyle = ReaderPageFooterStyle()
    ) {
        self.showChapterTitle = showChapterTitle
        self.showChapterProgress = showChapterProgress
        self.showBookProgress = showBookProgress
        self.showTime = showTime
        self.showBattery = showBattery
        self.showBatteryLevel = showBatteryLevel
        self.headerStyle = headerStyle
        self.footerStyle = footerStyle
    }

    /// 页脚左侧（时间 / 电池图标 / 电量）是否有任何一项要显示。
    public var showsFooterLeadingItems: Bool {
        showTime || showBattery || showBatteryLevel
    }

    /// 页脚右侧（章节页进度 / 全书百分比）是否有任何一项要显示。
    public var showsFooterProgress: Bool {
        showChapterProgress || showBookProgress
    }

    /// 页脚整体是否有内容。全关时整个 footer 不占位、不渲染。
    public var showsFooter: Bool {
        showsFooterLeadingItems || showsFooterProgress
    }
}

/// 页内挂件的位置契约。
///
/// 五个值与「排版 → 挂件边距」一一对应，非负值为**相对页面边缘的绝对距离**。
/// 纵向负值表示从安全基准向页面边缘移动（页眉上移、页脚下移），不改变旧非负值的位置。
/// 与 `topMargin` / `bottomMargin`（正文留白）是两套独立设置——香色闺阁的
/// `plist_paibanKeyInfo.plist` 把它们列为各自可调的项（下边距/左边距/右边距/
/// 标题左边距/标题上边距）。因此页脚位置不能由 `bottomMargin` 推导：
/// Phone 预设两者恰好接近，iPad 预设（bottomMargin 60 / widgetBottom 16）会差 26pt。
public struct ReaderPageWidgetInsets: Equatable, Hashable, Sendable {
    /// 页脚左边距。
    public var left: CGFloat
    /// 页脚右边距。
    public var right: CGFloat
    /// 页脚底边距；负值从安全基准向下移动。
    public var bottom: CGFloat
    /// 顶部章节标题左边距。
    public var titleLeft: CGFloat
    /// 顶部章节标题上边距；负值从安全基准向上移动。
    public var titleTop: CGFloat

    public init(
        left: CGFloat = 20,
        right: CGFloat = 20,
        bottom: CGFloat = 13,
        titleLeft: CGFloat = 20,
        titleTop: CGFloat = 20
    ) {
        self.left = left
        self.right = right
        self.bottom = bottom
        self.titleLeft = titleLeft
        self.titleTop = titleTop
    }
}

/// Shared dimensions for the chapter title and its separation from the body.
enum ReaderPageLayout {
    static let titleHeight: CGFloat = 16
    static let titleToBodySpacing: CGFloat = 8
}

/// 页内信息里随时间变化的部分：时钟与电量。
///
/// 由 SwiftUI 表层作为唯一来源下发——阅读内核不再自己起 timer，也不再自己读
/// `UIDevice`，否则两套刷新机制会同时存在，且内核拿不到
/// `batteryLevelDidChangeNotification`。
public struct ReaderPageInfoSnapshot: Equatable, Sendable {
    /// 已格式化的时间文案，例："15:53"。
    public var clockText: String
    /// 电量 0...1；`nil` 表示未知（模拟器、或监控尚未生效）。未知时不渲染电池
    /// 图标与百分比——显示一个假的 0% 比不显示更容易误导。
    public var batteryLevel: Float?

    public init(clockText: String, batteryLevel: Float?) {
        self.clockText = clockText
        self.batteryLevel = batteryLevel
    }
}

/// 页内信息的归属层。
///
/// 分页 / 仿真 / 上下平移模式由 UIKit 阅读页负责页内信息——标题与页脚挂在纸张上，
/// 翻页时随纸一起运动；连续滚动模式的固定页眉、页脚由 SwiftUI 外层接管。
/// 两者互斥，避免同一份信息被渲染两遍。
enum ReaderPageInfoOwner {
    /// 连续滚动模式（turnPageType == 3）的固定页眉、页脚由 SwiftUI 接管。
    static func usesSwiftUIStatusOverlay(turnPageType: Int) -> Bool {
        turnPageType == 3
    }

    /// 分页模式（0: 左右平移 / 1: 仿真 / 2: 上下平移）由 UIKit 阅读页负责。
    static func usesUIKitPageChrome(turnPageType: Int) -> Bool {
        !usesSwiftUIStatusOverlay(turnPageType: turnPageType)
    }
}

/// 页内信息文案合成。抽成纯函数以便单测覆盖开关组合。
enum ReaderPageInfoText {
    /// 章节页进度与全书进度之间的分隔符。
    static let separator = " · "

    /// 页脚右侧进度文案。
    ///
    /// 两个开关都关闭时返回空串——这里**不做任何兜底回退**。此前
    /// `progressDisplayText` 在空串时强制回落成 `chapterPageProgressText`，
    /// 导致「显示章节页进度」关掉后页数依然出现。
    static func progress(
        chapterPageText: String,
        bookProgressText: String,
        visibility: ReaderPageInfoVisibility
    ) -> String {
        var parts: [String] = []
        if visibility.showChapterProgress, !chapterPageText.isEmpty {
            parts.append(chapterPageText)
        }
        if visibility.showBookProgress, !bookProgressText.isEmpty {
            parts.append(bookProgressText)
        }
        return parts.joined(separator: separator)
    }

    /// 章节页进度文案，例："6/32"。
    static func chapterPage(pageIndex: Int, totalPages: Int) -> String {
        "\(max(pageIndex + 1, 1))/\(max(totalPages, 1))"
    }

    /// 电量文案，例："86%"。
    static func batteryLevel(_ level: Float) -> String {
        "\(Int(max(0, min(1, level)) * 100))%"
    }

    /// 全书百分比文案，例："83.7%"。
    ///
    /// 只按「这一页自己」的坐标算：所在章节 + 章内页序 + 本章总页数 + 全书章节数。
    /// 不能改成传一个「当前页格式化好的字符串」——阅读容器会为转场预加载目标页，
    /// 那串值还停留在源页，于是正在翻出来的那一页上「7/32」配的是上一页的百分比
    /// （跨章翻页时差异尤其明显）。按各自的 page model 计算，预加载页与相邻章页
    /// 天然正确。
    static func bookProgress(
        chapterIndex: Int,
        pageIndex: Int,
        totalPages: Int,
        chapterCount: Int
    ) -> String {
        let completedChapters = Double(max(chapterIndex, 0))
        let currentChapterRatio = Double(max(pageIndex + 1, 1)) / Double(max(totalPages, 1))
        let ratio = (completedChapters + currentChapterRatio) / Double(max(chapterCount, 1))
        return ratio.formatted(.percent.precision(.fractionLength(1)))
    }

    /// 时间文案，例："15:53"。与 SwiftUI 外层状态栏保持同一格式。
    ///
    /// 格式固定、只在主线程使用，因此复用同一个 formatter——它现在会被 SwiftUI
    /// 每次 body 求值读到（构造下发快照），不适合每次现建一个。
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func clock(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }
}
