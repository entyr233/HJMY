import SwiftUI
import UIKit

enum ShelfPreviewSample: String, CaseIterable, Identifiable {
    case regular, longTitle, pdf, missing
    var id: String { rawValue }

    var title: String {
        switch self {
        case .regular: return String(localized: "普通书籍")
        case .longTitle: return String(localized: "长书名与长章节")
        case .pdf: return String(localized: "本地 PDF")
        case .missing: return String(localized: "信息不全")
        }
    }

    var values: ShelfCustomRowValues {
        switch self {
        case .regular:
            return ShelfCustomRowValues(title: "长宁夜雨", author: "沈知微", readingPosition: "第 18 章 旧伞",
                                        percentage: 0.3642, latestChapter: "第 48 章 渡口", unreadCount: 30,
                                        updateStatus: String(localized: "更新开启"), bookType: String(localized: "文本"))
        case .longTitle:
            return ShelfCustomRowValues(title: "长宁夜雨之南城旧事与一封漂洋过海的家书", author: "檐下听雨的旅人",
                                        readingPosition: "第 109 章 从旧渡口一路向北，直到灯火阑珊处",
                                        percentage: 0.8721, latestChapter: "第 125 章 一场迟到了十年的重逢与久别后的第一场雨",
                                        unreadCount: 16, updateStatus: String(localized: "停更"), bookType: String(localized: "漫画"))
        case .pdf:
            return ShelfCustomRowValues(title: "江南园林图录", readingPosition: "第 126 页", percentage: 0.625, bookType: "PDF")
        case .missing:
            return ShelfCustomRowValues(title: "山间来信")
        }
    }
}

struct ShelfLayoutPreview: View {
    let width: CGFloat
    let presentation: ShelfRowPresentation
    let sample: ShelfPreviewSample
    var selected: ShelfCustomField?
    var select: ((ShelfCustomField) -> Void)?

    static var backgroundColor: Color { ShelfCustomizationTheme.page }

    var body: some View {
        ShelfCustomListRow(presentation: presentation, highlightedField: selected, selectField: select) {
            ShelfPreviewCover(title: String(sample.values.title.prefix(4)))
        }
        .frame(width: ShelfCustomRowMetrics.columnWidth(width))
        .frame(maxWidth: .infinity)
        .background(Self.backgroundColor)
    }
}

/// 书封模式预览：按当前皮肤的真实网格（列数 = 每行书籍量 1…5、列宽、间距、封面比例）展示示例卡片。
struct ShelfCoverLayoutPreview: View {
    let viewportWidth: CGFloat
    let configuration: BookshelfRowCustomizationConfiguration
    let samples: [ShelfPreviewSample]
    var selected: ShelfCustomField?
    var select: ((ShelfCustomField) -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    static var backgroundColor: Color { ShelfCustomizationTheme.page }

    var body: some View {
        let appearance = ShelfCoverAppearanceKind.active
        let layout = BookshelfCoverGridLayout.resolve(
            viewportWidth: viewportWidth, appearance: appearance,
            isAccessibilitySize: typeSize.isAccessibilitySize, booksPerRow: configuration.booksPerRow
        )
        let referenceWidth = BookshelfCoverGridLayout.resolve(
            viewportWidth: viewportWidth, appearance: appearance,
            isAccessibilitySize: typeSize.isAccessibilitySize, booksPerRow: 3
        ).itemWidth
        let columns = Array(
            repeating: GridItem(.fixed(layout.itemWidth), spacing: layout.columnSpacing, alignment: .top),
            count: layout.columnCount
        )
        LazyVGrid(columns: columns, alignment: .center, spacing: layout.rowSpacing) {
            ForEach(Array(samples.enumerated()), id: \.offset) { index, sample in
                let presentation = ShelfCoverTextMetrics.presentation(
                    itemWidth: layout.itemWidth, referenceWidth: referenceWidth, size: typeSize,
                    configuration: configuration, values: sample.values
                )
                ShelfCoverPreviewCard(sample: sample, paletteIndex: index, preset: layout.preset,
                                      presentation: presentation, selected: selected, select: select)
            }
        }
        .padding(.horizontal, layout.horizontalInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Self.backgroundColor)
    }
}

/// 字段样式弹层里的单张书封预览。
struct ShelfCoverSinglePreview: View {
    let viewportWidth: CGFloat
    let configuration: BookshelfRowCustomizationConfiguration
    let sample: ShelfPreviewSample
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let appearance = ShelfCoverAppearanceKind.active
        let layout = BookshelfCoverGridLayout.resolve(
            viewportWidth: viewportWidth, appearance: appearance,
            isAccessibilitySize: typeSize.isAccessibilitySize, booksPerRow: configuration.booksPerRow
        )
        let referenceWidth = BookshelfCoverGridLayout.resolve(
            viewportWidth: viewportWidth, appearance: appearance,
            isAccessibilitySize: typeSize.isAccessibilitySize, booksPerRow: 3
        ).itemWidth
        let presentation = ShelfCoverTextMetrics.presentation(
            itemWidth: layout.itemWidth, referenceWidth: referenceWidth, size: typeSize,
            configuration: configuration, values: sample.values
        )
        ShelfCoverPreviewCard(sample: sample, paletteIndex: 1, preset: layout.preset,
                              presentation: presentation, selected: nil, select: nil)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(ShelfCoverLayoutPreview.backgroundColor)
    }
}

struct ShelfCoverPreviewCard: View {
    let sample: ShelfPreviewSample
    let paletteIndex: Int
    let preset: AppBookCoverPreset
    let presentation: ShelfRowPresentation
    var selected: ShelfCustomField?
    var select: ((ShelfCustomField) -> Void)?

    private static let palette: [(Color, Color)] = [
        (Color(red: 0.18, green: 0.43, blue: 0.40), Color(red: 0.07, green: 0.25, blue: 0.24)),
        (Color(red: 0.24, green: 0.35, blue: 0.54), Color(red: 0.12, green: 0.18, blue: 0.31)),
        (Color(red: 0.54, green: 0.35, blue: 0.48), Color(red: 0.29, green: 0.17, blue: 0.27)),
        (Color(red: 0.85, green: 0.59, blue: 0.29), Color(red: 0.60, green: 0.35, blue: 0.15))
    ]

    var body: some View {
        let colors = Self.palette[paletteIndex % Self.palette.count]
        VStack(alignment: .leading, spacing: 6) {
            ShelfPreviewCover(title: String(sample.values.title.prefix(4)),
                              width: preset.width, height: preset.height, radius: preset.cornerRadius,
                              topColor: colors.0, bottomColor: colors.1)
            ShelfRowFieldsView(presentation: presentation, highlightedField: selected, selectField: select,
                               accessibilityPrefix: "bookshelf.customization.cover.preview")
        }
        .frame(width: preset.width, alignment: .leading)
    }
}

private struct ShelfPreviewCover: View {
    let title: String
    var width: CGFloat = ShelfCustomRowMetrics.coverWidth
    var height: CGFloat = ShelfCustomRowMetrics.coverHeight
    var radius: CGFloat = 4
    var topColor = Color(red: 0.04, green: 0.31, blue: 0.28)
    var bottomColor = Color(red: 0.02, green: 0.21, blue: 0.19)

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [topColor, bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Color(red: 0.99, green: 0.92, blue: 0.73).opacity(0.9))
                    .frame(width: w * 0.35, height: w * 0.35)
                    .offset(x: w * 0.52, y: h * 0.16)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.77))
                    p.addLine(to: CGPoint(x: w * 0.37, y: h * 0.57))
                    p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.61))
                    p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.36))
                    p.addLine(to: CGPoint(x: w, y: h * 0.63))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                }.fill(Color(red: 0.24, green: 0.56, blue: 0.48).opacity(0.65))
                Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1).offset(x: w * 0.08)
                Text(title.map { String($0) }.joined(separator: "\n"))
                    .font(.system(size: max(9, min(18, w * 0.155)), weight: .medium, design: .serif))
                    .foregroundStyle(.white)
                    .padding(.leading, w * 0.18)
                    .padding(.top, h * 0.06)
                    .lineLimit(4)
            }
            .frame(width: w, height: h)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct ShelfLayoutThumbnail: View {
    let lines: [ShelfLine]

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2)
                .fill(ShelfCustomizationTheme.text.opacity(0.2))
                .frame(width: 21, height: 30)
            VStack(alignment: .leading, spacing: lines.count > 5 ? 1 : 3) {
                ForEach(lines.indices, id: \.self) { index in
                    thumbnailLine(lines[index])
                        .frame(height: lines.count > 5 ? 1.5 : 3)
                }
            }
            .frame(width: 46, alignment: .leading)
        }
        .accessibilityHidden(true)
    }

    private func thumbnailLine(_ line: ShelfLine) -> some View {
        let fields = line.fields
        let trailing = line.trailing.flatMap { fields.contains($0) ? $0 : nil }
        let widths = widths(for: fields, trailing: trailing)
        return HStack(spacing: 2) {
            ForEach(fields.indices, id: \.self) { offset in
                let field = fields[offset]
                if field == trailing { Spacer(minLength: 1) }
                Capsule()
                    .fill(ShelfCustomizationTheme.text.opacity(field == .title ? 0.88 : 0.4))
                    .frame(width: widths[offset], height: lines.count > 5 ? 1.5 : 3)
            }
        }
    }

    private func widths(for fields: [ShelfCustomField], trailing: ShelfCustomField?) -> [CGFloat] {
        let count = fields.count
        guard count > 0 else { return [] }
        let gaps = CGFloat(max(0, count - 1)) * 2 + (trailing == nil ? 0 : 3)
        let available = max(6, 46 - gaps)
        let weights: [CGFloat] = fields.map { field in
            if field == .title { return 2.1 }
            if field == .percentage || field == .latestChapter { return 1.35 }
            if field == trailing { return 1.1 }
            return 1
        }
        let total = max(1, weights.reduce(0, +))
        return weights.map { max(2, available * $0 / total) }
    }
}

/// 书封样式示意图：上方封面色块，下方横条与封面同宽；横条长度按真实示例文字测量，
/// 位置按真实布局引擎算出的字段对齐（靠左 / 居中 / 靠右）、换行与行距摆放。
struct ShelfCoverLayoutThumbnail: View {
    let configuration: BookshelfRowCustomizationConfiguration
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Bar: Identifiable {
        let id: Int
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat
        let color: UIColor
        let opacity: Double
    }

    var body: some View {
        let appearance = ShelfCoverAppearanceKind.active
        let thumbWidth: CGFloat = 64
        let base = BookshelfCoverGridLayout.resolve(
            viewportWidth: 393, appearance: appearance, isAccessibilitySize: false, booksPerRow: 3
        )
        let presentation = ShelfCoverTextMetrics.presentation(
            itemWidth: base.itemWidth, referenceWidth: base.itemWidth, size: typeSize,
            configuration: configuration, values: ShelfPreviewSample.regular.values
        )
        let scale = thumbWidth / max(1, base.itemWidth)
        let coverHeight = max(1, (base.itemHeight * scale).rounded())
        let textHeight = max(0, presentation.layout.infoHeight * scale)
        let bars = Self.bars(from: presentation, scale: scale)
        VStack(spacing: 3) {
            RoundedRectangle(cornerRadius: max(2, base.cornerRadius * scale), style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.37, green: 0.49, blue: 0.47),
                                              Color(red: 0.20, green: 0.29, blue: 0.28)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: thumbWidth, height: coverHeight)
            ZStack(alignment: .topLeading) {
                ForEach(bars) { bar in
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Color(uiColor: bar.color).opacity(bar.opacity))
                        .frame(width: bar.width, height: bar.height)
                        .offset(x: bar.x, y: bar.y)
                }
            }
            .frame(width: thumbWidth, height: textHeight, alignment: .topLeading)
        }
        .frame(width: thumbWidth)
        .accessibilityHidden(true)
    }

    @MainActor
    private static func bars(from presentation: ShelfRowPresentation, scale: CGFloat) -> [Bar] {
        var result: [Bar] = []
        var nextID = 0
        for block in presentation.layout.blocks {
            let label = presentation.labels[block.id] ?? ShelfRowTextRenderer.attributedText(
                block.text, style: block.style, size: .large
            )
            let singleHeight = max(1, label.size().height)
            let measuredWidth = label.size().width
            let maxLines = block.field.supportsMaxLines ? max(1, min(3, block.style.maxLines)) : 1
            let lineCount = max(1, min(maxLines, Int((block.frame.height / singleHeight).rounded())))
            let lineHeight = max(singleHeight, block.frame.height / CGFloat(lineCount))
            let barHeight = max(1.6, min(3.4, CGFloat(block.style.fontSize) * scale * 0.34))
            for lineIndex in 0..<lineCount {
                let isLast = lineIndex == lineCount - 1
                let width = lineCount == 1 || isLast ? min(block.frame.width, measuredWidth) : block.frame.width
                let x: CGFloat
                switch block.alignment {
                case .left: x = block.frame.minX
                case .center: x = block.frame.minX + (block.frame.width - width) / 2
                case .right: x = block.frame.minX + block.frame.width - width
                }
                let lineTop = block.frame.minY + CGFloat(lineIndex) * lineHeight
                let y = lineTop + (lineHeight - barHeight / scale) / 2
                let strong = block.field == .title || block.style.isBold
                result.append(Bar(
                    id: nextID, x: x * scale, y: y * scale,
                    width: max(4, width * scale), height: barHeight,
                    color: ShelfRowTextRenderer.color(for: block.style),
                    opacity: strong ? 0.9 : 0.55
                ))
                nextID += 1
            }
        }
        return result
    }
}
