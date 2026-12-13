import CoreText
import Foundation
import UIKit
import UniformTypeIdentifiers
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

    func testGlobalSchemeAppliesToAllBooksAndRestoresDefaultsWhenDisabled() async throws {
        let storeA = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeA.fontSize = 19
        storeA.lineSpacing = 9
        storeA.themeIndex = 3
        storeA.autoDarkMode = false
        storeA.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-a", systemIsDark: false))
        XCTAssertEqual(storeA.appearanceSchemeSummary, "默认")
        XCTAssertEqual(storeA.activeEditingScopeLabel, "默认设置")

        let rawDraft = try await storeA.editBookAppearance(using: library)
        var draft = try XCTUnwrap(rawDraft)
        XCTAssertEqual(draft.initialTab, .global)
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .system
        draft.globalProfile.day.themeIndex = 4
        draft.globalProfile.day.layout.fontSize = 24
        draft.globalProfile.night.themeIndex = 11
        draft.globalProfile.night.layout.fontSize = 28
        try await storeA.saveBookAppearance(draft)

        XCTAssertTrue(storeA.isGlobalAppearanceEnabled)
        XCTAssertFalse(storeA.isPerBookAppearanceEnabled)
        XCTAssertEqual(storeA.appearanceSchemeSummary, "全局方案")
        XCTAssertEqual(storeA.activeEditingScopeLabel, "全局白天方案")
        XCTAssertEqual(storeA.fontSize, 24)
        XCTAssertEqual(storeA.themeIndex, 4)

        // Saving global scheme must not overwrite standard defaults in UserDefaults.
        XCTAssertEqual(defaults.object(forKey: "tr_fontSize") as? Double, 19)
        XCTAssertEqual(defaults.integer(forKey: "reader.theme.index"), 3)
        XCTAssertFalse(defaults.bool(forKey: "tr_autoDarkModel"))

        // Another book in dark system appearance receives the global night variant automatically.
        let storeB = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeB.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-b", systemIsDark: true))
        XCTAssertTrue(storeB.isGlobalAppearanceEnabled)
        XCTAssertEqual(storeB.activeEditingScopeLabel, "全局夜间方案")
        XCTAssertEqual(storeB.fontSize, 28)
        XCTAssertEqual(storeB.themeIndex, 11)

        // Disabling global scheme restores original default settings cleanly.
        let rawDisable = try await storeA.editBookAppearance(using: library)
        var disableDraft = try XCTUnwrap(rawDisable)
        disableDraft.globalProfile.enabled = false
        try await storeA.saveBookAppearance(disableDraft)

        XCTAssertFalse(storeA.isGlobalAppearanceEnabled)
        XCTAssertEqual(storeA.appearanceSchemeSummary, "默认")
        XCTAssertEqual(storeA.fontSize, 19)
        XCTAssertEqual(storeA.lineSpacing, 9)
        XCTAssertEqual(storeA.themeIndex, 3)
        XCTAssertFalse(storeA.autoDarkMode)

        XCTAssertFalse(storeB.isGlobalAppearanceEnabled)
        XCTAssertEqual(storeB.fontSize, 19)
        XCTAssertEqual(storeB.themeIndex, 3)
    }

    func testPerBookOverrideTakesPrecedenceWithoutAffectingOtherBooks() async throws {
        let storeA = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeA.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-a", systemIsDark: false))

        let rawDraft = try await storeA.editBookAppearance(using: library)
        var draft = try XCTUnwrap(rawDraft)
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .day
        draft.globalProfile.day.layout.fontSize = 22
        draft.bookProfile.enabled = true
        draft.bookProfile.mode = .day
        draft.bookProfile.day.layout.fontSize = 30
        try await storeA.saveBookAppearance(draft)

        XCTAssertTrue(storeA.isPerBookAppearanceEnabled)
        XCTAssertEqual(storeA.appearanceSchemeSummary, "仅本书")
        XCTAssertEqual(storeA.activeEditingScopeLabel, "仅本书白天方案")
        XCTAssertEqual(storeA.fontSize, 30)

        // Editing per-book layout does not mutate global scheme.
        storeA.fontSize = 32
        XCTAssertEqual(storeA.fontSize, 32)

        let storeB = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        storeB.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-b", systemIsDark: false))
        XCTAssertTrue(storeB.isGlobalAppearanceEnabled)
        XCTAssertFalse(storeB.isPerBookAppearanceEnabled)
        XCTAssertEqual(storeB.fontSize, 22)

        // Disabling per-book override on book A falls back cleanly to the global scheme.
        let rawDraft2 = try await storeA.editBookAppearance(using: library)
        var draft2 = try XCTUnwrap(rawDraft2)
        XCTAssertEqual(draft2.initialTab, .book)
        draft2.bookProfile.enabled = false
        try await storeA.saveBookAppearance(draft2)

        XCTAssertFalse(storeA.isPerBookAppearanceEnabled)
        XCTAssertTrue(storeA.isGlobalAppearanceEnabled)
        XCTAssertEqual(storeA.fontSize, 22)
    }

    func testNewGlobalSchemeReadsLatestPersistedDefaultsInsteadOfStaleMemoryCache() async throws {
        // Simulate ReaderSettingsPage holding a long-lived ReaderPreferencesStore
        // while @AppStorage updates UserDefaults directly.
        let settingsStore = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        XCTAssertEqual(settingsStore.fontSize, 20)

        defaults.set(27.0, forKey: "tr_fontSize")
        defaults.set(15.0, forKey: "reader.line.spacing")
        defaults.set(22.0, forKey: "reader.typography.paragraphSpacing")
        defaults.set(0.0, forKey: "reader.typography.headIndentCharacters")
        defaults.set(0, forKey: "reader.alignment")
        defaults.set("PingFangSC-Regular", forKey: "tr_fontName")
        defaults.set(5, forKey: "reader.theme.index")

        let draft = try await settingsStore.editGlobalAppearance(using: library, systemIsDark: false)
        XCTAssertEqual(draft.globalProfile.day.layout.fontSize, 27)
        XCTAssertEqual(draft.globalProfile.day.layout.lineSpacing, 15)
        XCTAssertEqual(draft.globalProfile.day.layout.paragraphSpacing, 22)
        XCTAssertEqual(draft.globalProfile.day.layout.headIndentCharacters, 0)
        XCTAssertEqual(draft.globalProfile.day.layout.alignmentRaw, 0)
        XCTAssertEqual(draft.globalProfile.day.layout.fontName, "PingFangSC-Regular")
        XCTAssertEqual(draft.globalProfile.day.themeIndex, 5)
        XCTAssertEqual(draft.globalProfile.night.layout.fontSize, 27)
    }

    func testAutoDarkModeUnifiedControlDoesNotCrossOverwriteLayers() async throws {
        let store = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        store.autoDarkMode = true
        XCTAssertTrue(defaults.bool(forKey: "tr_autoDarkModel"))

        store.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-auto", systemIsDark: false))

        // Enable global scheme in fixed day mode: standardAutoDarkMode must remain true.
        let rawDraft = try await store.editBookAppearance(using: library)
        var draft = try XCTUnwrap(rawDraft)
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .day
        try await store.saveBookAppearance(draft)

        XCTAssertFalse(store.autoDarkMode)
        XCTAssertFalse(store.globalOrStandardAutoDarkMode)
        XCTAssertTrue(defaults.bool(forKey: "tr_autoDarkModel"))

        // Toggling autoDarkMode while global scheme is active flips global mode to .system.
        store.autoDarkMode = true
        XCTAssertTrue(store.autoDarkMode)
        XCTAssertTrue(store.globalOrStandardAutoDarkMode)

        // Toggling globalOrStandardAutoDarkMode off updates global mode without touching standard default.
        store.setGlobalOrStandardAutoDarkMode(false, systemIsDark: true)
        XCTAssertFalse(store.autoDarkMode)
        XCTAssertTrue(defaults.bool(forKey: "tr_autoDarkModel"))

        // Enable per-book scheme in .system mode: global stays non-system, standard stays true.
        let rawBookDraft = try await store.editBookAppearance(using: library)
        var bookDraft = try XCTUnwrap(rawBookDraft)
        bookDraft.bookProfile.enabled = true
        bookDraft.bookProfile.mode = .system
        try await store.saveBookAppearance(bookDraft)

        XCTAssertTrue(store.autoDarkMode)
        XCTAssertFalse(store.globalOrStandardAutoDarkMode)

        // Turning off autoDarkMode on per-book scheme only updates per-book mode.
        store.autoDarkMode = false
        XCTAssertFalse(store.autoDarkMode)
        XCTAssertTrue(defaults.bool(forKey: "tr_autoDarkModel"))

        // Disable both per-book and global schemes -> restores standardAutoDarkMode (true).
        let rawDisable = try await store.editBookAppearance(using: library)
        var disableDraft = try XCTUnwrap(rawDisable)
        disableDraft.bookProfile.enabled = false
        disableDraft.globalProfile.enabled = false
        try await store.saveBookAppearance(disableDraft)

        XCTAssertTrue(store.autoDarkMode)
        XCTAssertTrue(store.globalOrStandardAutoDarkMode)
    }

    func testUnboundOriginalPDFOrEPUBScopeIsIsolatedFromGlobalNovelScheme() async throws {
        let novelStore = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        novelStore.themeIndex = 0
        novelStore.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "novel-1", systemIsDark: false))

        let rawDraft = try await novelStore.editBookAppearance(using: library)
        var draft = try XCTUnwrap(rawDraft)
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .day
        draft.globalProfile.day.themeIndex = 4
        draft.globalProfile.night.themeIndex = 11
        draft.globalProfile.day.layout.fontSize = 25
        try await novelStore.saveBookAppearance(draft)

        // Simulate PDF original or EPUB original where bindBookAppearance(to: nil) is used.
        let originalReaderStore = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        originalReaderStore.bindBookAppearance(to: nil)

        XCTAssertFalse(originalReaderStore.isGlobalAppearanceEnabled)
        XCTAssertFalse(originalReaderStore.isBookAppearanceEnabled)
        XCTAssertNil(originalReaderStore.bookAppearanceIsDark)
        XCTAssertFalse(originalReaderStore.toggleBookAppearance())

        // Changing theme or dark mode on original PDF/EPUB must not mutate the global novel scheme.
        originalReaderStore.themeIndex = 11
        XCTAssertEqual(novelStore.themeIndex, 4)
        XCTAssertEqual(novelStore.fontSize, 25)
        XCTAssertEqual(novelStore.bookAppearanceIsDark, false)
    }

    func testGlobalAppearanceAndTitleParagraphSpacingBackupRoundTrip() async throws {
        let store = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        store.titleParagraphSpacing = 128
        store.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-backup", systemIsDark: false))

        let rawDraft = try await store.editBookAppearance(using: library)
        var draft = try XCTUnwrap(rawDraft)
        draft.globalProfile.enabled = true
        draft.globalProfile.mode = .system
        draft.globalProfile.day.themeIndex = 5
        draft.globalProfile.day.layout.fontSize = 23
        draft.globalProfile.night.themeIndex = 11
        draft.globalProfile.night.layout.fontSize = 26
        try await store.saveBookAppearance(draft)

        let records = try MeViewModel.collectBackupSettings(userDefaults: defaults)
        XCTAssertTrue(records.contains(where: { $0.key == ReaderPreferencesStore.globalAppearanceStorageKey && $0.kind == .string }))
        XCTAssertTrue(records.contains(where: { $0.key == "reader.typography.titleParagraphSpacing" && $0.kind == .double }))

        let encoded = try JSONEncoder().encode(records)
        let restoredSuite = "ReaderGlobalAppearanceTests.restored.\(UUID().uuidString)"
        let restoredDefaults = UserDefaults(suiteName: restoredSuite)!
        defer { restoredDefaults.removePersistentDomain(forName: restoredSuite) }

        let decoded = try JSONDecoder().decode([BackupSettingRecord].self, from: encoded)
        let validated = try BackupPackage.validatedSettings(decoded)
        try MeViewModel.applyBackupSettings(validated, userDefaults: restoredDefaults)

        let restoredStore = ReaderPreferencesStore(defaults: restoredDefaults, premiumGate: nil)
        XCTAssertTrue(restoredStore.hasEnabledGlobalAppearance)
        XCTAssertEqual(restoredStore.titleParagraphSpacing, 128)

        restoredStore.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-after-restore", systemIsDark: true))
        XCTAssertTrue(restoredStore.isGlobalAppearanceEnabled)
        XCTAssertEqual(restoredStore.themeIndex, 11)
        XCTAssertEqual(restoredStore.fontSize, 26)
    }

    func testCustomThemeDeletionReferenceScanAndCleanup() async throws {
        let customDay = try await library.addTheme(
            title: "晨雾米纸",
            imageData: nil,
            background: "F4EFE4",
            text: "222222",
            secondary: "666666"
        )
        let unusedTheme = try await library.addTheme(
            title: "未引用纯色",
            imageData: nil,
            background: "EEF2F5",
            text: "222222",
            secondary: "666666"
        )

        // Unreferenced custom theme can be deleted directly.
        XCTAssertFalse(library.themeReferences(for: unusedTheme).isReferenced)
        try library.deleteTheme(unusedTheme, selectedIndex: 0)
        XCTAssertFalse(library.themes.contains(where: { $0.id == unusedTheme.id }))

        // Reference customDay in default theme, global day scheme, and a per-book day scheme.
        let store = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        store.themeIndex = customDay.storageIndex
        store.bindBookAppearance(to: ReaderBookAppearanceScope(bookID: "book-ref", systemIsDark: false))

        let rawDraft = try await store.editBookAppearance(using: library)
        var draft = try XCTUnwrap(rawDraft)
        draft.globalProfile.enabled = true
        draft.globalProfile.day.themeIndex = customDay.storageIndex
        draft.bookProfile.enabled = true
        draft.bookProfile.day.themeIndex = customDay.storageIndex
        try await store.saveBookAppearance(draft)

        let report = library.themeReferences(for: customDay, selectedIndex: store.themeIndex)
        XCTAssertTrue(report.isReferenced)
        XCTAssertTrue(report.usesDefaultTheme)
        XCTAssertTrue(report.usesGlobalDay)
        XCTAssertFalse(report.usesGlobalNight)
        XCTAssertEqual(report.bookDayIDs, ["book-ref"])
        XCTAssertTrue(report.bookNightIDs.isEmpty)
        let descriptions = report.referenceDescriptions()
        XCTAssertTrue(descriptions.contains("默认背景"))
        XCTAssertTrue(descriptions.contains("全局白天方案"))
        XCTAssertTrue(descriptions.contains(where: { $0.contains("单书白天方案") && $0.contains("1 本书") }))

        // Direct deleteTheme rejects referenced themes.
        XCTAssertThrowsError(try library.deleteTheme(customDay, selectedIndex: store.themeIndex))
        XCTAssertTrue(library.themes.contains(where: { $0.id == customDay.id }))

        // Confirmed cleanup resets default/global/per-book references to fallback day theme and removes the theme.
        let cleared = try library.deleteThemeClearingReferences(customDay)
        XCTAssertEqual(cleared, report)
        XCTAssertFalse(library.themes.contains(where: { $0.id == customDay.id }))
        XCTAssertEqual(defaults.integer(forKey: ReaderPreferencesStore.themeIndexStorageKey), ReaderAppearanceLibrary.defaultDayFallbackThemeIndex)

        let updatedGlobal = try XCTUnwrap(
            ReaderPreferencesStore.decodeAppearanceProfile(defaults: defaults, key: ReaderPreferencesStore.globalAppearanceStorageKey)
        )
        XCTAssertEqual(updatedGlobal.day.themeIndex, ReaderAppearanceLibrary.defaultDayFallbackThemeIndex)

        let updatedBook = try XCTUnwrap(
            ReaderPreferencesStore.decodeAppearanceProfile(defaults: defaults, key: ReaderPreferencesStore.bookAppearanceStoragePrefix + "book-ref")
        )
        XCTAssertEqual(updatedBook.day.themeIndex, ReaderAppearanceLibrary.defaultDayFallbackThemeIndex)
        XCTAssertEqual(store.themeIndex, ReaderAppearanceLibrary.defaultDayFallbackThemeIndex)
    }

    func testTitleParagraphSpacingLimitsAndPaginationProtection() {
        XCTAssertEqual(ReaderTypographyLimits.defaultTitleParagraphSpacing, 14)
        XCTAssertEqual(ReaderTypographyLimits.titleParagraphSpacingStep, 1)
        XCTAssertEqual(ReaderTypographyLimits.titleParagraphSpacingSlider, 0...100)
        XCTAssertEqual(ReaderTypographyLimits.titleParagraphSpacingInput, 0...300)

        let store = ReaderPreferencesStore(defaults: defaults, premiumGate: nil)
        XCTAssertEqual(store.titleParagraphSpacing, 14)

        store.titleParagraphSpacing = 240
        XCTAssertEqual(store.titleParagraphSpacing, 240)

        store.titleParagraphSpacing = 999
        XCTAssertEqual(store.titleParagraphSpacing, 300)

        store.titleParagraphSpacing = -50
        XCTAssertEqual(store.titleParagraphSpacing, 0)

        XCTAssertEqual(ReaderTypographyLimits.safeTitleParagraphSpacing(.nan), 0)
        XCTAssertEqual(ReaderTypographyLimits.safeTitleParagraphSpacing(500), 300)
        XCTAssertEqual(ReaderTypographyLimits.safeTitleParagraphSpacing(300, availableHeight: 400), 180)

        // Large title paragraph spacing must never starve page 1 body text during pagination.
        let titleBlock = MTSKChapterTitleBlock.make(
            title: "第一章 标题段距上限保护",
            bodyFontSize: 20,
            style: MTSKChapterTitleStyle(paragraphSpacing: 300),
            width: 320
        )
        XCTAssertNotNil(titleBlock)
        let body = NSAttributedString(
            string: "正文第一段用于验证分页保护不会因为超大标题段距产生空白首页。",
            attributes: [.font: UIFont.systemFont(ofSize: 20)]
        )
        let fitted = titleBlock?.fitting(body: body, columnSize: CGSize(width: 320, height: 320), columnCount: 1)
        XCTAssertNotNil(fitted)
        if let fitted {
            XCTAssertLessThan(fitted.height, 320)
            XCTAssertGreaterThan(320 - fitted.height, 20)
        }
    }

    func testFontImportValidationMetadataAndWiFiLimit() async throws {
        // WiFi font transfer limit stays aligned with ReaderAppearanceLibrary (300 MB).
        XCTAssertEqual(LocalWiFiTransferKind.font.maximumFileBytes, ReaderAppearanceLibrary.maximumFontFileSize)
        XCTAssertEqual(ReaderAppearanceLibrary.maximumFontFileSize, 300 * 1024 * 1024)

        // Font file picker keeps .data open so fonts from WeChat/QQ/cloud drives are never greyed out.
        XCTAssertTrue(ReaderAppearanceImportTarget.font.contentTypes.contains(.data))

        // Header magic detection accepts TTF, OTF, and TTC and rejects non-font payloads.
        XCTAssertEqual(ReaderAppearanceLibrary.fontExtension(pathExtension: "ttf", data: Data([0, 1, 0, 0, 0, 12])), "ttf")
        XCTAssertEqual(ReaderAppearanceLibrary.fontExtension(pathExtension: "bin", data: Data("OTTO".utf8)), "otf")
        XCTAssertEqual(ReaderAppearanceLibrary.fontExtension(pathExtension: "ttc", data: Data("ttcf".utf8)), "ttc")
        XCTAssertEqual(ReaderAppearanceLibrary.fontExtension(pathExtension: "", data: Data("ttcf".utf8)), "ttc")
        XCTAssertNil(ReaderAppearanceLibrary.fontExtension(pathExtension: "ttf", data: Data("PK\u{03}\u{04}".utf8)))

        // Verify CoreText descriptor inspection works on real system font files including TTC collections.
        let probeNames = ["PingFangSC-Regular", "Helvetica", "Avenir-Book"]
        var systemFontURL: URL?
        for name in probeNames {
            let ctFont = CTFontCreateWithName(name as CFString, 20, nil)
            if let url = CTFontCopyAttribute(ctFont, kCTFontURLAttribute) as? URL,
               FileManager.default.fileExists(atPath: url.path) {
                systemFontURL = url
                break
            }
        }
        guard let sourceFontURL = systemFontURL else { return }

        let tempCopy = libraryDir.appendingPathComponent("probe.\(sourceFontURL.pathExtension.isEmpty ? "ttc" : sourceFontURL.pathExtension)")
        try FileManager.default.copyItem(at: sourceFontURL, to: tempCopy)
        defer { try? FileManager.default.removeItem(at: tempCopy) }

        let handle = try FileHandle(forReadingFrom: tempCopy)
        defer { try? handle.close() }
        let header = (try handle.read(upToCount: 512)) ?? Data()
        let detectedExt = try XCTUnwrap(ReaderAppearanceLibrary.fontExtension(pathExtension: tempCopy.pathExtension, data: header))
        let metadata = try ReaderAppearanceLibrary.inspectFontMetadata(at: tempCopy, ext: detectedExt)
        XCTAssertFalse(metadata.candidates.isEmpty)
        XCTAssertFalse(metadata.candidates[0].postScriptName.isEmpty)

        if PremiumGate.current?.allows(.customFonts) != false {
            let imported = try await library.importFont(tempCopy)
            XCTAssertTrue(library.fonts.contains(where: { $0.id == imported.id }))
            XCTAssertNotNil(UIFont(name: imported.postScriptName, size: 20))

            // Re-importing the same font with reusingExisting returns the existing record cleanly.
            let reused = try await library.importFont(tempCopy, reusingExisting: true)
            XCTAssertEqual(reused.id, imported.id)

            // Clean up imported record.
            try library.deleteFont(imported, selectedName: "")
            XCTAssertFalse(library.fonts.contains(where: { $0.id == imported.id }))
        }
    }

    func testClassicBookshelfCoverGridLayoutHasUniformSizesAndBalancedMargins() {
        for viewportWidth: CGFloat in [375, 393, 430] {
            let layout = BookshelfCoverGridLayout.resolve(
                viewportWidth: viewportWidth,
                appearance: .classic,
                isAccessibilitySize: false
            )
            XCTAssertEqual(layout.columnCount, 3)
            XCTAssertEqual(layout.preset.width, layout.itemWidth)
            XCTAssertEqual(layout.preset.height, layout.itemHeight)
            XCTAssertEqual(layout.cornerRadius, AppBookCoverPreset.shelfGrid.cornerRadius)

            // Total occupied width fills the available container cleanly (at most rounding remainder).
            let occupied = layout.horizontalInset * 2
                + CGFloat(layout.columnCount) * layout.itemWidth
                + CGFloat(layout.columnCount - 1) * layout.columnSpacing
            XCTAssertLessThanOrEqual(occupied, viewportWidth)
            XCTAssertLessThan(viewportWidth - occupied, CGFloat(layout.columnCount))

            // Preserves classic 96:134 cover aspect ratio uniformly across all columns.
            let ratio = layout.itemHeight / layout.itemWidth
            XCTAssertEqual(ratio, 134.0 / 96.0, accuracy: 0.03)
        }

        // Accessibility text sizes drop to 2 columns to prevent cramped covers.
        let accessibleLayout = BookshelfCoverGridLayout.resolve(
            viewportWidth: 393,
            appearance: .classic,
            isAccessibilitySize: true
        )
        XCTAssertEqual(accessibleLayout.columnCount, 2)

        // Wide screens expand columns automatically.
        let ipadLayout = BookshelfCoverGridLayout.resolve(
            viewportWidth: 820,
            appearance: .classic,
            isAccessibilitySize: false
        )
        XCTAssertGreaterThanOrEqual(ipadLayout.columnCount, 6)
    }
}
