import Foundation

public struct ReaderDialogueHighlightSettings: Codable, Hashable, Sendable {
    enum Mode: String, Codable, Sendable {
        case solid, alternating, mixed, gradient
    }

    public static let defaultColorHex = "B63730"
    static let defaultColors = [defaultColorHex, "167D78", "8059A9"]
    private static let suggestedColors = defaultColors + ["266BC0", "A45E1E", "B44E78"]

    var enabled: Bool
    var mode: Mode
    var includesQuotationMarks: Bool
    private(set) var colors: [String]
    var colorHex: String { colors[0] }

    public init(enabled: Bool = false) {
        self.init(enabled: enabled, mode: .alternating, colors: Self.defaultColors)
    }

    public init(enabled: Bool = false, colorHex: String) {
        self.init(enabled: enabled, mode: .solid, colors: [colorHex])
    }

    init(enabled: Bool, mode: Mode, colors: [String], includesQuotationMarks: Bool = false) {
        self.enabled = enabled
        self.mode = mode
        self.includesQuotationMarks = includesQuotationMarks
        let valid = colors.compactMap(Self.normalized)
        // A single-color book can switch to any multicolor mode immediately.
        self.colors = valid.count >= 2 ? valid : valid + Self.defaultColors.filter { !valid.contains($0) }
    }

    mutating func setColor(_ hex: String, at index: Int) {
        guard colors.indices.contains(index), let value = Self.normalized(hex) else { return }
        colors[index] = value
    }

    mutating func addColor() {
        let suggested = Self.suggestedColors
        colors.append(suggested.first { !colors.contains($0) } ?? suggested[colors.count % suggested.count])
    }

    mutating func removeColor(at index: Int) {
        guard colors.count > 2, colors.indices.contains(index) else { return }
        colors.remove(at: index)
    }

    private static func normalized(_ colorHex: String) -> String? {
        let value = colorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = value.hasPrefix("#") ? value.dropFirst() : value[...]
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return digits.uppercased()
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        let previousColor = try? values.decode(String.self, forKey: .colorHex)
        let rotated = try? values.decode(Bool.self, forKey: .rotateColors)
        let previousMode: Mode = (values.contains(.colorHex) || rotated == false) ? .solid : .alternating
        let mode = (try? values.decode(Mode.self, forKey: .mode)) ?? previousMode
        let palette = (try? values.decode([String].self, forKey: .colors)) ?? [previousColor].compactMap { $0 }
        let includesQuotationMarks = (try? values.decode(Bool.self, forKey: .includesQuotationMarks)) ?? false
        self.init(enabled: enabled, mode: mode, colors: palette, includesQuotationMarks: includesQuotationMarks)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(enabled, forKey: .enabled)
        try values.encode(mode, forKey: .mode)
        try values.encode(colors, forKey: .colors)
        try values.encode(colorHex, forKey: .colorHex)
        try values.encode(includesQuotationMarks, forKey: .includesQuotationMarks)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, mode, colors, colorHex, rotateColors, includesQuotationMarks
    }
}

/// 对话引号识别。
///
/// 每种引号成对参与配对，闭合只关闭同族最近的未闭合开引号：
/// - `“”`、`「」`、`『』`：原有的三种中文双引号，行为保持不变；
/// - `‘’`：中文单引号（新增）；
/// - `"`、`'`：半角双引号和半角单引号（新增），两者共用一个族。
///
/// 中文单引号和半角引号的同一码元既可能是开引号也可能是闭引号，
/// 扫描时逐个判定角色：同类开引号已悬空时视为闭引号，否则视为开引号。
/// 因此落单的撇号、落单的半角引号不会被误判成对话。
enum ReaderDialogueHighlighter {
    private enum QuoteFamily: Equatable {
        case curlyDouble, corner, cornerDouble, curlySingle, straight

        /// 开引号与闭引号使用不同的码元：明确的开引号或明确的闭引号。
        init?(openingOnly scalar: UnicodeScalar) {
            switch scalar.value {
            case 0x201C: self = .curlyDouble // “
            case 0x300C: self = .corner // 「
            case 0x300E: self = .cornerDouble // 『
            default: return nil
            }
        }

        init?(closingOnly scalar: UnicodeScalar) {
            switch scalar.value {
            case 0x201D: self = .curlyDouble // ”
            case 0x300D: self = .corner // 」
            case 0x300F: self = .cornerDouble // 』
            default: return nil
            }
        }

        /// 开闭同形的码元，角色由扫描状态决定。
        init?(ambiguous scalar: UnicodeScalar) {
            switch scalar.value {
            case 0x2018, 0x2019: self = .curlySingle // ‘ ’
            case 0x0022, 0x0027: self = .straight // " '
            default: return nil
            }
        }
    }

    private struct MatchedPair {
        /// 命中的开引号位置（UTF-16 坐标）。
        let openingLocation: Int
        /// 命中的闭引号位置（UTF-16 坐标）。
        let closingLocation: Int

        var content: NSRange {
            NSRange(location: openingLocation + 1, length: closingLocation - openingLocation - 1)
        }
    }

    /// 引号码元。引号内容按它切块，避免「同时着色引号」时框进别的引号。
    private static let delimiters = CharacterSet(charactersIn: "“”「」『』‘’\"'")

    /// The returned UTF-16 ranges contain the text inside completed pairs.
    static func ranges(in text: String) -> [NSRange] {
        dialogues(in: text).flatMap { $0 }
    }

    /// A completed outer quote is one dialogue, even when inner quotes split its text into runs.
    /// 每个元素是一条对话的可着色片段，按文本顺序排列。
    static func dialogues(in text: String, includesQuotationMarks: Bool = false) -> [[NSRange]] {
        var openings: [(location: Int, family: QuoteFamily)] = []
        var matched: [MatchedPair] = []
        var location = 0
        let scalars = text.unicodeScalars
        for index in scalars.indices {
            let scalar = scalars[index]
            defer { location += scalar.utf16.count }
            // 引号都是 BMP 内的单码元字符；其它标量只推进位置。
            guard scalar.utf16.count == 1 else { continue }

            if let family = QuoteFamily(openingOnly: scalar) {
                openings.append((location, family))
                continue
            }
            if let family = QuoteFamily(closingOnly: scalar) {
                match(family, closingAt: location, openings: &openings, matched: &matched)
                continue
            }
            guard let family = QuoteFamily(ambiguous: scalar) else { continue }
            if scalar == "'" || scalar == "’",
               index != scalars.startIndex {
                let next = scalars.index(after: index)
                if next != scalars.endIndex,
                   isASCIIWordCharacter(scalars[scalars.index(before: index)]),
                   isASCIIWordCharacter(scalars[next]) {
                    continue
                }
            }
            // 同类已有悬空开引号时，这个码元当闭引号用；否则它就是开引号。
            if openings.contains(where: { $0.family == family }) {
                match(family, closingAt: location, openings: &openings, matched: &matched)
            } else {
                openings.append((location, family))
            }
        }

        let source = text as NSString
        return matched.compactMap { pair in
            var ranges = Self.strip(pair.content, in: source)
            guard !ranges.isEmpty else { return nil }
            if includesQuotationMarks {
                // 只补这一对引号：内部引号已被剔出分块，整体扩两格会把别处的引号一起着色。
                ranges.insert(NSRange(location: pair.openingLocation, length: 1), at: 0)
                ranges.append(NSRange(location: pair.closingLocation, length: 1))
            }
            return ranges
        }
    }

    private static func isASCIIWordCharacter(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 48...57, 65...90, 97...122: return true
        default: return false
        }
    }

    /// 用同族最近的悬空开引号收尾，并把被它覆盖的内层配对裁掉。
    private static func match(
        _ family: QuoteFamily,
        closingAt location: Int,
        openings: inout [(location: Int, family: QuoteFamily)],
        matched: inout [MatchedPair]
    ) {
        guard let matchIndex = openings.lastIndex(where: { $0.family == family }) else { return }
        let opening = openings[matchIndex]
        openings.removeSubrange(matchIndex...)
        let pair = MatchedPair(openingLocation: opening.location, closingLocation: location)
        // 空引号对不算对话，开闭之间必须有内容。
        guard pair.content.length > 0 else { return }
        // A completed outer pair already covers its completed inner pairs.
        while let last = matched.last, last.openingLocation > pair.openingLocation {
            matched.removeLast()
        }
        matched.append(pair)
    }

    /// 把一段内容按引号码元切开，并剔除空块（并排引号、开头就是引号等情况）。
    private static func strip(_ content: NSRange, in source: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var start = content.location
        let end = content.location + content.length
        while start < end {
            let remaining = NSRange(location: start, length: end - start)
            let delimiter = source.rangeOfCharacter(from: delimiters, range: remaining)
            let stop = delimiter.location == NSNotFound ? end : delimiter.location
            if stop > start {
                ranges.append(NSRange(location: start, length: stop - start))
            }
            start = stop + 1
        }
        return ranges
    }
}
