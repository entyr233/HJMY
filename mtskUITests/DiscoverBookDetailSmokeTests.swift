import XCTest

/// 发现页点书 → 详情页 的崩溃复现测试。
/// 背景：iOS 16 真机上从发现页/搜索页点书进详情页会闪退。此测试在 iOS 模拟器上
/// 走同一条导航链路：App 一旦崩溃，XCUITest 会直接失败并在日志里留下崩溃堆栈。
final class DiscoverBookDetailSmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-ui-test-discover-fixture"]
        app.launchEnvironment["MTSK_UI_TEST_DATABASE"] = "mtsk-discover-\(UUID().uuidString).sqlite"
        app.launchInSimplifiedChinese()
    }

    override func tearDownWithError() throws {
        if testRun?.failureCount ?? 0 > 0 {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "Book detail crash reproduction"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        app.terminate()
    }

    @MainActor
    func testDiscoverTapBookOpensDetailWithoutCrash() throws {
        let rootModePicker = app.descendants(matching: .any)["home.mode.picker"].firstMatch
        XCTAssertTrue(rootModePicker.waitForExistence(timeout: 10), "首页未加载")
        let discoverButton = rootModePicker.buttons["发现"]
        XCTAssertTrue(discoverButton.waitForExistence(timeout: 5), "首页模式切换里没有发现按钮")
        discoverButton.tap()

        let sourceButton = app.buttons["discover.source.ui-test-discover"]
        XCTAssertTrue(sourceButton.waitForExistence(timeout: 10), "发现页 fixture 书源未加载")

        let hero = app.descendants(matching: .any)["dengxia.discover.hero.0"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 10), "发现页没有可点击的书")
        hero.tap()

        let appeared = Self.waitForAnyDetailElement(in: app, timeout: 15)
        XCTAssertEqual(
            app.state, .runningForeground,
            "点击书籍后 App 已不在前台：疑似闪退（详见崩溃日志附件）"
        )
        XCTAssertTrue(appeared, "详情页元素未出现：push 失败或崩溃")

        // 二次进入：闪退有时在第二次 push 时才触发，返回后重进一次。
        let back = app.descendants(matching: .any)["detail.back.button"].firstMatch
        if back.waitForExistence(timeout: 5), back.isHittable {
            back.tap()
            XCTAssertTrue(hero.waitForExistence(timeout: 10), "返回发现页失败")
            hero.tap()
            _ = Self.waitForAnyDetailElement(in: app, timeout: 15)
            XCTAssertEqual(
                app.state, .runningForeground,
                "第二次进入详情页时 App 已不在前台：疑似闪退"
            )
        }
    }

    /// 详情页标识随外观主题不同而不同，任一出现即视为进入成功。
    private static func waitForAnyDetailElement(in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let identifiers = [
            "detail.yelan.title",
            "detail.startReading.button",
            "detail.catalog.button",
            "detail.back.button",
            "detail.switchSource.button",
        ]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for id in identifiers where app.descendants(matching: .any)[id].firstMatch.exists {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return false
    }
}
