//
//  BookReadingModeOverrideStore.swift
//  mtsk
//
//  单书手动阅读模式持久化：按「书源 + 书籍标识/规范化地址」独立保存，
//  优先级高于一切自动识别与书源默认类型；切换时不改动书源规则，不清除原有进度。
//

import Combine
import Foundation

enum BookReadingModeOverride: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case auto
    case text
    case comic
    case video
    case audio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto:
            return String(localized: "自动识别")
        case .text:
            return String(localized: "文本")
        case .comic:
            return String(localized: "漫画")
        case .video:
            return String(localized: "视频")
        case .audio:
            return String(localized: "音频")
        }
    }

    /// 供阅读器分流使用的规范化 sourceType 字符串；`.auto` 返回 `nil` 表示交给自动识别。
    var sourceTypeValue: String? {
        switch self {
        case .auto:
            return nil
        case .text:
            return "text"
        case .comic:
            return "comic"
        case .video:
            return "video"
        case .audio:
            return "audio"
        }
    }

    var destinationKind: ReaderDestinationKind? {
        switch self {
        case .auto:
            return nil
        case .text:
            return .text
        case .comic:
            return .comic
        case .video:
            return .video
        case .audio:
            return .audio
        }
    }

    static func fromPersistedRawValue(_ raw: String) -> BookReadingModeOverride? {
        guard let mode = BookReadingModeOverride(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()),
              mode != .auto else {
            return nil
        }
        return mode
    }
}

/// 保持在 MainActor 上读写 UserDefaults，与 `BookRuntimeKindStore` 一致，避免后台写锁与 SwiftUI 观察者死锁。
@MainActor
final class BookReadingModeOverrideStore: ObservableObject {
    static let shared = BookReadingModeOverrideStore()
    nonisolated static let storageKey = "mtsk.bookReadingModeOverride.v1"

    /// 变更版本号，供书架/详情等视图响应单书阅读模式变更。
    @Published private(set) var revision: Int = 0

    private let defaults: UserDefaults
    private var cachedRawJSON: String?
    private var cachedOverrides: [String: BookReadingModeOverride] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 读取单书手动阅读模式；未指定时返回 `.auto`。
    func mode(
        sourceID: String,
        bookID: String? = nil,
        urls: [String?] = []
    ) -> BookReadingModeOverride {
        let keys = Self.lookupKeys(sourceID: sourceID, bookID: bookID, urls: urls)
        guard !keys.isEmpty else { return .auto }
        let map = currentOverrides()
        for key in keys {
            if let value = map[key], value != .auto {
                return value
            }
        }
        return .auto
    }

    /// 读取手动指定的 sourceType 字符串（`.auto` 返回 `nil`）。
    func overrideSourceType(
        sourceID: String,
        bookID: String? = nil,
        urls: [String?] = []
    ) -> String? {
        mode(sourceID: sourceID, bookID: bookID, urls: urls).sourceTypeValue
    }

    /// 设置或恢复（`.auto`）单书手动阅读模式。
    func set(
        _ mode: BookReadingModeOverride,
        sourceID: String,
        bookID: String? = nil,
        urls: [String?] = []
    ) {
        let keys = Self.lookupKeys(sourceID: sourceID, bookID: bookID, urls: urls)
        guard !keys.isEmpty else { return }
        var map = currentOverrides()
        if mode == .auto {
            for key in keys {
                map.removeValue(forKey: key)
            }
        } else {
            for key in keys {
                map[key] = mode
            }
        }
        persist(map)
    }

    /// 清空全部手动覆盖（仅测试或重置用）。
    func clearAll() {
        persist([:])
    }

    /// 导出当前手动覆盖的规范 JSON（供备份与测试验证）。
    func exportJSON() -> String? {
        let map = currentOverrides()
        guard !map.isEmpty else { return nil }
        return Self.encodeJSON(map)
    }

    /// 校验备份 JSON 格式是否合法。
    nonisolated static func isValidBackupJSON(_ raw: String) -> Bool {
        decodeJSON(raw) != nil
    }

    /// 统一规范化键：优先拆解 `sourceID::identifier` 并规范化 URL，保证 `(sourceID, bookID)` 与 `(sourceID, detailURL)` 命中同一条记录。
    nonisolated static func canonicalKey(sourceID: String, identifier: String?) -> String? {
        let source = sourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, let raw = trimmedNonEmptyString(identifier) else { return nil }
        let prefix = source + "::"
        let stripped = raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw
        let normalized = normalizedChapterURLMatchText(stripped)
        let finalIdentifier = normalized.isEmpty ? stripped.trimmingCharacters(in: .whitespacesAndNewlines) : normalized
        guard !finalIdentifier.isEmpty else { return nil }
        return source + "\u{1f}" + finalIdentifier
    }

    nonisolated static func lookupKeys(
        sourceID: String,
        bookID: String? = nil,
        urls: [String?] = []
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func appendIfValid(_ raw: String?) {
            guard let key = canonicalKey(sourceID: sourceID, identifier: raw),
                  seen.insert(key).inserted else { return }
            result.append(key)
        }
        appendIfValid(bookID)
        for url in urls {
            appendIfValid(url)
        }
        return result
    }

    private func currentOverrides() -> [String: BookReadingModeOverride] {
        let raw = defaults.string(forKey: Self.storageKey)
        if raw == cachedRawJSON {
            return cachedOverrides
        }
        cachedRawJSON = raw
        if let raw, let decoded = Self.decodeJSON(raw) {
            cachedOverrides = decoded
        } else {
            cachedOverrides = [:]
        }
        return cachedOverrides
    }

    private func persist(_ map: [String: BookReadingModeOverride]) {
        let sanitized = map.filter { $0.value != .auto }
        if sanitized.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
            cachedRawJSON = nil
            cachedOverrides = [:]
        } else if let encoded = Self.encodeJSON(sanitized) {
            defaults.set(encoded, forKey: Self.storageKey)
            cachedRawJSON = encoded
            cachedOverrides = sanitized
        }
        revision &+= 1
    }

    private nonisolated static func encodeJSON(_ map: [String: BookReadingModeOverride]) -> String? {
        let rawMap = map.reduce(into: [String: String]()) { partial, pair in
            if pair.value != .auto {
                partial[pair.key] = pair.value.rawValue
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(rawMap) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func decodeJSON(_ raw: String) -> [String: BookReadingModeOverride]? {
        guard let data = raw.data(using: .utf8),
              let rawMap = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        var result: [String: BookReadingModeOverride] = [:]
        result.reserveCapacity(rawMap.count)
        for (key, value) in rawMap {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty,
                  let mode = BookReadingModeOverride.fromPersistedRawValue(value) else {
                return nil
            }
            result[trimmedKey] = mode
        }
        return result
    }
}
