//
//  MTSKChapterTitleBlock.swift
//  mtsk
//
//  章节第一页正文顶部的大号标题块。
//
//  分页时第一页要给标题让出高度，页面视图又要按同一高度摆放标题和正文，
//  所以字体与高度只在这里算一次，切页和绘制共用，避免两边对不上。
//

import CoreText
import UIKit

/// 「排版 → 标题」五项设置在章首大标题上的取值。`standard` 与设置默认值
/// （大小 1、字重 3、字距 0、行距 10、段距 14）对应，此时外观与旧版一致；
/// 每项只按与默认值的差调整，避免改默认排版。
public struct MTSKChapterTitleStyle: Equatable, Sendable {
    public var sizeOffset: Double
    public var weight: Double
    public var wordSpacing: Double
    public var lineSpacing: Double
    public var paragraphSpacing: Double
    public var alignment: NSTextAlignment

    public init(sizeOffset: Double = 1, weight: Double = 3, wordSpacing: Double = 0, lineSpacing: Double = 10, paragraphSpacing: Double = 14, alignment: NSTextAlignment = .left) {
        self.sizeOffset = sizeOffset
        self.weight = weight
        self.wordSpacing = wordSpacing
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing
        self.alignment = alignment
    }

    public static let standard = MTSKChapterTitleStyle()
    /// 「标题大小」每一档对应的字号变化（pt）。
    static let pointsPerSizeStep: CGFloat = 2
}

public struct MTSKChapterTitleBlock: Equatable {
    public let text: String
    public let font: UIFont
    let syntheticStrokeWidth: CGFloat?
    /// 标题块占用的总高度，含标题与正文之间的间距。
    public let height: CGFloat
    public let kern: CGFloat
    public let lineSpacing: CGFloat
    public let alignment: NSTextAlignment

    /// 标题相对正文字号放大的倍数，参考番茄小说章首。
    public static let scale: CGFloat = 1.45
    /// 标题与正文之间的间距，按正文字号取比例。
    public static let gapRatio: CGFloat = 0.9

    public var attributedText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: kern, .paragraphStyle: paragraph]
        if let syntheticStrokeWidth {
            attributes[.strokeWidth] = syntheticStrokeWidth
        }
        return NSAttributedString(string: text, attributes: attributes)
    }

    /// Resolve the reservation once, against the same text and columns used by pagination.
    /// A fixed 40 pt body can be shorter than one line of a large/custom font or inline media.
    func fitting(body: NSAttributedString, columnSize: CGSize, columnCount: Int) -> Self {
        let framesetter = CTFramesetterCreateWithAttributedString(body as CFAttributedString)
        func fits(reserving reserved: CGFloat) -> Bool {
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: columnSize.width,
                                          height: columnSize.height - reserved), transform: nil)
            var offset = 0
            for _ in 0..<columnCount {
                if offset >= body.length { return true }
                let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(offset, 0), path, nil)
                let visible = CTFrameGetVisibleStringRange(frame)
                guard visible.length > 0 else { return false }
                offset = visible.location + visible.length
            }
            return true
        }

        var reserved = min(height, max(columnSize.height - 40, 0))
        // The usual short title takes one probe. Only a crowded first page needs a search.
        if !fits(reserving: reserved) {
            var lower: CGFloat = 0
            var upper = reserved
            while upper - lower > 1 {
                let middle = floor((lower + upper) / 2)
                if fits(reserving: middle) { lower = middle } else { upper = middle }
            }
            reserved = lower
        }
        return Self(text: text, font: font, syntheticStrokeWidth: syntheticStrokeWidth, height: reserved, kern: kern,
                    lineSpacing: lineSpacing, alignment: alignment)
    }

    public static func make(
        title: String,
        bodyFontSize: CGFloat,
        fontName: String = "",
        fontWeight: Double = 0,
        style: MTSKChapterTitleStyle = .standard,
        width: CGFloat
    ) -> MTSKChapterTitleBlock? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, width > 1, bodyFontSize > 0 else { return nil }
        let standard = MTSKChapterTitleStyle.standard
        let titleFontSize = max(
            (bodyFontSize * scale).rounded() + CGFloat(style.sizeOffset - standard.sizeOffset) * MTSKChapterTitleStyle.pointsPerSizeStep,
            bodyFontSize
        )
        // 灯下：正文用系统字体时，章首标题换成宋体（已下载才用）。先换字族再按「标题字重」取字面，
        // 这样字重设置照样生效。
        var titleFontName = fontName
        if fontName.isEmpty, ReaderChromeAppearanceKind.active.usesSerifChapterTitle,
           let serifName = DengxiaSerif.installedName(bold: false) {
            titleFontName = serifName
        }
        let resolved = ReaderFontWeightResolver.resolvedFont(
            name: titleFontName,
            size: titleFontSize,
            weight: max(max(fontWeight + 1, 2) + (style.weight - standard.weight), 0)
        )
        let kern = CGFloat(style.wordSpacing)
        let lineSpacing = CGFloat(max(style.lineSpacing - standard.lineSpacing, 0))
        let block = MTSKChapterTitleBlock(text: trimmed, font: resolved.font, syntheticStrokeWidth: resolved.syntheticStrokeWidth,
                                          height: 0, kern: kern, lineSpacing: lineSpacing, alignment: style.alignment)
        let bounds = block.attributedText.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let safeParagraphSpacing = ReaderTypographyLimits.safeTitleParagraphSpacing(style.paragraphSpacing)
        let gap = max((bodyFontSize * gapRatio).rounded() + (safeParagraphSpacing - CGFloat(standard.paragraphSpacing)), 0)
        return MTSKChapterTitleBlock(text: trimmed, font: resolved.font, syntheticStrokeWidth: resolved.syntheticStrokeWidth,
                                     height: ceil(bounds.height) + gap, kern: kern, lineSpacing: lineSpacing, alignment: style.alignment)
    }
}
