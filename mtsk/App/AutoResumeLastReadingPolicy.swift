import Foundation

/// 决定 App 冷启动完成时「启动后继续上次阅读（autoRead）」是否触发，以及恢复哪一本书。
enum AutoResumeLastReadingPolicy {
    static let userDefaultsKey = "autoRead"

    enum Target: Equatable {
        case online(ReadingProgressEntry)
        case local(bookID: String)
    }

    static func shouldResume(
        isEnabled: Bool,
        isUITesting: Bool,
        hasPendingExternalNavigation: Bool,
        hasActiveRoute: Bool
    ) -> Bool {
        guard isEnabled, !isUITesting, !hasPendingExternalNavigation, !hasActiveRoute else {
            return false
        }
        return true
    }

    /// 对比线上阅读进度（含小说/漫画/有声）与本地书最后阅读时间，返回最近阅读的目标。
    /// 排序规则与 `ReadingWidgetPublisher.latest` 保持一致。
    static func selectTarget(
        online: ReadingProgressEntry?,
        localBookID: String?,
        localLastReadAt: Date?
    ) -> Target? {
        if let localBookID, !localBookID.isEmpty,
           let localDate = localLastReadAt,
           localDate >= (online?.updatedAt ?? .distantPast) {
            return .local(bookID: localBookID)
        }
        if let online, !online.bookID.isEmpty, !online.chapterURL.isEmpty {
            return .online(online)
        }
        return nil
    }
}
