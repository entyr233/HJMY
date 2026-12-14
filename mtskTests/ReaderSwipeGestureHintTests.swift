import CoreGraphics
import XCTest
@testable import mtsk

final class ReaderSwipeGestureHintTests: XCTestCase {
    func testSwipeHintDefaultsToEnabled() {
        let suiteName = "ReaderSwipeGestureHintTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Failed to create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(ReaderSwipeGestureConfiguration.isSwipeHintEnabled(defaults: defaults))

        defaults.set(false, forKey: ReaderSwipeGestureConfiguration.hintEnabledStorageKey)
        XCTAssertFalse(ReaderSwipeGestureConfiguration.isSwipeHintEnabled(defaults: defaults))

        defaults.set(true, forKey: ReaderSwipeGestureConfiguration.hintEnabledStorageKey)
        XCTAssertTrue(ReaderSwipeGestureConfiguration.isSwipeHintEnabled(defaults: defaults))
    }

    func testDynamicTitlesMatchActualRuntimeActions() {
        let dayUnbookmarked = ReaderSwipeActionContext(
            isBookmarked: false,
            isDarkMode: false,
            isMenuVisible: false,
            willPauseReadAloud: false,
            isReadAloudActive: false
        )
        XCTAssertEqual(ReaderSwipeGestureAction.toggleBookmark.dynamicTitle(in: dayUnbookmarked), "添加书签")
        XCTAssertEqual(ReaderSwipeGestureAction.toggleNightMode.dynamicTitle(in: dayUnbookmarked), "切换夜间模式")
        XCTAssertEqual(ReaderSwipeGestureAction.toggleMenu.dynamicTitle(in: dayUnbookmarked), "展开菜单")
        XCTAssertEqual(ReaderSwipeGestureAction.toggleReadAloud.dynamicTitle(in: dayUnbookmarked), "开始朗读")
        XCTAssertEqual(ReaderSwipeGestureAction.exitReader.dynamicTitle(in: dayUnbookmarked), "退出阅读")
        XCTAssertEqual(ReaderSwipeGestureAction.openCatalog.dynamicTitle(in: dayUnbookmarked), "打开目录")
        XCTAssertEqual(ReaderSwipeGestureAction.openSourceSwitch.dynamicTitle(in: dayUnbookmarked), "换源")

        let nightBookmarkedMenuOpen = ReaderSwipeActionContext(
            isBookmarked: true,
            isDarkMode: true,
            isMenuVisible: true,
            willPauseReadAloud: true,
            isReadAloudActive: true
        )
        XCTAssertEqual(ReaderSwipeGestureAction.toggleBookmark.dynamicTitle(in: nightBookmarkedMenuOpen), "删除书签")
        XCTAssertEqual(ReaderSwipeGestureAction.toggleNightMode.dynamicTitle(in: nightBookmarkedMenuOpen), "切换日间模式")
        XCTAssertEqual(ReaderSwipeGestureAction.toggleMenu.dynamicTitle(in: nightBookmarkedMenuOpen), "收起菜单")
        XCTAssertEqual(ReaderSwipeGestureAction.toggleReadAloud.dynamicTitle(in: nightBookmarkedMenuOpen), "暂停朗读")

        let onlineListening = ReaderSwipeActionContext(
            willPauseReadAloud: false,
            isReadAloudActive: true
        )
        XCTAssertEqual(ReaderSwipeGestureAction.toggleReadAloud.dynamicTitle(in: onlineListening), "打开听书")
    }

    func testCustomSwipeLiveHintProgressArmingAndCancel() {
        let config = ReaderSwipeGestureConfiguration(
            up: .exitReader,
            down: .toggleBookmark,
            left: .openSourceSwitch,
            right: .openCatalog
        )
        let unbookmarked = ReaderSwipeActionContext(isBookmarked: false)
        let bookmarked = ReaderSwipeActionContext(isBookmarked: true)

        // 下滑未达阈值：渐入，未 armed
        let partialDown = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .down,
            translation: CGPoint(x: 4, y: 28),
            configuration: config
        )
        XCTAssertNotNil(partialDown)
        XCTAssertEqual(partialDown?.progress ?? -1, 0.5, accuracy: 0.01)
        XCTAssertEqual(partialDown?.isArmed, false)
        XCTAssertEqual(partialDown?.displayText(in: unbookmarked), "下滑『添加书签』")
        XCTAssertLessThan(partialDown?.pillOpacity ?? 1, 1)

        // 下滑达到阈值：armed，文案切换「松手」，满不透明度
        let armedDown = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .down,
            translation: CGPoint(x: 4, y: 60),
            configuration: config
        )
        XCTAssertEqual(armedDown?.isArmed, true)
        XCTAssertEqual(armedDown?.pillOpacity, 1.0)
        XCTAssertEqual(armedDown?.displayText(in: unbookmarked), "松手『添加书签』")
        XCTAssertEqual(armedDown?.displayText(in: bookmarked), "松手『删除书签』")

        // 回拉至起点附近：隐藏提示（取消）
        let pulledBack = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .down,
            translation: CGPoint(x: 0, y: 1),
            configuration: config
        )
        XCTAssertNil(pulledBack)

        // 水平左滑 / 右滑也复用统一胶囊文案
        let armedLeft = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .left,
            translation: CGPoint(x: -64, y: 5),
            configuration: config
        )
        XCTAssertEqual(armedLeft?.isArmed, true)
        XCTAssertEqual(armedLeft?.displayText(in: unbookmarked), "松手『换源』")

        let partialRight = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .right,
            translation: CGPoint(x: 24, y: 2),
            configuration: config
        )
        XCTAssertEqual(partialRight?.isArmed, false)
        XCTAssertEqual(partialRight?.displayText(in: unbookmarked), "右滑『打开目录』")
    }

    func testSwipeUpExitLiveHintReusesExitThreshold() {
        let context = ReaderSwipeActionContext()

        let partial = ReaderSwipeUpExitPolicy.liveHintState(translation: CGPoint(x: 0, y: -36))
        XCTAssertNotNil(partial)
        XCTAssertEqual(partial?.direction, .up)
        XCTAssertEqual(partial?.action, .exitReader)
        XCTAssertEqual(partial?.progress ?? -1, 0.5, accuracy: 0.01)
        XCTAssertEqual(partial?.isArmed, false)
        XCTAssertEqual(partial?.displayText(in: context), "上滑『退出阅读』")

        let armed = ReaderSwipeUpExitPolicy.liveHintState(translation: CGPoint(x: 4, y: -76))
        XCTAssertEqual(armed?.isArmed, true)
        XCTAssertEqual(armed?.displayText(in: context), "松手『退出阅读』")

        // 斜向偏离退出角度时不应 armed
        let tooDiagonal = ReaderSwipeUpExitPolicy.liveHintState(translation: CGPoint(x: 70, y: -76))
        XCTAssertEqual(tooDiagonal?.isArmed, false)

        // 回拉过原点返回 nil
        XCTAssertNil(ReaderSwipeUpExitPolicy.liveHintState(translation: CGPoint(x: 0, y: 4)))
    }

    func testSwipeHintSettingKeyRegisteredForBackup() {
        XCTAssertEqual(
            BackupConstants.settingKinds[ReaderSwipeGestureConfiguration.hintEnabledStorageKey],
            .bool
        )
    }

    func testVisibleChromeDefaultRightSwipeExitLiveHint() {
        let chromeConfig = ReaderSwipeGestureConfiguration().resolvedForVisibleChrome()
        let context = ReaderSwipeActionContext(isMenuVisible: true)

        let partialRight = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .right,
            translation: CGPoint(x: 28, y: 2),
            configuration: chromeConfig
        )
        XCTAssertNotNil(partialRight)
        XCTAssertEqual(partialRight?.direction, .right)
        XCTAssertEqual(partialRight?.action, .exitReader)
        XCTAssertEqual(partialRight?.isArmed, false)
        XCTAssertEqual(partialRight?.displayText(in: context), "右滑『退出阅读』")

        let armedRight = ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .right,
            translation: CGPoint(x: 64, y: 4),
            configuration: chromeConfig
        )
        XCTAssertEqual(armedRight?.isArmed, true)
        XCTAssertEqual(armedRight?.displayText(in: context), "松手『退出阅读』")

        XCTAssertNil(ReaderSwipeGesturePolicy.liveHintState(
            lockedDirection: .right,
            translation: CGPoint(x: 1, y: 0),
            configuration: chromeConfig
        ))

        for direction in [ReaderSwipeDirection.left, .up, .down] {
            XCTAssertNil(ReaderSwipeGesturePolicy.liveHintState(
                lockedDirection: direction,
                translation: CGPoint(x: -64, y: -64),
                configuration: chromeConfig
            ))
        }
    }
}
