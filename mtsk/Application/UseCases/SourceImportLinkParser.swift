import Foundation

/// 统一解析香色 / 阅读 / 红笺书源的一键导入链接、直链和二维码文本。
enum SourceImportPayload: Equatable, Sendable {
    case remoteURL(String)
    case inlineJSON(String)
}

enum SourceImportLinkParser {
    static let supportedDeepLinkSchemes: Set<String> = [
        "mtsk", "legado", "yuedu", "xiangse", "xsreader"
    ]

    static let supportedFileExtensions: Set<String> = [
        "xbs", "json", "js"
    ]

    /// 判断 URL 是否属于书源一键导入协议（含 `yuedu://booksource/importonline?src=...`、
    /// `legado://import/bookSource?src=...`、`mtsk://import?src=...`、`xiangse://...`、`xsreader://...`）。
    static func isSupportedDeepLink(_ url: URL) -> Bool {
        extractRemoteURL(fromDeepLink: url) != nil
    }

    /// 判断是否为可直接一键导入的 HTTP(S) 书源直链（例如 `.xbs` / `.json` / `.js`）。
    static func isDirectSourceFileURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        return supportedFileExtensions.contains(ext)
    }

    /// 从自定义协议深度链接中提取真正的书源下载 URL。
    static func extractRemoteURL(fromDeepLink url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(),
              supportedDeepLinkSchemes.contains(scheme) else {
            return nil
        }

        // 排除语音包专用链接，避免抢占 VoicePackImportParser。
        if VoicePackImportParser.isSupportedVoicePackDeepLink(url) {
            return nil
        }

        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        func queryValue(for keys: [String]) -> String? {
            for key in keys {
                if let item = queryItems.first(where: { $0.name.lowercased() == key.lowercased() }),
                   let value = item.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty {
                    return value
                }
            }
            return nil
        }

        let candidateFromQuery = queryValue(for: ["src", "url", "source", "bookSource", "booksource", "link"])

        switch scheme {
        case "mtsk":
            guard host == "import" || path.contains("import") else { return nil }
            return normalizedHTTPURL(candidateFromQuery)

        case "yuedu", "legado":
            // 兼容：
            // - yuedu://booksource/importonline?src=...
            // - legado://import/bookSource?src=...
            // - legado://import/importonline?src=...
            let isSourceRoute = host == "import"
                || host == "booksource"
                || host == "importonline"
                || path.contains("booksource")
                || path.contains("importonline")
                || path.contains("import")
            guard isSourceRoute else { return nil }
            return normalizedHTTPURL(candidateFromQuery)

        case "xiangse", "xsreader":
            if let fromQuery = normalizedHTTPURL(candidateFromQuery) {
                return fromQuery
            }
            // 兼容形如 xiangse://https://... 或 xiangse://import/https://...
            let prefix = "\(scheme)://"
            if url.absoluteString.lowercased().hasPrefix(prefix) {
                let tail = String(url.absoluteString.dropFirst(prefix.count))
                if let direct = normalizedHTTPURL(tail) {
                    return direct
                }
                if let range = tail.range(of: "https://", options: .caseInsensitive)
                    ?? tail.range(of: "http://", options: .caseInsensitive) {
                    let extracted = String(tail[range.lowerBound...])
                    if let decoded = extracted.removingPercentEncoding, let valid = normalizedHTTPURL(decoded) {
                        return valid
                    }
                    if let valid = normalizedHTTPURL(extracted) {
                        return valid
                    }
                }
            }
            return nil

        default:
            return nil
        }
    }

    /// 解析任意扫码、剪贴板或输入框文本。
    static func parse(_ rawText: String) -> SourceImportPayload? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. 直接就是 JSON 书源文本
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            return .inlineJSON(trimmed)
        }

        // 2. 整段是深度链接或 http(s) URL
        if let url = URL(string: trimmed) {
            if let remote = extractRemoteURL(fromDeepLink: url) {
                return .remoteURL(remote)
            }
            if let direct = normalizedHTTPURL(trimmed) {
                return .remoteURL(direct)
            }
        }

        // 3. 分享文案里混杂了文字和链接，尝试提取第一条支持的链接
        for token in trimmed.components(separatedBy: .whitespacesAndNewlines) {
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]<>\"'，。；！？、"))
            guard let url = URL(string: cleaned) else { continue }
            if let remote = extractRemoteURL(fromDeepLink: url) {
                return .remoteURL(remote)
            }
            if let direct = normalizedHTTPURL(cleaned) {
                return .remoteURL(direct)
            }
        }

        return nil
    }

    /// 从剪贴板文本中仅提取「明确的书源链接」（避免把普通网页链接误判为书源）。
    static func parseExplicitSourceLink(_ rawText: String) -> SourceImportPayload? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed) {
            if let remote = extractRemoteURL(fromDeepLink: url) {
                return .remoteURL(remote)
            }
            if isDirectSourceFileURL(url) {
                return .remoteURL(trimmed)
            }
        }

        for token in trimmed.components(separatedBy: .whitespacesAndNewlines) {
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]<>\"'，。；！？、"))
            guard let url = URL(string: cleaned) else { continue }
            if let remote = extractRemoteURL(fromDeepLink: url) {
                return .remoteURL(remote)
            }
            if isDirectSourceFileURL(url) {
                return .remoteURL(cleaned)
            }
        }

        return nil
    }

    /// 根据 URL 和响应头推断书源文件扩展名（支持 .xbs / .json / .js）。
    static func resolvedFileExtension(url: URL, response: HTTPURLResponse?, data: Data) -> String {
        let pathExt = url.pathExtension.lowercased()
        if supportedFileExtensions.contains(pathExt) {
            return pathExt
        }
        if let disposition = response?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() {
            if disposition.contains(".xbs") { return "xbs" }
            if disposition.contains(".js\"") || disposition.hasSuffix(".js") { return "js" }
            if disposition.contains(".json") { return "json" }
        }
        // 去掉 UTF-8 BOM 和空白后检查首字节；非 JSON 文本时优先按 .xbs 二进制尝试。
        let firstNonWhitespace = data.first { byte in
            byte != 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D
                && byte != 0xEF && byte != 0xBB && byte != 0xBF
        }
        if let firstNonWhitespace, firstNonWhitespace != UInt8(ascii: "{"), firstNonWhitespace != UInt8(ascii: "[") {
            return "xbs"
        }
        return "json"
    }

    private static func normalizedHTTPURL(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        let candidates = [raw, raw.removingPercentEncoding].compactMap { $0 }
        for candidate in candidates {
            if let url = URL(string: candidate),
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https",
               url.host != nil {
                return candidate
            }
        }
        return nil
    }
}
