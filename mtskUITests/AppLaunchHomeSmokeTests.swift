import XCTest

/// 启动冒烟测试：App 冷启动后必须能渲染出根界面，不得白屏 / 启动即崩。
///
/// 背景：改动书架首页（沉浸顶栏 + 底部 Dock）后，真机安装出现白屏、启动不了。
/// 这个测试在模拟器上冷启动 App，断言首页关键元素存在，并在失败时保留截图，
/// 让「白屏」能被 CI 立刻抓到，而不是等人工装包才发现。
final class AppLaunchHomeSmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // -ui-test-home-dock 让 App 以全新书架界面启动，确定性地覆盖 Dock 渲染路径。
        app.launchArguments = ["-ui-testing", "-ui-test-local-reading-fixture", "-ui-test-home-dock"]
        app.launchEnvironment["MTSK_UI_TEST_DATABASE"] = "mtsk-launch-\(UUID().uuidString).sqlite"
        app.launchInSimplifiedChinese()
    }

    override func tearDownWithError() throws {
        if testRun?.failureCount ?? 0 > 0 {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "Launch white screen failure"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        app.terminate()
    }

    /// 冷启动后 App 必须还在前台（启动即崩会直接失败），且根界面已渲染。
    @MainActor
    func testColdLaunchRendersHomeRootWithoutWhiteScreen() throws {
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 40),
            "App did not reach runningForeground after cold launch"
        )

        // 新首页（Dock）只在 iOS 26+ 渲染（对应 App 侧 HomeDockSettings.systemSupportsNewUI）。
        // 支持的模拟器上必须出现 Dock：缺失就是新首页回归（白屏或 Dock 未渲染），
        // 不能再拿旧抽屉/模式切换控件兜底，否则回归会被当成通过。
        if systemSupportsHomeDock {
            guard waitForHomeDock() else {
                attachScreenshot(named: "Home dock missing")
                XCTFail("Home dock did not render on iOS 26+ (white screen or new home UI regression)")
                return
            }
            return
        }

        // 系统本身不支持 Dock（iOS < 26）时，才回退到旧首页控件判断根界面已渲染。
        let rootAppeared = app.descendants(matching: .any)["root.drawer.button"].firstMatch.waitForExistence(timeout: 25)
            || app.descendants(matching: .any)["home.mode.picker"].firstMatch.waitForExistence(timeout: 10)

        XCTAssertTrue(
            rootAppeared,
            "Home root did not render: no drawer button, no mode picker (white screen?)"
        )
    }

    /// 全新书架界面打开时，底部 Dock 必须渲染出全部入口且不崩溃。
    @MainActor
    func testHomeDockRendersAllTabsWithoutCrash() throws {
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 40),
            "App did not reach runningForeground after cold launch"
        )

        // 只有系统确实不支持 Dock 时才跳过；支持的模拟器上 Dock 缺失就是回归，必须断言失败。
        guard systemSupportsHomeDock else {
            throw XCTSkip("Home dock requires iOS 26+; current system does not support the new home UI")
        }

        guard waitForHomeDock() else {
            attachScreenshot(named: "Home dock missing")
            XCTFail("Home dock not present on iOS 26+ (new home UI regression)")
            return
        }

        for identifier in ["home.dock.bookshelf", "home.dock.discover", "home.dock.search", "home.dock.add"] {
            XCTAssertTrue(
                app.descendants(matching: .any)[identifier].firstMatch.exists,
                "Missing dock item: \(identifier)"
            )
        }
    }

    /// Dock 是否已渲染：只认 Dock 容器 `home.dock`（HomeDockView 根节点，
    /// `.accessibilityElement(children: .contain)` + `accessibilityIdentifier("home.dock")`）。
    /// 不再回退到入口按钮：iOS 26+ 上容器标识缺失本身就是回归，必须让用例失败并留截图。
    @MainActor
    private func waitForHomeDock(timeout: TimeInterval = 25) -> Bool {
        app.descendants(matching: .any)["home.dock"].firstMatch.waitForExistence(timeout: timeout)
    }

    /// 当前系统是否支持新首页（底部 Dock）：与 App 侧 `HomeDockSettings.systemSupportsNewUI` 一致。
    private var systemSupportsHomeDock: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// 显式保留截图：断言失败时 tearDown 也会补一张，这里确保缺失现场一定留档。
    @MainActor
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
