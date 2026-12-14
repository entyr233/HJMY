import CoreGraphics
import XCTest
@testable import mtsk

final class CatalogSwipeDismissPolicyTests: XCTestCase {
    func testShouldBeginAcceptsClearRightwardSwipe() {
        XCTAssertTrue(
            CatalogSwipeDismissPolicy.shouldBegin(
                translation: CGPoint(x: 18, y: 4),
                velocity: CGPoint(x: 420, y: 20)
            )
        )
        // translation 尚未累计时回退 velocity
        XCTAssertTrue(
            CatalogSwipeDismissPolicy.shouldBegin(
                translation: .zero,
                velocity: CGPoint(x: 360, y: -40)
            )
        )
    }

    func testShouldBeginRejectsVerticalScrollAndLeftwardSwipe() {
        // 纵向滚动
        XCTAssertFalse(
            CatalogSwipeDismissPolicy.shouldBegin(
                translation: CGPoint(x: 10, y: 30),
                velocity: CGPoint(x: 80, y: 500)
            )
        )
        // 右往左（如书签/笔记左滑删除）
        XCTAssertFalse(
            CatalogSwipeDismissPolicy.shouldBegin(
                translation: CGPoint(x: -24, y: 2),
                velocity: CGPoint(x: -480, y: 10)
            )
        )
        // 明显斜向拖动
        XCTAssertFalse(
            CatalogSwipeDismissPolicy.shouldBegin(
                translation: CGPoint(x: 20, y: 18),
                velocity: CGPoint(x: 200, y: 180)
            )
        )
        // 横向滚动容器冲突时让行
        XCTAssertFalse(
            CatalogSwipeDismissPolicy.shouldBegin(
                translation: CGPoint(x: 28, y: 0),
                velocity: CGPoint(x: 500, y: 0),
                hasHorizontalScrollConflict: true
            )
        )
    }

    func testClampedOffsetAndScrimOpacity() {
        XCTAssertEqual(CatalogSwipeDismissPolicy.clampedOffset(translationX: -20, containerWidth: 390), 0)
        XCTAssertEqual(CatalogSwipeDismissPolicy.clampedOffset(translationX: 120, containerWidth: 390), 120)
        XCTAssertEqual(CatalogSwipeDismissPolicy.clampedOffset(translationX: 500, containerWidth: 390), 390)

        XCTAssertEqual(CatalogSwipeDismissPolicy.scrimOpacity(for: 0, containerWidth: 390), 0)
        let midOpacity = CatalogSwipeDismissPolicy.scrimOpacity(for: 195, containerWidth: 390)
        XCTAssertEqual(midOpacity, Double(CatalogSwipeDismissPolicy.maxScrimOpacity) * 0.5, accuracy: 0.0001)
        XCTAssertEqual(CatalogSwipeDismissPolicy.scrimOpacity(for: 390, containerWidth: 390), 0, accuracy: 0.0001)
    }

    func testShouldCompleteDismissThresholdFlickAndCancel() {
        let width: CGFloat = 390
        // 达到位移阈值（390 * 0.28 = 109.2）
        XCTAssertTrue(
            CatalogSwipeDismissPolicy.shouldCompleteDismiss(
                translationX: 112,
                velocityX: 40,
                containerWidth: width
            )
        )
        // 未达位移阈值且慢速松手：回弹取消
        XCTAssertFalse(
            CatalogSwipeDismissPolicy.shouldCompleteDismiss(
                translationX: 60,
                velocityX: 120,
                containerWidth: width
            )
        )
        // 快速右甩
        XCTAssertTrue(
            CatalogSwipeDismissPolicy.shouldCompleteDismiss(
                translationX: 30,
                velocityX: 720,
                containerWidth: width
            )
        )
        // 已拉过阈值但松手前明显向左回拉：取消退出
        XCTAssertFalse(
            CatalogSwipeDismissPolicy.shouldCompleteDismiss(
                translationX: 160,
                velocityX: -220,
                containerWidth: width
            )
        )
    }

    func testDismissThresholdClampsForSmallAndLargeScreens() {
        // 小屏不低于 88
        XCTAssertEqual(CatalogSwipeDismissPolicy.dismissThreshold(for: 280), 88)
        // iPad 不高于 140
        XCTAssertEqual(CatalogSwipeDismissPolicy.dismissThreshold(for: 1024), 140)
    }
}
