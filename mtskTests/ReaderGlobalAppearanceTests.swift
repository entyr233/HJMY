import Foundation
import XCTest
@testable import mtsk

@MainActor
final class ReaderGlobalAppearanceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var libraryDir: URL!
    private var library: ReaderAppearanceLibrary!

    override func setUp() {
        super.setUp()
        suiteName = "ReaderGlobalAppearanceTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        libraryDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderGlobalAppearanceTests-\(UUID().uuidString)", isDirectory: true)
        library = ReaderAppearanceLibrary(directory: libraryDir, defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: libraryDir)
        library = nil
        libraryDir = nil
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testGlobalSchemeAppliesToAllBooksAndSwitchesByDayNight() async throws {
        let storeA = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeA.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-a", systemIsDark: false))
        XCTAssertEqual(storeA.appearanceSchemeSummary, "默认")

        var draft = try XCTUnwrap(try await storeA.editBookAppearance(using: library))
        XCTAssertEqual(draft.initialTab, .global)
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .system
        draft.globalProfile.day.layout.fontSize = 24
        draft.globalProfile.night.layout.fontSize = 28
        try await storeA.saveBookAppearance(draft)

        XCTAssertTrue(storeA.isGlobalAppearanceEnabled)
        XCTAssertFalse(storeA.isPerBookAppearanceEnabled)
        XCTAssertEqual(storeA.appearanceSchemeSummary, "全局方案")
        XCTAssertEqual(storeA.fontSize, 24)

        // Switch to another book in dark system appearance: global scheme applies automatically.
        let storeB = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeB.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-b", systemIsDark: true))
        XCTAssertTrue(storeB.isGlobalAppearanceEnabled)
        XCTAssertEqual(storeB.fontSize, 28)
    }

    func testPerBookOverrideTakesPrecedenceWithoutAffectingOtherBooks() async throws {
        let storeA = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeA.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-a", systemIsDark: false))

        var draft = try XCTUnwrap(try await storeA.editBookAppearance(using: library))
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .day
        draft.globalProfile.day.layout.fontSize = 22
        draft.bookProfile.enabled = true
        draft.bookProfile.mode = .day
        draft.bookProfile.day.layout.fontSize = 30
        try await storeA.saveBookAppearance(draft)

        XCTAssertTrue(storeA.isPerBookAppearanceEnabled)
        XCTAssertEqual(storeA.appearanceSchemeSummary, "仅本书")
        XCTAssertEqual(storeA.fontSize, 30)

        let storeB = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeB.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-b", systemIsDark: false))
        XCTAssertTrue(storeB.isGlobalAppearanceEnabled)
        XCTAssertFalse(storeB.isPerBookAppearanceEnabled)
        XCTAssertEqual(storeB.fontSize, 22)

        // Disabling per-book override on book A falls back cleanly to the global scheme.
        var draft2 = try XCTUnwrap(try await storeA.editBookAppearance(using: library))
        XCTAssertEqual(draft2.initialTab, .book)
        draft2.bookProfile.enabled = false
        try await storeA.saveBookAppearance(draft2)

        XCTAssertFalse(storeA.isPerBookAppearanceEnabled)
        XCTAssertTrue(storeA.isGlobalAppearanceEnabled)
        XCTAssertEqual(storeA.fontSize, 22)
    }
}
