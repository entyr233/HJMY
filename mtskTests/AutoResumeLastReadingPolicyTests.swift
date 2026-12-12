import Foundation
import XCTest
@testable import mtsk

final class AutoResumeLastReadingPolicyTests: XCTestCase {
    func testShouldResumeRequiresEnabledAndCleanLaunch() {
        XCTAssertTrue(AutoResumeLastReadingPolicy.shouldResume(
            isEnabled: true,
            isUITesting: false,
            hasPendingExternalNavigation: false,
            hasActiveRoute: false
        ))
        XCTAssertFalse(AutoResumeLastReadingPolicy.shouldResume(
            isEnabled: false,
            isUITesting: false,
            hasPendingExternalNavigation: false,
            hasActiveRoute: false
        ))
        XCTAssertFalse(AutoResumeLastReadingPolicy.shouldResume(
            isEnabled: true,
            isUITesting: true,
            hasPendingExternalNavigation: false,
            hasActiveRoute: false
        ))
        XCTAssertFalse(AutoResumeLastReadingPolicy.shouldResume(
            isEnabled: true,
            isUITesting: false,
            hasPendingExternalNavigation: true,
            hasActiveRoute: false
        ))
        XCTAssertFalse(AutoResumeLastReadingPolicy.shouldResume(
            isEnabled: true,
            isUITesting: false,
            hasPendingExternalNavigation: false,
            hasActiveRoute: true
        ))
    }

    func testSelectTargetPicksNewerBetweenOnlineAndLocal() {
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        let later = Date(timeIntervalSince1970: 1_700_000_600)
        let online = Self.makeOnlineEntry(bookID: "src::book-1", updatedAt: later)

        XCTAssertEqual(
            AutoResumeLastReadingPolicy.selectTarget(online: online, localBookID: "local-1", localLastReadAt: earlier),
            .online(online)
        )
        XCTAssertEqual(
            AutoResumeLastReadingPolicy.selectTarget(online: Self.makeOnlineEntry(bookID: "src::book-1", updatedAt: earlier), localBookID: "local-1", localLastReadAt: later),
            .local(bookID: "local-1")
        )
    }

    func testSelectTargetIgnoresUnreadLocalAndEmptyOnline() {
        let online = Self.makeOnlineEntry(bookID: "src::book-1", updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(
            AutoResumeLastReadingPolicy.selectTarget(online: online, localBookID: "local-1", localLastReadAt: nil),
            .online(online)
        )
        XCTAssertNil(
            AutoResumeLastReadingPolicy.selectTarget(online: nil, localBookID: "local-1", localLastReadAt: nil)
        )
        let emptyChapterOnline = Self.makeOnlineEntry(bookID: "src::book-1", chapterURL: "", updatedAt: Date())
        XCTAssertNil(
            AutoResumeLastReadingPolicy.selectTarget(online: emptyChapterOnline, localBookID: nil, localLastReadAt: nil)
        )
    }

    private static func makeOnlineEntry(
        bookID: String,
        chapterURL: String = "https://example.com/ch1",
        updatedAt: Date
    ) -> ReadingProgressEntry {
        ReadingProgressEntry(
            bookID: bookID,
            bookTitle: "示例书",
            author: "作者",
            coverURL: "",
            coverLocalPath: "",
            chapterURL: chapterURL,
            chapterTitle: "第一章",
            offset: 0,
            createdAt: updatedAt,
            updatedAt: updatedAt,
            locator: nil,
            isInBookshelf: true
        )
    }
}
