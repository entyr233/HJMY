import Foundation

/// The narrow name/author projection performed by Android's BookHelp.
///
/// This belongs at the final BookList/BookInfo field boundary.  It is not a
/// generic rule-parser transform: raw rule values remain available to the
/// analyzer and URL handling remains unchanged.
enum LegadoBookHelpFormatter {
    private static let authorPattern = #"^\s*作\s*者[:：\s]+|\s+著"#
    private static let namePattern = #"\s+作\s*者.*|\s+\S+\s+著"#
    private static let htmlTagPattern = #"(?is)<[^>]*>"#

    /// Mirrors `BookHelp.formatBookAuthor`, plus HTML tag/entity cleanup:
    /// some sources return `<b>nick</b>` style author fields.
    static func author(_ raw: String) -> String {
        let plain = plainText(raw)
        return trimAndroidWhitespace(
            plain.replacingOccurrences(
                of: authorPattern,
                with: "",
                options: .regularExpression
            )
        )
    }

    /// BookInfo / search intro: strip markup and decode common entities.
    static func intro(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        return plainText(LegadoHtmlFormatter.format(raw))
    }

    /// Remove HTML tags and decode common named/numeric entities.
    static func plainText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(
            of: htmlTagPattern,
            with: "",
            options: .regularExpression
        )
        text = decodeHTMLEntities(text)
        return text
    }

    private static func decodeHTMLEntities(_ raw: String) -> String {
        guard raw.contains("&") else { return raw }
        var text = raw
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&ensp;", " "), ("&emsp;", " "), ("&thinsp;", ""),
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"), ("&middot;", "·")
        ]
        for (entity, replacement) in named {
            text = text.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
        }
        text = decodeNumericEntities(text)
        // `&amp;` last so `&amp;lt;` becomes `&lt;`, not `<`.
        return text.replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
    }

    private static func decodeNumericEntities(_ raw: String) -> String {
        guard raw.contains("&#") else { return raw }
        guard let regex = try? NSRegularExpression(pattern: "&#(?:x([0-9A-Fa-f]+)|([0-9]+));") else {
            return raw
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }
        var result = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let hexRange = match.range(at: 1)
            let decRange = match.range(at: 2)
            let scalarValue: UInt32?
            if hexRange.location != NSNotFound {
                scalarValue = UInt32(ns.substring(with: hexRange), radix: 16)
            } else if decRange.location != NSNotFound {
                scalarValue = UInt32(ns.substring(with: decRange), radix: 10)
            } else {
                scalarValue = nil
            }
            if let value = scalarValue, let scalar = UnicodeScalar(value) {
                result.append(Character(String(scalar)))
            } else {
                result += ns.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        }
        return result
    }

    /// Mirrors `BookHelp.formatBookName`.
    static func name(_ raw: String) -> String {
        trimAndroidWhitespace(
            raw.replacingOccurrences(
                of: namePattern,
                with: "",
                options: .regularExpression
            )
        )
    }

    /// Android uses `trim { it <= ' ' }`, which is narrower than Foundation's
    /// Unicode whitespace set.  Keep the boundary behavior explicit.
    private static func trimAndroidWhitespace(_ value: String) -> String {
        let scalars = Array(value.unicodeScalars)
        var lower = 0
        var upper = scalars.count
        while lower < upper, scalars[lower].value <= 0x20 {
            lower += 1
        }
        while upper > lower, scalars[upper - 1].value <= 0x20 {
            upper -= 1
        }
        return String(String.UnicodeScalarView(scalars[lower..<upper]))
    }
}
