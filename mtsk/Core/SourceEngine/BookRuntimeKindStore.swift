import Foundation

/// 聚合源在目录脚本里按书设置 `book.type`（例如同一个书源里「听书」分类的书是音频），
/// 而 iOS 端原先只看书源的 bookSourceType，结果听书内容被当成文字显示成乱码。
/// 这里按「书源 + 书/目录地址」记住脚本给出的类型，并与手动阅读模式覆盖、实际正文确认缓存共同按优先级解析：
/// `用户手动指定 > 已确认的实际正文类型 > 书源脚本动态声明 > 书源默认类型 > 文本模式兜底`。
/// UserDefaults writes synchronously notify SwiftUI's AppStorage observers.
/// Keep reads and writes on MainActor: a background writer holding a store
/// lock can otherwise wait for SwiftUI while its main-thread view waits for
/// that same store lock (observed in physical-device watchdog reports).
@MainActor
final class BookRuntimeKindStore {
    static let shared = BookRuntimeKindStore()

    private let defaults: UserDefaults
    private let overrideStore: BookReadingModeOverrideStore
    private let confirmedStore: ConfirmedBookContentKindStore
    private let storageKey = "mtsk.bookRuntimeKind.v1"
    private let limit = 400
    /// 本次运行里已经确认过类型的书（含文字书：持久表里不留文字的记录），避免每次打开都重新判定。
    private var checkedKeys: Set<String> = []
    private var recordWaiters: [UUID: (keys: Set<String>, continuation: CheckedContinuation<Bool, Never>)] = [:]

    init(
        defaults: UserDefaults = .standard,
        overrideStore: BookReadingModeOverrideStore? = nil,
        confirmedStore: ConfirmedBookContentKindStore? = nil
    ) {
        self.defaults = defaults
        if let overrideStore {
            self.overrideStore = overrideStore
        } else if defaults === UserDefaults.standard {
            self.overrideStore = .shared
        } else {
            self.overrideStore = BookReadingModeOverrideStore(defaults: defaults)
        }
        if let confirmedStore {
            self.confirmedStore = confirmedStore
        } else if defaults === UserDefaults.standard {
            self.confirmedStore = .shared
        } else {
            self.confirmedStore = ConfirmedBookContentKindStore(defaults: defaults)
        }
    }

    /// Legado 的 book.type：iOS 系阅读用 0 文字 / 1 音频 / 2 漫画；Android 用位标志 8 文字 / 32 音频 / 64 漫画。
    /// 多内容合并源会在选书/详情/目录脚本里动态改写 `book.type`（如知秋系在 `bookSourceType: 0` 下将漫画设为 64；
    /// 书山 v6 与晴天/光遇聚合在 iOS 分支将短剧设为 3，晴天在改版分支亦可能设为 4）。
    nonisolated static func sourceType(fromBookType raw: Any?, shushanV6: Bool = false, qingtian: Bool = false) -> String? {
        let number: Int?
        switch raw {
        case let value as NSNumber: number = value.intValue
        case let value as String: number = Int(value.trimmingCharacters(in: .whitespaces))
        default: number = nil
        }
        guard let number else { return nil }
        switch number {
        case 1, 32: return "audio"
        case 2, 64: return "comic"
        case 3 where shushanV6 || qingtian: return "video"
        case 4 where qingtian: return "video"
        case 0, 8: return "text"
        default: return nil
        }
    }

    nonisolated static func searchResultType(bookType: Any?, shushanV6: Bool, qingtian: Bool = false, node: Any) -> String? {
        if shushanV6,
           let tab = (node as? [String: Any])?["tab"] as? String {
            switch tab {
            case "novel", "download": return "text"
            case "audio", "comic", "video": return tab
            default: break
            }
        }
        if qingtian,
           let tab = (node as? [String: Any])?["tab"] as? String {
            switch tab.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "小说": return "text"
            case "听书": return "audio"
            case "漫画": return "comic"
            case "短剧": return "video"
            default: break
            }
        }
        return sourceType(fromBookType: bookType, shushanV6: shushanV6, qingtian: qingtian)
    }

    func record(sourceType: String, sourceID: String, urls: [String?]) {
        let keys = urls.compactMap { Self.key(sourceID: sourceID, url: $0) }
        guard !keys.isEmpty else { return }
        var map = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        var order = defaults.stringArray(forKey: storageKey + ".order") ?? []
        for key in keys {
            if sourceType == "text" {
                map.removeValue(forKey: key)
                order.removeAll { $0 == key }
                continue
            }
            map[key] = sourceType
            order.removeAll { $0 == key }
            order.append(key)
        }
        while order.count > limit {
            map.removeValue(forKey: order.removeFirst())
        }
        defaults.set(map, forKey: storageKey)
        defaults.set(order, forKey: storageKey + ".order")
        checkedKeys.formUnion(keys)
        let matched = recordWaiters.filter { !$0.value.keys.isDisjoint(with: keys) }
        for (id, waiter) in matched {
            recordWaiters[id] = nil
            waiter.continuation.resume(returning: true)
        }
    }

    func wasChecked(sourceID: String, urls: [String?]) -> Bool {
        urls.compactMap { Self.key(sourceID: sourceID, url: $0) }.contains(where: checkedKeys.contains)
    }

    func markChecked(sourceID: String, urls: [String?]) {
        checkedKeys.formUnion(urls.compactMap { Self.key(sourceID: sourceID, url: $0) })
    }

    /// 测试用：正在等类型记录的调用数。
    var pendingRecordWaiterCount: Int { recordWaiters.count }

    /// 测试用：模拟重启后本次运行的确认记录清空。
    func forgetChecked(sourceID: String, urls: [String?]) {
        checkedKeys.subtract(urls.compactMap { Self.key(sourceID: sourceID, url: $0) })
    }

    /// 等目录脚本在第 1 页记下这本书的类型，或 `work` 先结束（脚本没设类型、命中缓存、失败）。
    /// 返回 true 表示等到了记录。目录带 formatJs 时不逐段交付前缀，类型却在第 1 页就记下了，
    /// 不必等整本目录。取消由调用方取消 `work` 完成。
    func waitForRecord<T: Sendable>(sourceID: String, urls: [String?], orCompletionOf work: Task<T, Never>) async -> Bool {
        let keys = Set(urls.compactMap { Self.key(sourceID: sourceID, url: $0) })
        guard !keys.isEmpty else {
            _ = await work.value
            return false
        }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            recordWaiters[id] = (keys, continuation)
            Task { @MainActor in
                _ = await work.value
                self.recordWaiters.removeValue(forKey: id)?.continuation.resume(returning: false)
            }
        }
    }

    /// 仅读取书源脚本动态声明的 `book.type`（不含手动覆盖与实际正文确认缓存）。
    func scriptDeclaredSourceType(sourceID: String, urls: [String?]) -> String? {
        let keys = urls.compactMap { Self.key(sourceID: sourceID, url: $0) }
        guard !keys.isEmpty else { return nil }
        let map = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        return keys.lazy.compactMap { map[$0] }.first
    }

    func sourceType(sourceID: String, urls: [String?]) -> String? {
        sourceType(sourceID: sourceID, bookID: nil, urls: urls)
    }

    /// 按优先级解析单书类型：用户手动指定 > 已确认的实际正文类型 > 书源运行时脚本动态声明。
    func sourceType(sourceID: String, bookID: String?, urls: [String?]) -> String? {
        if let manual = overrideStore.overrideSourceType(sourceID: sourceID, bookID: bookID, urls: urls) {
            return manual
        }
        if let confirmed = confirmedStore.kind(sourceID: sourceID, bookID: bookID, urls: urls) {
            return confirmed.stringValue
        }
        return scriptDeclaredSourceType(sourceID: sourceID, urls: urls)
    }

    func resolvedSourceType(
        sourceID: String,
        bookID: String? = nil,
        urls: [String?],
        fallbackSourceType: String?
    ) -> String? {
        sourceType(sourceID: sourceID, bookID: bookID, urls: urls) ?? fallbackSourceType
    }

    func resolvedDestinationKind(
        sourceID: String,
        bookID: String? = nil,
        urls: [String?],
        fallbackSourceType: String?
    ) -> ReaderDestinationKind {
        ReaderDestinationKind(
            sourceType: resolvedSourceType(
                sourceID: sourceID,
                bookID: bookID,
                urls: urls,
                fallbackSourceType: fallbackSourceType
            )
        )
    }

    /// 多级阅读模式解析入口：
    /// `用户手动指定 > 已确认的实际正文类型 > 书源脚本动态声明 > 书源默认类型 > 文本模式兜底`。
    func resolvedContentMode(
        sourceID: String,
        bookID: String? = nil,
        urls: [String?] = [],
        manualOverride: BookSourceKind? = nil,
        sourceDefaultType: String? = nil
    ) -> BookContentModeResolution {
        let resolvedManual: BookSourceKind? = manualOverride ?? {
            guard let raw = overrideStore.overrideSourceType(sourceID: sourceID, bookID: bookID, urls: urls) else {
                return nil
            }
            return BookSourceKind(stringValue: raw)
        }()
        let confirmed = confirmedStore.kind(sourceID: sourceID, bookID: bookID, urls: urls)
        let runtimeDeclared = scriptDeclaredSourceType(sourceID: sourceID, urls: urls)
        return BookContentModeDetector.resolveMode(
            manualOverride: resolvedManual,
            confirmedKind: confirmed,
            runtimeDeclaredType: runtimeDeclared,
            sourceDefaultType: sourceDefaultType
        )
    }

    /// 复用已拉取的章节正文执行纯函数识别，确认后写入 `ConfirmedBookContentKindStore`；
    /// 登录墙/验证页/不确定内容返回 `nil` 且不写入缓存。
    @discardableResult
    func confirmContentMode(
        from content: ChapterContentModel,
        chapterURL: String?,
        report: SourceRunReport? = nil,
        responseMIMEType: String? = nil,
        sourceID: String,
        bookID: String? = nil,
        urls: [String?] = []
    ) -> BookSourceKind? {
        guard let detected = BookContentModeDetector.detect(
            content: content,
            chapterURL: chapterURL,
            report: report,
            responseMIMEType: responseMIMEType
        ) else {
            return nil
        }
        var identifiers: [String?] = []
        if let bookID { identifiers.append(bookID) }
        identifiers.append(contentsOf: urls)
        confirmedStore.recordIfConfirmed(detected, sourceID: sourceID, identifiers: identifiers)
        let keys = urls.compactMap { Self.key(sourceID: sourceID, url: $0) }
        if !keys.isEmpty {
            checkedKeys.formUnion(keys)
            let matched = recordWaiters.filter { !$0.value.keys.isDisjoint(with: keys) }
            for (id, waiter) in matched {
                recordWaiters[id] = nil
                waiter.continuation.resume(returning: true)
            }
        }
        return detected
    }

    private static func key(sourceID: String, url: String?) -> String? {
        let source = sourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = normalizedChapterURLMatchText(url)
        guard !source.isEmpty, !link.isEmpty else { return nil }
        return source + "\u{1f}" + link
    }
}
