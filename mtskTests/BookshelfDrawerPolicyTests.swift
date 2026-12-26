import XCTest
@testable import mtsk

final class BookshelfDrawerPolicyTests: XCTestCase {
    func testProgressFollowsOffsetRatioWithinMenuWidth() {
        XCTAssertEqual(BookshelfDrawerPolicy.progress(offset: 0, menuWidth: 200), 0)
        XCTAssertEqual(BookshelfDrawerPolicy.progress(offset: 100, menuWidth: 200), 0.5, accuracy: 0.0001)
        XCTAssertEqual(BookshelfDrawerPolicy.progress(offset: 200, menuWidth: 200), 1)
    }

    func testProgressClampsOutOfRangeOffsets() {
        XCTAssertEqual(BookshelfDrawerPolicy.progress(offset: -30, menuWidth: 200), 0)
        XCTAssertEqual(BookshelfDrawerPolicy.progress(offset: 260, menuWidth: 200), 1)
    }

    func testProgressIsZeroBeforeMenuWidthIsReady() {
        XCTAssertEqual(BookshelfDrawerPolicy.progress(offset: 120, menuWidth: 0), 0)
    }

    func testHomeSwipeAllowsCenterAndPreservesInteractiveRegionsOutsideShelf() {
        XCTAssertTrue(BookshelfDrawerPolicy.allowsHorizontalDragStart(
            page: .bookshelf, drawerOffset: 0, startX: 190, inReservedArea: true
        ))
        for page in [HomeMode.discover, .recommend, .stats, .settings] {
            XCTAssertTrue(BookshelfDrawerPolicy.allowsHorizontalDragStart(
                page: page, drawerOffset: 0, startX: 190, inReservedArea: false
            ))
            XCTAssertFalse(BookshelfDrawerPolicy.allowsHorizontalDragStart(
                page: page, drawerOffset: 0, startX: 190, inReservedArea: true
            ))
            XCTAssertTrue(BookshelfDrawerPolicy.allowsHorizontalDragStart(
                page: page, drawerOffset: 0, startX: 40, inReservedArea: true
            ))
            XCTAssertTrue(BookshelfDrawerPolicy.allowsHorizontalDragStart(
                page: page, drawerOffset: 120, startX: 280, inReservedArea: true
            ))
        }
    }

    func testClassifyDrawerDragPreservesScrollingAndBookRowActions() {
        XCTAssertEqual(
            BookshelfDrawerPolicy.classifyDrawerDrag(
                drawerOffset: 0,
                translation: CGSize(width: 40, height: 60),
                isBlockingDrawer: false
            ),
            .vertical
        )
        XCTAssertEqual(
            BookshelfDrawerPolicy.classifyDrawerDrag(
                drawerOffset: 0,
                translation: CGSize(width: 40, height: 0),
                isBlockingDrawer: false
            ),
            .horizontal
        )
        XCTAssertEqual(
            BookshelfDrawerPolicy.classifyDrawerDrag(
                drawerOffset: 0,
                translation: CGSize(width: -40, height: 0),
                isBlockingDrawer: false
            ),
            .vertical
        )
        XCTAssertEqual(
            BookshelfDrawerPolicy.classifyDrawerDrag(
                drawerOffset: 0,
                translation: CGSize(width: 40, height: 0),
                isBlockingDrawer: true
            ),
            .vertical
        )
        XCTAssertEqual(
            BookshelfDrawerPolicy.classifyDrawerDrag(
                drawerOffset: 200,
                translation: CGSize(width: -40, height: 0),
                isBlockingDrawer: false
            ),
            .horizontal
        )
    }

    func testRightSwipeActionFollowsVisibleNavigationOrder() {
        let defaultOrder: [HomeMode] = [.bookshelf, .discover, .stats, .settings]
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .settings, orderedPages: defaultOrder), .stepBack(to: .stats))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .stats, orderedPages: defaultOrder), .stepBack(to: .discover))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .discover, orderedPages: defaultOrder), .stepBack(to: .bookshelf))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .bookshelf, orderedPages: defaultOrder), .openDrawer)

        let hiddenStatsOrder: [HomeMode] = [.bookshelf, .discover, .settings]
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .settings, orderedPages: hiddenStatsOrder), .stepBack(to: .discover))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .discover, orderedPages: hiddenStatsOrder), .stepBack(to: .bookshelf))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .bookshelf, orderedPages: hiddenStatsOrder), .openDrawer)

        let reordered: [HomeMode] = [.discover, .bookshelf, .stats]
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .stats, orderedPages: reordered), .stepBack(to: .bookshelf))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .bookshelf, orderedPages: reordered), .stepBack(to: .discover))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .discover, orderedPages: reordered), .openDrawer)

        let legacyOrder: [HomeMode] = [.bookshelf, .discover]
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .discover, orderedPages: legacyOrder), .stepBack(to: .bookshelf))
        XCTAssertEqual(BookshelfDrawerPolicy.rightSwipeAction(currentPage: .bookshelf, orderedPages: legacyOrder), .openDrawer)
    }

    func testShouldCommitStepBackMatchesDistanceAndFlickThresholds() {
        XCTAssertTrue(BookshelfDrawerPolicy.shouldCommitStepBack(pageWidth: 400, translation: 88, predicted: 88))
        XCTAssertTrue(BookshelfDrawerPolicy.shouldCommitStepBack(pageWidth: 400, translation: 32, predicted: 110))
        XCTAssertFalse(BookshelfDrawerPolicy.shouldCommitStepBack(pageWidth: 400, translation: 18, predicted: 150))
        XCTAssertFalse(BookshelfDrawerPolicy.shouldCommitStepBack(pageWidth: 400, translation: 45, predicted: 70))
        XCTAssertFalse(BookshelfDrawerPolicy.shouldCommitStepBack(pageWidth: 400, translation: -20, predicted: -100))
    }
}
