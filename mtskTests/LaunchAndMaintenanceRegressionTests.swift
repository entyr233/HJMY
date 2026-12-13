import Foundation
import XCTest
@testable import mtsk

final class LaunchAndMaintenanceRegressionTests: XCTestCase {
    @MainActor
    func testCoreSingletonsInitializeWithoutDeadlock() {
        let ttsProfiles = TTSProfileStore.shared
        let readAloudSession = ReadAloudSessionStore.shared
        let runtimeKindStore = BookRuntimeKindStore.shared
        let overrideStore = BookReadingModeOverrideStore.shared
        let confirmedStore = ConfirmedBookContentKindStore.shared
        let lastActualReadingStore = LastActualReadingStore.shared
        let appearanceLibrary = ReaderAppearanceLibrary.shared

        XCTAssertFalse(ttsProfiles.profiles.isEmpty)
        XCTAssertFalse(readAloudSession.activeProfile.name.isEmpty)
        XCTAssertNotNil(runtimeKindStore)
        XCTAssertNotNil(overrideStore)
        XCTAssertNotNil(confirmedStore)
        XCTAssertNotNil(lastActualReadingStore)
        XCTAssertFalse(appearanceLibrary.themeOptions.isEmpty)
    }

    func testRequestDescriptorCopyMethodsPreserveAllOtherFields() {
        let base = RequestDescriptor(
            url: "https://example.com/books/1",
            method: .post,
            headers: ["User-Agent": "TestAgent", "X-Token": "old"],
            queryItems: ["page": "2"],
            bodyParams: ["q": "abc"],
            bodyData: Data("payload".utf8),
            uploadType: "direct",
            uploadServerID: 7,
            uploadOrigin: "https://upload.example.com",
            binaryResponseMode: true,
            omitsBinaryResponseText: true,
            charset: "gbk",
            retryCount: 3,
            forbidCookie: true,
            verifiesAnonymousHTTP: true,
            forbidCache: true,
            allowsInsecureSSL: true,
            cacheTime: 60,
            sourceRegex: "chapter.*",
            useWebView: true,
            webViewHTML: "<html></html>",
            webViewJs: "document.title",
            webViewJsDelay: 1.5,
            webViewSkipUrls: ["ads.example.com"],
            webViewSkipUrlsUnless: ["cdn.example.com"],
            webViewFinishOnCommit: true,
            overrideURLRegex: "override",
            sourceConcurrencyKey: "src-key",
            cookieOwnerKey: "owner-a",
            concurrentRate: "1/1000",
            debugStage: "content",
            proxy: ProxyConfig(url: "http://127.0.0.1:8080"),
            timeout: 15,
            followRedirects: false,
            bodyJs: "result",
            dnsIp: "1.1.1.1"
        )

        let withOwner = base.withCookieOwnerKey("owner-b")
        XCTAssertEqual(withOwner.cookieOwnerKey, "owner-b")
        XCTAssertEqual(withOwner.timeout, 15)
        XCTAssertEqual(withOwner.headers, base.headers)
        XCTAssertEqual(withOwner.dnsIp, "1.1.1.1")
        XCTAssertEqual(withOwner.bodyJs, "result")
        XCTAssertEqual(withOwner.withCookieOwnerKey("owner-a"), base)

        let withClearedTimeout = base.withTimeout(nil)
        XCTAssertNil(withClearedTimeout.timeout)
        XCTAssertEqual(withClearedTimeout.cookieOwnerKey, "owner-a")
        XCTAssertEqual(withClearedTimeout.withTimeout(15), base)

        let merged = base.mergingHeaders([
            "x-token": "new",
            " Accept ": "application/json",
            "   ": "ignored"
        ])
        XCTAssertNil(merged.headers["X-Token"])
        XCTAssertEqual(merged.headers["x-token"], "new")
        XCTAssertEqual(merged.headers["User-Agent"], "TestAgent")
        XCTAssertEqual(merged.headers["Accept"], "application/json")
        XCTAssertEqual(merged.headers.count, 3)
        XCTAssertEqual(merged.timeout, 15)
        XCTAssertEqual(merged.cookieOwnerKey, "owner-a")
        XCTAssertEqual(base.mergingHeaders([:]), base)
    }

    func testWebDAVAutoSyncOutcomeBackgroundCompletionMapping() {
        XCTAssertTrue(MeViewModel.WebDAVAutoSyncOutcome.uploaded.backgroundTaskSucceeded)
        XCTAssertTrue(MeViewModel.WebDAVAutoSyncOutcome.skipped.backgroundTaskSucceeded)
        XCTAssertFalse(MeViewModel.WebDAVAutoSyncOutcome.failed.backgroundTaskSucceeded)
    }
}
