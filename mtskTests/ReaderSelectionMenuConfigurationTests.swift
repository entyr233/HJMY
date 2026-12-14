import UIKit
import XCTest
@testable import mtsk

final class ReaderSelectionMenuConfigurationTests: XCTestCase {
    func testDefaultConfigurationEnablesAllNineItemsInOriginalOrder() {
        let config = ReaderSelectionMenuConfiguration.default
        XCTAssertEqual(config.enabledItems, [
            .readFromHere,
            .copy,
            .underline,
            .share,
            .writeNote,
            .configureRole,
            .lookupDictionary,
            .filterContent,
            .searchInBook
        ])
        XCTAssertTrue(config.isDefault)
    }

    func testMinimumOneItemMustRemainEnabled() {
        var config = ReaderSelectionMenuConfiguration.default
        for item in ReaderSelectionMenuItem.allCases where item != .copy {
            XCTAssertTrue(config.setEnabled(false, for: item))
        }
        XCTAssertEqual(config.enabledItems, [.copy])
        XCTAssertFalse(config.canDisable(.copy))
        XCTAssertFalse(config.setEnabled(false, for: .copy))
        XCTAssertEqual(config.enabledItems, [.copy])
    }

    func testReorderAndPersistenceRoundTrip() {
        let suiteName = "ReaderSelectionMenuConfigurationTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Failed to create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var config = ReaderSelectionMenuConfiguration.default
        // 将「词典」(index 6) 移到首位，并关闭「分享」
        config.move(fromOffsets: IndexSet(integer: 6), toOffset: 0)
        XCTAssertTrue(config.setEnabled(false, for: .share))
        config.save(to: defaults)

        let loaded = ReaderSelectionMenuConfiguration.current(defaults: defaults)
        XCTAssertEqual(loaded, config)
        XCTAssertEqual(loaded.enabledItems.first, .lookupDictionary)
        XCTAssertFalse(loaded.isEnabled(.share))

        // 重置恢复默认
        var reset = loaded
        reset.resetToDefault()
        XCTAssertEqual(reset, .default)
    }

    func testDecodeNormalizesUnknownMissingAndAllDisabledEntries() {
        // 所有项都被置为 false，外加未知项与缺失项
        let json = """
        {
          "entries": [
            { "item": "unknown_future_item", "isEnabled": true },
            { "item": "copy", "isEnabled": false },
            { "item": "underline", "isEnabled": false }
          ]
        }
        """
        let decoded = ReaderSelectionMenuConfiguration.decoded(from: json)
        // 缺失项按默认补全为启用，未知项安全忽略，共 7 项
        XCTAssertEqual(decoded.entries.count, ReaderSelectionMenuItem.allCases.count)
        XCTAssertFalse(decoded.isEnabled(.copy))
        XCTAssertFalse(decoded.isEnabled(.underline))
        XCTAssertTrue(decoded.isEnabled(.readFromHere))

        // 显式全部 9 项均为 false 时，自动兜底保留第 1 项为启用
        let allFalseJSON = """
        {
          "entries": [
            { "item": "copy", "isEnabled": false },
            { "item": "readFromHere", "isEnabled": false },
            { "item": "underline", "isEnabled": false },
            { "item": "share", "isEnabled": false },
            { "item": "writeNote", "isEnabled": false },
            { "item": "configureRole", "isEnabled": false },
            { "item": "lookupDictionary", "isEnabled": false },
            { "item": "filterContent", "isEnabled": false },
            { "item": "searchInBook", "isEnabled": false }
          ]
        }
        """
        let allFalseDecoded = ReaderSelectionMenuConfiguration.decoded(from: allFalseJSON)
        XCTAssertEqual(allFalseDecoded.enabledItems, [.copy])
    }

    func testExistingAnnotationModeFiltersUnderlineAndPreservesOrder() {
        var config = ReaderSelectionMenuConfiguration.default
        config.move(fromOffsets: IndexSet(integer: 6), toOffset: 0) // lookupDictionary 移到最前
        config.setEnabled(false, for: .share)

        let annotation = ReaderTextAnnotationItem(
            id: "ann-1",
            chapterID: "ch-1",
            chapterIndex: 0,
            range: NSRange(location: 0, length: 5),
            style: .wave,
            color: .terracotta,
            hasNote: true
        )
        let resolved = config.resolvedItems(for: .existingAnnotation(annotation))
        XCTAssertEqual(resolved, [
            .lookupDictionary,
            .readFromHere,
            .copy,
            .writeNote,
            .configureRole,
            .filterContent,
            .searchInBook
        ])
        XCTAssertFalse(resolved.contains(.underline))
        XCTAssertEqual(ReaderSelectionMenuItem.writeNote.title(for: .existingAnnotation(annotation)), "改笔记")

        // 本地书过滤掉不支持的「搜索」，保留「净化」
        var localSupported = Set(ReaderSelectionMenuItem.allCases)
        localSupported.remove(.searchInBook)
        let localResolved = config.resolvedItems(for: .newSelection, supportedItems: localSupported)
        XCTAssertTrue(localResolved.contains(.filterContent))
        XCTAssertFalse(localResolved.contains(.searchInBook))
    }

    @MainActor
    func testSelectionMenuBarRendersSingleScrollableRowAndAdaptiveWidth() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let anchor = CGRect(x: 80, y: 260, width: 160, height: 24)
        let bar = ReaderSelectionMenuBar()

        // 1. 全部 9 项在 390pt 标准屏上一次性单行渲染（无翻页箭头），超出容器时允许横向滚动
        bar.present(
            mode: .newSelection,
            around: anchor,
            in: container,
            safeAreaInsets: .zero,
            configuration: .default
        )
        XCTAssertEqual(bar.renderedActionIdentifiers, [
            "reader.selection.listen",
            "reader.selection.copy",
            "reader.selection.underline",
            "reader.selection.share",
            "reader.selection.note",
            "reader.selection.role",
            "reader.selection.dict",
            "reader.selection.filter",
            "reader.selection.search"
        ])
        XCTAssertTrue(bar.isActionRowScrollable)
        XCTAssertTrue(bar.isStyleRowHidden)
        let fullWidth = bar.frame.width

        // 2. 只开启 2 项时，胶囊宽度应明显收缩自适应，且无需滚动
        var minimal = ReaderSelectionMenuConfiguration.default
        for item in ReaderSelectionMenuItem.allCases where item != .copy && item != .underline {
            minimal.setEnabled(false, for: item)
        }
        bar.present(
            mode: .newSelection,
            around: anchor,
            in: container,
            safeAreaInsets: .zero,
            configuration: minimal
        )
        XCTAssertEqual(bar.renderedActionIdentifiers, [
            "reader.selection.copy",
            "reader.selection.underline"
        ])
        XCTAssertFalse(bar.isActionRowScrollable)
        XCTAssertLessThan(bar.frame.width, fullWidth)

        // 3. 已有划线模式：即使只留「划线」，也固定保留「删划线」与样式条
        var onlyUnderline = ReaderSelectionMenuConfiguration.default
        for item in ReaderSelectionMenuItem.allCases where item != .underline {
            onlyUnderline.setEnabled(false, for: item)
        }
        let annotation = ReaderTextAnnotationItem(
            id: "ann-2",
            chapterID: "ch-1",
            chapterIndex: 0,
            range: NSRange(location: 2, length: 4),
            style: .underline,
            color: .cerulean,
            hasNote: false
        )
        bar.present(
            mode: .existingAnnotation(annotation),
            around: anchor,
            in: container,
            safeAreaInsets: .zero,
            configuration: onlyUnderline
        )
        XCTAssertEqual(bar.renderedActionIdentifiers, ["reader.selection.delete"])
        XCTAssertFalse(bar.isStyleRowHidden)
    }

    func testSelectionMenuSettingKeyRegisteredForBackup() {
        XCTAssertEqual(
            BackupConstants.settingKinds[ReaderSelectionMenuConfiguration.storageKey],
            .string
        )
    }
}
