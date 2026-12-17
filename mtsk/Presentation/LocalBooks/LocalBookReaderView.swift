import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import WebKit

struct LocalBookmarkNavigationTarget: Equatable {
    let chapterIndex: Int
    let pageIndex: Int
    let initialTextOffset: Int?

    var restoresTextOffset: Bool {
        initialTextOffset != nil
    }

    static func resolve(
        bookmark: BookmarkEntry,
        chapterIndex: Int,
        chapterText: String? = nil,
        usesOriginalEPUB: Bool
    ) -> LocalBookmarkNavigationTarget {
        let safePage = max(bookmark.pageIndex, 0)
        let resolvedOffset: Int?
        if usesOriginalEPUB || !bookmark.anchor.isResolved {
            resolvedOffset = nil
        } else if let chapterText, !chapterText.isEmpty {
            resolvedOffset = ReaderBookmarkController.textOffset(for: bookmark.anchor, in: chapterText)
                ?? max(bookmark.anchor.utf16Offset, 0)
        } else {
            resolvedOffset = max(bookmark.anchor.utf16Offset, 0)
        }
        return LocalBookmarkNavigationTarget(
            chapterIndex: chapterIndex,
            pageIndex: safePage,
            initialTextOffset: resolvedOffset
        )
    }
}

enum LocalBookFilteredContentResolver {
    static func resolve(
        text: String,
        anchors: [String: Int],
        filter: ReaderContentFilter,
        allowsFilter: Bool
    ) -> ReaderContentFilter.FilteredTextResult {
        guard allowsFilter, !text.isEmpty, filter.isActive else {
            return ReaderContentFilter.FilteredTextResult(text: text, anchors: anchors)
        }
        return filter.apply(to: text, mappingAnchors: anchors)
    }

    static func anchorOffset(
        forFragment fragment: String,
        in resolved: ReaderContentFilter.FilteredTextResult
    ) -> Int? {
        if let direct = resolved.anchors[fragment] {
            return direct
        }
        if let decoded = fragment.removingPercentEncoding,
           let mapped = resolved.anchors[decoded] {
            return mapped
        }
        return nil
    }

    static func shouldClearTargetPath(
        fragment: String,
        in resolved: ReaderContentFilter.FilteredTextResult,
        visiblePageOffset: Int,
        visiblePageUTF16Length: Int
    ) -> Bool {
        guard let anchor = anchorOffset(forFragment: fragment, in: resolved) else {
            return false
        }
        let span = max(1, visiblePageUTF16Length)
        return visiblePageOffset <= anchor && anchor < visiblePageOffset + span
    }
}

enum LocalBookReadingSessionPolicy {
    static func canTrack(
        isSceneActive: Bool,
        isViewVisible: Bool,
        isClosing: Bool,
        hasBlockingError: Bool,
        hasReadableContent: Bool
    ) -> Bool {
        isSceneActive && isViewVisible && !isClosing && !hasBlockingError && hasReadableContent
    }
}

struct LocalBookReadingSessionCoordinator {
    private(set) var handle: ReadingSessionTracker.Handle?
    private(set) var bookID: String?

    @MainActor
    mutating func sync(
        bookID: String,
        bookTitle: String,
        canTrack: Bool,
        tracker: ReadingSessionTracker = .shared
    ) {
        if let existingHandle = handle, self.bookID != bookID {
            self.handle = nil
            self.bookID = nil
            tracker.endImmediately(existingHandle)
        }
        if canTrack {
            if let handle {
                tracker.resume(handle)
            } else {
                self.bookID = bookID
                self.handle = tracker.begin(
                    bookID: bookID,
                    bookTitle: bookTitle,
                    mediaType: .local,
                    initiallyActive: true
                )
            }
        } else if let handle {
            tracker.pauseImmediately(handle)
        }
    }

    @MainActor
    func pause(tracker: ReadingSessionTracker = .shared) {
        if let handle {
            tracker.pauseImmediately(handle)
        }
    }

    @MainActor
    mutating func end(tracker: ReadingSessionTracker = .shared) {
        self.bookID = nil
        guard let handle else { return }
        self.handle = nil
        tracker.endImmediately(handle)
    }

    @MainActor
    mutating func endAndWait(tracker: ReadingSessionTracker = .shared) async {
        self.bookID = nil
        guard let handle else { return }
        self.handle = nil
        await tracker.end(handle)
    }
}

struct LocalBookReaderView: View {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.readerSystemColorScheme) private var readerSystemColorScheme
    @Environment(\.windowMetrics) private var windowMetrics
    let book: LocalBook
    @ObservedObject var library: LocalBookLibrary
    private let epubSpineLayout: EPUBPublicationParser.SpineLayout
    @EnvironmentObject private var container: DependencyContainer
    @StateObject private var speech = LocalBookSpeechController()
    @State private var listeningRequest: SpeechListeningRequest?
    @StateObject private var paging: LocalBookPagingStore
    @AppStorage private var prefersOriginalEPUB: Bool?
    @AppStorage private var pdfDisplayModeRaw: Int
    @State private var textOffset: Int?
    @State private var initialTextOffset: Int?
    @State private var jumpToLastPage = false
    @State private var localBookmarks: [BookmarkEntry] = []
    @State private var loadedLocalBookmarksBookID: String?
    @State private var isWritingLocalBookmark = false
    @State private var localBookmarkRevision = 0
    @State private var isBookmarked = false
    @State private var legacyProgress: Double?
    @State private var followsSpeech = true
    @State private var originalPresented = false
    @State private var tutorialPresented = false
    @State private var showsTapZoneEditor = false
    @AppStorage(ReaderLongPressSelectionPreference.storageKey) private var longPressSelectText = true
    @State private var showsSelectionMenuEditor = false
    @ObservedObject private var speechSession = ReadAloudSessionStore.shared
    @State private var readingSession = LocalBookReadingSessionCoordinator()
    @State private var isReaderVisible = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bookCloseAction) private var bookCloseAction
    @Environment(\.scenePhase) private var scenePhase
    @State private var chapter: Int
    @State private var progression: Double
    @StateObject private var preferences = ReaderPreferencesStore()
    @StateObject private var autoReadSession = ReaderAutoReadSession()
    @StateObject private var brightnessController = ReaderBrightnessController()
    @ObservedObject private var appearance = ReaderAppearanceLibrary.shared
    @State private var allowsDialogueHighlight = PremiumGate.current?.allows(.dialogueHighlight) ?? true
    @State private var appearanceManagerMode: ReaderAppearanceManagerMode?
    @State private var bookAppearanceDraft: ReaderBookAppearanceDraft?
    @State private var wallpaperPaywallFeature: PremiumFeature?
    @State private var wallpaperActionTask: Task<Void, Never>?
    @State private var showsChapterEditor = false
    @State private var catalogWasRebuilt = false
    @State private var appearanceMessage: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var barsVisible = false
    @State private var panel: Panel?
    @State private var swipeGestureHint: ReaderSwipeGestureHintState?
    @State private var didFireSwipeThresholdHaptic = false
    @State private var catalogReversed = false
    @State private var catalogSegment = 0
    @State private var catalogSearch = ""
    @State private var catalogChapters: [ChapterItem] = []
    @State private var contentFilterRevision = ReaderContentFilterSnapshot.shared.currentRevision
    private struct LocalSelectionFilterDraft: Identifiable {
        let id = UUID()
        let pattern: String
    }
    @State private var selectionFilterDraft: LocalSelectionFilterDraft?
    @State private var navigationRevision = 0
    @State private var visiblePage = 0
    @State private var visiblePageCount = 1
    @State private var currentPageUTF16Length = 1
    @State private var previousIdleTimer: Bool?
    private struct LocalTypographyEditorSession: Identifiable {
        let id = UUID()
        let context: ReaderLivePreviewContext
        let anchorChapter: Int
        let anchorTextOffset: Int?
    }

    private enum Panel { case contents, settings, fonts, theme, paging, interaction, more }
    @State private var typographyEditorSession: LocalTypographyEditorSession?
    @State private var pdf: PDFDocument?
    @State private var pdfOutline: [PDFOutlineRow] = []
    @State private var loadingError: String?
    @State private var webError: String?
    @State private var retryRevision = 0
    @State private var targetPath: String?
    @State private var resourcePath: String?
    @State private var originalResourcePath: String?
    @State private var originalPDFPageIndex: Int?
    @State private var originalTargetPath: String?
    @State private var originalImagePreview: LocalEPUBImageReference?
    @State private var originalImageGallery: [LocalEPUBImageReference] = []
    @State private var originalImageInToolbar: LocalEPUBImageReference?
    @State private var originalFootnote: LocalEPUBFootnote?
    @State private var nativeFootnote: LocalBookPublicationChapter.FootnoteData?
    @State private var pendingNativeFootnote: LocalBookPublicationChapter.FootnoteData?
    @State private var nativeTable: LocalBookPublicationChapter.TableData?
    @State private var deferredFootnoteLink: String?
    @State private var footnoteFocusRevision = 0
    @State private var originalLinkOrigin: OriginalLinkOrigin?
    @State private var isClosingEPUB = false
    @StateObject private var annotationController = ReaderAnnotationController()
    /// 划线导出 PR3：本地书阅读器没有现成的 .fileExporter，单独开一套（在线阅读器复用的是
    /// 整本导出已有的 readerExportDocument / isReaderExporterPresented）。
    @State private var annotationExportDocument: ReaderExportDocument?
    @State private var isAnnotationExporterPresented = false

    private struct OriginalLinkOrigin {
        let chapter: Int
        let progression: Double
        let resourcePath: String?
        let textOffset: Int?
    }

    private var annotationBookID: String {
        LocalBookReadAloudSource.bookID(for: book)
    }

    private var usesIsolatedOriginalLayout: Bool {
        usesPDFImageLayout || usesOriginalEPUB
    }

    private var bookAppearanceScope: ReaderBookAppearanceScope? {
        guard !usesIsolatedOriginalLayout else { return nil }
        return .init(bookID: annotationBookID, systemIsDark: effectiveReaderColorScheme == .dark)
    }

    private var effectiveReaderColorScheme: ColorScheme? {
        preferences.sessionAppearanceOverride ?? readerSystemColorScheme
    }

    init(book: LocalBook, library: LocalBookLibrary, epubSpineLayout: EPUBPublicationParser.SpineLayout,
         preloadedPaging: LocalBookPagingStore? = nil) {
        self.book = book
        self.library = library
        self.epubSpineLayout = epubSpineLayout
        _prefersOriginalEPUB = AppStorage(book.originalEPUBPreferenceKey)
        _pdfDisplayModeRaw = AppStorage(wrappedValue: LocalPDFDisplayMode.original.rawValue, book.pdfDisplayModePreferenceKey)
        _paging = StateObject(wrappedValue: preloadedPaging ?? LocalBookPagingStore(book: book))
        let epubResume = book.format == .epub ? LocalEPUBResumePosition(book: book, root: Self.contentRoot(for: book, in: library)) : nil
        let offset = epubResume == nil ? book.textOffset : epubResume?.textOffset
        let path = epubResume == nil ? book.lastResourcePath : epubResume?.path
        let progress = epubResume?.progression ?? book.progression
        let chapter = book.format == .pdf ? max(0, book.chapterIndex) : min(max(0, book.chapterIndex), max(0, book.chapters.count - 1))
        _textOffset = State(initialValue: book.format == .epub ? offset : (offset ?? 0))
        _initialTextOffset = State(initialValue: offset)
        _legacyProgress = State(initialValue: offset == nil && progress > 0 && book.format != .pdf ? progress : nil)
        _chapter = State(initialValue: epubResume?.chapter ?? chapter)
        _progression = State(initialValue: progress)
        _targetPath = State(initialValue: path)
        _resourcePath = State(initialValue: path)
        _originalTargetPath = State(initialValue: epubResume?.path)
    }
    private var usesOriginalEPUB: Bool {
        book.format == .epub && (prefersOriginalEPUB ?? epubSpineLayout.isEntirelyFixed)
    }
    private var pdfDisplayMode: LocalPDFDisplayMode {
        book.format == .pdf ? (LocalPDFDisplayMode(rawValue: pdfDisplayModeRaw) ?? .original) : .original
    }
    private var usesPDFReflow: Bool {
        book.format == .pdf && pdfDisplayMode == .reflow
    }
    private var usesPDFImageLayout: Bool { book.format == .pdf && !usesPDFReflow }
    private var originalEPUBURL: URL? {
        guard let path = originalTargetPath ?? book.chapters[safeLocal: chapter]?.path else { return nil }
        return try? LocalBookFiles.resource(path, in: root)
    }
    private var showsFixedEPUBPage: Bool {
        guard usesOriginalEPUB, let url = originalEPUBURL else { return false }
        return epubSpineLayout[url] == .fixed
    }
    private var usesPageControls: Bool { book.format == .pdf || showsFixedEPUBPage }
    private var locationKey: String { "\(chapter):\(textOffset.map(String.init) ?? ""):\(progression):\(resourcePath ?? ""):\(pdf != nil)" }
    private var chapterCount: Int { book.format == .pdf ? (pdf?.pageCount ?? 0) : book.chapters.count }
    private var root: URL { Self.contentRoot(for: book, in: library) }

    static func contentRoot(for book: LocalBook, in library: LocalBookLibrary) -> URL {
        library.rootURL.appendingPathComponent(book.id, isDirectory: true).appendingPathComponent("contents", isDirectory: true)
    }

    private var theme: ReaderThemeOption {
        appearance.readingTheme(for: preferences, systemScheme: usesPDFImageLayout ? nil : effectiveReaderColorScheme)
    }
    private var title: String {
        usesPageControls ? "第 \(chapter + 1) 页" : (book.chapters[safeLocal: chapter]?.title ?? book.title)
    }
    private var bookProgress: Double {
        usesPageControls ? Double(chapter) / Double(max(chapterCount - 1, 1)) :
            (Double(chapter) + progression) / Double(max(chapterCount, 1))
    }
    @State private var viewportSafeAreaInsets = EdgeInsets()
    @State private var hasMeasuredViewport = false

    private var readerViewport: some View {
        GeometryReader { geometry in
            let safeTop = geometry.safeAreaInsets.top
            let safeBottom = geometry.safeAreaInsets.bottom
            let chromeVisible = barsVisible && panel == nil
            let topBarHeight = safeTop + ReadingChromeStyle.topBarHeight
            let bottomBarHeight = safeBottom + ReadingChromeStyle.stepperHeight + ReadingChromeStyle.toolbarHeight
            ZStack {
                theme.fallbackBackgroundColor.ignoresSafeArea()
                ReaderThemeTextureView(theme: theme).ignoresSafeArea()
                if usesOriginalEPUB {
                    originalEPUBContent
                } else {
                    // The native engine applies its own viewport insets.
                    readerContent.ignoresSafeArea()
                }
                if !usesOriginalEPUB && preferences.turnPageType == 3 && !barsVisible && panel == nil {
                    TimelineView(.everyMinute) { context in
                        let chapterPageText = usesPageControls
                            ? ReaderPageInfoText.chapterPage(pageIndex: chapter, totalPages: max(chapterCount, 1))
                            : ReaderPageInfoText.chapterPage(pageIndex: visiblePage, totalPages: max(visiblePageCount, 1))
                        let bookProgressText = String(format: "%.1f%%", min(max(bookProgress, 0), 1) * 100)
                        let snapshot = ReaderPageInfoSnapshot(
                            clockText: ReaderPageInfoText.clock(context.date),
                            batteryLevel: UIDevice.current.batteryLevel >= 0 ? UIDevice.current.batteryLevel : nil
                        )
                        ReaderScrollPageInfoOverlay(
                            chapterTitle: title,
                            chapterPageText: chapterPageText,
                            bookProgressText: bookProgressText,
                            visibility: preferences.pageInfoVisibility,
                            widgetInsets: preferences.widgetInsets,
                            snapshot: snapshot,
                            safeAreaInsets: UIEdgeInsets(
                                top: viewportSafeAreaInsets.top,
                                left: viewportSafeAreaInsets.leading,
                                bottom: viewportSafeAreaInsets.bottom,
                                right: viewportSafeAreaInsets.trailing
                            ),
                            fontSize: CGFloat(preferences.fontSize),
                            textColor: theme.subTextColor
                        )
                    }
                }
                if barsVisible && panel == nil {
                    TextReaderChromeSurface(
                        allowsRightSwipeExit: !isClosingEPUB,
                        onHideChrome: { setBars(false) },
                        onSwipeHintChange: updateSwipeGestureHint,
                        onExitReader: handleChromeRightSwipeExit
                    )
                }
                if !usesOriginalEPUB && !barsVisible && panel == nil {
                    ReaderAutoReadControls(session: autoReadSession, onStart: startAutoRead)
                        .padding(.bottom, localDynamicFooterClearance(viewportWidth: geometry.size.width, safeBottom: safeBottom))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                VStack(spacing: 0) {
                    topBar.padding(.leading, geometry.safeAreaInsets.leading)
                        .padding(.trailing, geometry.safeAreaInsets.trailing).padding(.top, safeTop).background(ReadingChromeStyle.background)
                        .offset(y: chromeVisible || reduceMotion ? 0 : -topBarHeight)
                        .opacity(chromeVisible ? 1 : 0)
                        .animation(AppMotion.panel(reduceMotion: reduceMotion), value: chromeVisible)
                    Spacer()
                    VStack(spacing: 0) {
                        ReaderBottomChapterStepper(canGoPrevious: chapter > 0, canGoNext: chapter + 1 < chapterCount,
                            progress: usesPageControls ? bookProgress : progression,
                            currentPage: usesPageControls ? chapter : visiblePage,
                            totalPages: usesPageControls ? chapterCount : visiblePageCount,
                            onPrevious: { changeChapter(-1) }, onNext: { changeChapter(1) }, onScrub: seek,
                            previousTitle: usesPageControls ? "上一页" : "上一章",
                            nextTitle: usesPageControls ? "下一页" : "下一章")
                        ReaderBottomToolbar(items: [
                            .init(id: "catalog", title: "目录", assetName: "target_mulu", selectedAssetName: "target_mulu_hl", isSelected: false) { open(.contents) },
                            .init(id: "settings", title: "设置", assetName: "target_zihao", selectedAssetName: "target_zihao_hl", isSelected: false) { open(.settings) }
                        ], accent: ReadingChromeStyle.accent, animation: AppMotion.panel(reduceMotion: reduceMotion))
                    }
                    .frame(height: ReadingChromeStyle.stepperHeight + ReadingChromeStyle.toolbarHeight)
                    .padding(.leading, geometry.safeAreaInsets.leading)
                    .padding(.trailing, geometry.safeAreaInsets.trailing)
                    .padding(.bottom, safeBottom).background(ReadingChromeStyle.background)
                    .offset(y: chromeVisible || reduceMotion ? 0 : bottomBarHeight)
                    .opacity(chromeVisible ? 1 : 0)
                    .animation(AppMotion.panel(reduceMotion: reduceMotion), value: chromeVisible)
                }.ignoresSafeArea()
                .allowsHitTesting(chromeVisible)
                .accessibilityHidden(!chromeVisible)
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        VStack(spacing: AppSpacing.large) {
                            if !usesOriginalEPUB {
                                ReaderFloatingCircleButton(systemImage: "headphones",
                                    accessibilityLabel: speechSession.readAloudBookID == LocalBookReadAloudSource.bookID(for: book) && speechSession.isPlaying ? "听书中" : "听书",
                                    action: { chooseListeningMode() })
                                    .accessibilityIdentifier("reader.floating.listen")
                                    .disabled(speech.isStarting || chapterCount == 0)
                                    .contextMenu {
                                        Button("从当前位置听", systemImage: "headphones") { chooseListeningMode(fromCurrentChapter: true) }
                                    }
                            }
                            ReaderFloatingCircleButton(systemImage: theme.isDark ? "sun.max" : "moon.stars",
                                accessibilityLabel: theme.isDark ? "白天模式" : "夜间模式", action: toggleNight)
                        }
                    }
                }.padding(.trailing, AppSpacing.compact).padding(.bottom, ReadingChromeStyle.stepperHeight + ReadingChromeStyle.toolbarHeight + 18)
                .offset(x: chromeVisible || reduceMotion ? 0 : 60)
                .opacity(chromeVisible ? 1 : 0)
                .animation(AppMotion.panel(reduceMotion: reduceMotion), value: chromeVisible)
                .allowsHitTesting(chromeVisible)
                .accessibilityHidden(!chromeVisible)
                if usesOriginalEPUB && originalLinkOrigin != nil && panel == nil {
                    ReaderFloatingCircleButton(systemImage: "arrow.uturn.backward", accessibilityLabel: "返回原处",
                        action: returnFromOriginalLink)
                        .accessibilityIdentifier("local.reader.original.return")
                        .padding(.leading, AppSpacing.compact)
                        .padding(.bottom, chromeVisible ? ReadingChromeStyle.stepperHeight + ReadingChromeStyle.toolbarHeight + 18 : AppSpacing.standard)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                if panel == .contents {
                    ReaderCatalogSwipeDismissContainer(
                        isEnabled: panel == .contents,
                        onDismissCompleted: finishInteractiveCatalogDismissToReading
                    ) {
                        catalog
                            .environment(\.colorScheme, theme.isDark ? .dark : .light)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .transition(.appMove(edge: .leading))
                } else if let panel {
                    Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { closePanel() }
                    VStack(spacing: 0) {
                        panelHeader(panel)
                        ScrollView { panelContent(panel) }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: panelHeight(for: panel, viewportHeight: geometry.size.height))
                    .padding(.bottom, safeBottom)
                    .modifier(InkPanelCardShell())
                    .accessibilityIdentifier("local.reader.panel")
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .transition(.appMove(edge: .bottom))
                }
                ReaderSwipeGestureHintOverlay(
                    hint: swipeGestureHint,
                    context: currentSwipeActionContext,
                    topInset: safeTop,
                    isDarkTheme: theme.isDark,
                    onThresholdHaptic: {
                        didFireSwipeThresholdHaptic = true
                    }
                )
            }
        }
    }

    private var readerWithLifecycle: some View {
        readerViewport
            .environment(\.colorScheme, AppSkinBehavior.active.readerFollowsThemeColorScheme ? (theme.isDark ? .dark : .light) : inheritedColorScheme)
        .readerSystemStatusBar(
            followsSystemAppearance: preferences.autoDarkMode && !usesPDFImageLayout,
            isFullPlayerPresented: speech.isPlayerPresented,
            menuVisible: barsVisible || panel != nil,
            backgroundColor: theme.fallbackBackgroundColor
        )
        .readerPersistentOverlaysHidden(preferences.autoHideHomeIndicator && !barsVisible && panel == nil)
        .task(id: bookAppearanceScope) { preferences.bindBookAppearance(to: bookAppearanceScope) }
        .onChangeCompat(of: usesPDFImageLayout) { isPDFOriginal in
            if isPDFOriginal {
                preferences.clearSessionAppearanceOverride()
            }
        }
        .onChangeCompat(of: readerSystemColorScheme) { _ in
            preferences.clearSessionAppearanceOverride()
        }
        .onAppear {
            ReaderLongPressSelectionPreference.migrateLegacyTrialKeyIfNeeded()
            UIDevice.current.isBatteryMonitoringEnabled = true
            if previousIdleTimer == nil {
                previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
            }
            UIApplication.shared.isIdleTimerDisabled = preferences.keepScreenOn || autoReadSession.phase.isAdvancing
            isReaderVisible = true
            brightnessController.activate(scenePhase: scenePhase)
            syncLocalReadingSession()
        }
        .onChangeCompat(of: book.id) { _ in
            endLocalReadingSession()
            syncLocalReadingSession()
        }
        .onChangeCompat(of: loadingError) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: webError) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: paging.error) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: isCurrentNativeContentReady) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: usesOriginalEPUB) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: isClosingEPUB) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: typographyEditorSession != nil) { _ in syncLocalReadingSession() }
        .onChangeCompat(of: preferences.keepScreenOn) {
            UIApplication.shared.isIdleTimerDisabled = $0 || autoReadSession.phase.isAdvancing
        }
        .onChangeCompat(of: autoReadSession.phase.isAdvancing) { advancing in
            UIApplication.shared.isIdleTimerDisabled = preferences.keepScreenOn || advancing
        }
        .onChangeCompat(of: preferences.turnPageType) { autoReadSession.readingModeChanged(to: $0) }
        .onAppear { catalogChapters = makeCatalogChapters() }
        .task(id: book.id) {
            await annotationController.load(bookID: annotationBookID, repository: container.bookAnnotationRepository)
            await loadLocalBookmarks()
        }
        .onChangeCompat(of: chapter) { _ in
            syncLocalBookmarkStatus()
        }
        .onChangeCompat(of: visiblePage) { _ in
            syncLocalBookmarkStatus()
        }
        .onChangeCompat(of: panel == .contents) { isCatalogOpen in
            if isCatalogOpen && book.format != .pdf {
                Task { await loadLocalBookmarks() }
            }
        }
        .onChangeCompat(of: pdf != nil) { _ in
            catalogChapters = makeCatalogChapters()
            syncLocalReadingSession()
        }
        .task(id: retryRevision) {
            guard book.format == .pdf else { return }
            let url = LocalBookFiles.directory(book.id).appendingPathComponent("original.pdf")
            let document = await Task.detached(priority: .userInitiated) { PDFDocument(url: url) }.value
            if let document, !document.isLocked, document.pageCount > 0 {
                pdf = document
                pdfOutline = Self.outlineRows(document)
                chapter = min(chapter, document.pageCount - 1)
            } else { loadingError = "PDF 无法打开，请重新导入。" }
            syncLocalReadingSession()
        }
        .task(id: "\(chapter):\(chapterCount):\(retryRevision):\(preferences.fanjianMode):\(navigationRevision):\(usesOriginalEPUB):\(pdfDisplayModeRaw)") {
            guard !usesOriginalEPUB, chapterCount > 0 else { return }
            let index = chapter, revision = navigationRevision, target = targetPath
            await paging.load(
                index: index,
                count: chapterCount,
                transform: ReadAloudTextTransform(rawValue: preferences.fanjianMode) ?? .original,
                pdfDisplayMode: pdfDisplayMode
            )
            syncLocalReadingSession()
            guard book.format != .epub, !Task.isCancelled, chapter == index, navigationRevision == revision, targetPath == target,
                  let target, let url = try? LocalBookFiles.resource(target, in: root), let fragment = url.fragment,
                  let chapterContent = paging.chapters[index],
                  let offset = chapterContent.anchors[fragment] ?? fragment.removingPercentEncoding.flatMap({ chapterContent.anchors[$0] }),
                  initialTextOffset != offset else { return }
            initialTextOffset = offset; textOffset = offset; navigationRevision += 1
        }
        .modifier(ReaderSafeAreaObserver(insets: $viewportSafeAreaInsets, hasMeasured: $hasMeasuredViewport))
        .onChangeCompat(of: speechSession.activeSpeechPosition) { position in
            guard !usesOriginalEPUB, followsSpeech, let position, position.bookID == LocalBookReadAloudSource.bookID(for: book),
                  (0..<chapterCount).contains(position.chapterIndex), position.chapterIndex != chapter else { return }
            goToChapter(position.chapterIndex, offset: usesPDFImageLayout ? 0 : position.range.location)
        }
    }

    private var readerWithContentSheets: some View {
        readerWithLifecycle
            .alert("字体与背景", isPresented: Binding(get: { appearanceMessage != nil }, set: { if !$0 { appearanceMessage = nil } })) {
            Button("确定", role: .cancel) { appearanceMessage = nil }
        } message: { Text(appearanceMessage ?? "") }
        .premiumPaywallSheet(feature: $wallpaperPaywallFeature)
        .sheet(item: $appearanceManagerMode) { mode in
            ReaderAppearanceManager(fontName: $preferences.fontName, themeIndex: $preferences.themeIndex,
                                    mode: mode)
                .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(item: $bookAppearanceDraft) { draft in
            ReaderBookAppearanceEditor(draft: draft, preferences: preferences, appearance: appearance)
                .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(isPresented: $showsChapterEditor) {
            LocalTXTChapterEditor(book: book, library: library) {
                catalogWasRebuilt = true
                dismiss()
            }
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(isPresented: $originalPresented, onDismiss: { originalResourcePath = nil; originalPDFPageIndex = nil; webError = nil }) {
            CompatibleNavigationRoot {
                if #available(iOS 16.0, *) {
                    originalContent
                        .navigationTitle(originalSheetTitle).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { originalPresented = false }
                            }
                            if book.format != .pdf, !usesOriginalEPUB, chapterCount > 0 {
                                ToolbarItemGroup(placement: .bottomBar) {
                                    Button {
                                        stepOriginalChapter(-1)
                                    } label: {
                                        Label("上一章", systemImage: "chevron.left")
                                    }
                                    .disabled(originalResourcePath == nil && chapter <= 0)
                                    .accessibilityIdentifier("local.original.prevChapter")

                                    Spacer()
                                    Text(originalResourcePath == nil ? "\(chapter + 1) / \(chapterCount)" : "原书浏览")
                                        .font(.footnote.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()

                                    Button {
                                        stepOriginalChapter(1)
                                    } label: {
                                        Label("下一章", systemImage: "chevron.right")
                                    }
                                    .disabled(originalResourcePath == nil && chapter >= chapterCount - 1)
                                    .accessibilityIdentifier("local.original.nextChapter")
                                }
                            }
                        }
                } else {
                    originalContent
                        .navigationTitle(originalSheetTitle).navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { originalPresented = false }
                            }
                            ToolbarItemGroup(placement: .bottomBar) {
                                if book.format != .pdf, !usesOriginalEPUB, chapterCount > 0 {
                                    Button {
                                        stepOriginalChapter(-1)
                                    } label: {
                                        Label("上一章", systemImage: "chevron.left")
                                    }
                                    .disabled(originalResourcePath == nil && chapter <= 0)
                                    .accessibilityIdentifier("local.original.prevChapter")

                                    Spacer()
                                    Text(originalResourcePath == nil ? "\(chapter + 1) / \(chapterCount)" : "原书浏览")
                                        .font(.footnote.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()

                                    Button {
                                        stepOriginalChapter(1)
                                    } label: {
                                        Label("下一章", systemImage: "chevron.right")
                                    }
                                    .disabled(originalResourcePath == nil && chapter >= chapterCount - 1)
                                    .accessibilityIdentifier("local.original.nextChapter")
                                }
                            }
                        }
                }
            }
        }
        .sheet(item: $originalFootnote, onDismiss: finishOriginalFootnote) { footnote in
            LocalEPUBFootnoteSheet(
                footnote: footnote,
                root: root,
                style: LocalPublicationStyle(preferences: preferences, theme: theme, preservesPublisherStyles: true),
                background: theme.fallbackBackgroundColor,
                onClose: { originalFootnote = nil },
                onOpenLink: { path in
                    deferredFootnoteLink = path
                    originalFootnote = nil
                }
            )
        }
        .task(id: pendingNativeFootnote) {
            guard let note = pendingNativeFootnote else { return }
            let revision = navigationRevision
            let resolved = await paging.resolveFootnote(note)
            guard !Task.isCancelled, pendingNativeFootnote == note else { return }
            pendingNativeFootnote = nil
            guard navigationRevision == revision, !usesOriginalEPUB else { return }
            if let resolved { nativeFootnote = resolved }
            else { followOriginalLink(note.targetPath) }
        }
        .sheet(item: $nativeFootnote, onDismiss: finishOriginalFootnote) { footnote in
            CompatibleNavigationRoot {
                ScrollView {
                    Text(footnote.body ?? "")
                        .appFont(size: 16)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
                .navigationTitle(footnote.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if footnote.canNavigate {
                            Button("跳转原处") {
                                deferredFootnoteLink = footnote.targetPath
                                nativeFootnote = nil
                            }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { nativeFootnote = nil }
                            .accessibilityIdentifier("local.reader.footnote.close")
                    }
                }
            }
        }
        .sheet(item: $nativeTable) { table in
            LocalEPUBTableSheet(table: table)
        }
        .fullScreenCover(item: $originalImagePreview, onDismiss: { originalImageGallery = [] }) { image in
            LocalEPUBImagePreview(image: image, gallery: originalImageGallery, background: theme.fallbackBackgroundColor)
        }
        .onChangeCompat(of: navigationRevision) { _ in originalImageInToolbar = nil }
        .alert("翻页区域", isPresented: $tutorialPresented) {
            Button("知道了", role: .cancel) {}
        } message: { Text("轻触中间显示工具栏，展开时可点左上角返回或直接右滑退出。正文四向滑动可在「设置 → 交互」中自定义。") }
        .sheet(isPresented: $showsTapZoneEditor) {
            ReaderTapZoneEditor(
                onBackToInteraction: {
                    showsTapZoneEditor = false
                    open(.interaction)
                }
            )
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(item: $selectionFilterDraft) { draft in
            ReaderFilterRuleEditorSheet(
                initialRule: nil,
                currentBook: localFilterBookScope,
                prefilledPattern: draft.pattern,
                defaultToCurrentBook: true
            ) { rule in
                let saved = ReaderContentFilterStore.shared.update { config in
                    config.rules.insert(rule, at: 0)
                }
                if saved {
                    contentFilterRevision = ReaderContentFilterSnapshot.shared.currentRevision
                    annotationController.notify("已添加净化规则")
                } else {
                    annotationController.notify("规则数量已达上限")
                }
            }
        }
        .sheet(isPresented: $showsSelectionMenuEditor) {
            CompatibleNavigationRoot {
                ReaderSelectionMenuEditorView(
                    showsDoneButton: true,
                    supportedItems: supportedLocalSelectionMenuItems,
                    onBackToInteraction: {
                        showsSelectionMenuEditor = false
                        open(.interaction)
                    }
                )
            }
        }
    }

    var body: some View {
        readerWithContentSheets
            .task(id: locationKey) {
            guard !catalogWasRebuilt else { return }
            guard book.format != .pdf || pdf != nil else { return }
            do { try await Task.sleep(nanoseconds: 800_000_000) }
            catch { return }
            guard !catalogWasRebuilt else { return }
            await library.saveProgress(id: book.id, chapter: chapter, progression: progression, resourcePath: resourcePath, textOffset: textOffset)
        }
        .onDisappear {
            // 全屏排版编辑器弹出时会触发底层阅读页的 onDisappear，此时暂停计时但不终止阅读态或取消任务（自动阅读已在 openTypographyEditor 中暂停）。
            guard typographyEditorSession == nil else {
                pauseLocalReadingSession()
                return
            }
            isReaderVisible = false
            endLocalReadingSession()
            autoReadSession.end()
            wallpaperActionTask?.cancel()
            if !isClosingEPUB { save() }
            speech.cancelPendingStart()
            if originalImagePreview == nil && !speech.isPlayerPresented {
                brightnessController.deactivate()
            }
            if let previousIdleTimer {
                UIApplication.shared.isIdleTimerDisabled = previousIdleTimer
                self.previousIdleTimer = nil
            }
        }
        .onReceive(PremiumGate.observedAccess(for: .dialogueHighlight)) { allowsDialogueHighlight = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            pauseLocalReadingSession()
        }
        .onChangeCompat(of: scenePhase) { phase in
            brightnessController.handleScenePhaseChange(phase)
            if phase != .active {
                autoReadSession.pause()
                save()
            }
            syncLocalReadingSession(phase: phase)
        }
        .alert("书籍页面无法打开", isPresented: Binding(get: { webError != nil && !originalPresented }, set: { if !$0 { webError = nil } })) {
            Button("确定", role: .cancel) { webError = nil }
        } message: { Text(webError ?? "") }
        .overlay {
            if let choice = speech.positionChoice {
                ReadAloudPositionChoiceCard(choice: choice,
                    onResume: { speech.positionChoice = nil; startListening(useStored: true) },
                    onFromReading: { speech.positionChoice = nil; startListening(fromCurrentChapter: true) },
                    onCancel: { speech.positionChoice = nil })
            }
        }
        .fullScreenCover(isPresented: $speech.isPlayerPresented) {
            AudioBookPlayerModalView(sessionStore: speechSession).environmentObject(container)
        }
        .background(
            Color.clear
                .fullScreenCover(item: $typographyEditorSession) { editor in
                    ReaderUnifiedTypographyEditorView(
                        preferences: preferences,
                        presetStore: .shared,
                        appearance: appearance,
                        previewContext: editor.context,
                        forceStandardScope: false,
                        bookID: annotationBookID,
                        allowsDialogueHighlight: allowsDialogueHighlight,
                        showDialogueHighlight: true,
                        onDidCommit: { _ in
                            if chapter == editor.anchorChapter {
                                initialTextOffset = editor.anchorTextOffset
                                textOffset = editor.anchorTextOffset
                                navigationRevision += 1
                            }
                        },
                        onDidCancel: {}
                    )
                }
        )
        .listeningSetup($listeningRequest)
        .sheet(isPresented: $speech.needsConfiguration) {
            CompatibleNavigationRoot { TTSConfigSettingsView() }
                .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(item: $speech.pendingCloudConsent, onDismiss: speech.cloudConsentPresentationDidDismiss) { profile in
            CloudTTSConsentView(profile: profile) { speech.approveCloudConsent() }
                .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .fileExporter(
            isPresented: $isAnnotationExporterPresented,
            document: annotationExportDocument,
            contentType: annotationExportDocument?.contentType ?? .plainText,
            defaultFilename: annotationExportDocument?.suggestedFilename ?? "reader-export.md"
        ) { result in
            switch result {
            case .success:
                annotationController.notify("导出完成")
            case .failure(let error):
                annotationController.notify("导出失败：\(error.localizedDescription)")
            }
            annotationExportDocument = nil
        }
        .overlay {
            if let notice = annotationController.statusNotice {
                VStack {
                    Spacer()
                    Text(notice)
                        .appFont(size: 14, weight: .medium)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.78)))
                        .padding(.bottom, 90)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .sheet(item: $annotationController.activeNoteDraft) { draft in
            ReaderNoteEditorSheet(
                draft: draft,
                onSave: { updated in
                    Task {
                        await annotationController.saveDraft(
                            updated,
                            repository: container.bookAnnotationRepository,
                            onToast: { _ in }
                        )
                    }
                },
                onDelete: { id in
                    Task {
                        await annotationController.delete(
                            id: id,
                            bookID: annotationBookID,
                            repository: container.bookAnnotationRepository,
                            onToast: { _ in }
                        )
                    }
                }
            )
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(item: $annotationController.activeSharePayload) { payload in
            ReaderQuoteShareSheet(payload: payload) {
                appearanceMessage = "已复制到剪贴板"
            }
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .alert("听书", isPresented: Binding(get: { speech.errorMessage != nil }, set: { if !$0 { speech.errorMessage = nil } })) {
            Button("确定", role: .cancel) { speech.errorMessage = nil }
        } message: { Text(speech.errorMessage ?? "") }
    }

    private func chooseListeningMode(fromCurrentChapter: Bool = false) {
        autoReadSession.pause()
        let source = LocalBookReadAloudSource.make(book: book, pdfPageCount: pdf?.pageCount ?? 0,
            transform: ReadAloudTextTransform(rawValue: preferences.fanjianMode) ?? .original)
        if let profile = SpeechListeningQuickStart.readyProfile(forBook: source.context.bookID) {
            TTSProfileStore.shared.selectQuickStartProfile(profile)
            startListening(fromCurrentChapter: fromCurrentChapter)
            return
        }
        listeningRequest = SpeechListeningRequest(bookID: source.context.bookID, source: source, chapter: chapter) {
            startListening(fromCurrentChapter: fromCurrentChapter)
        }
    }

    private func startListening(fromCurrentChapter: Bool = false, useStored: Bool = false) {
        autoReadSession.pause()
        followsSpeech = true
        speech.start(book: book, currentChapter: chapter, pdfPageCount: pdf?.pageCount ?? 0,
                     transform: ReadAloudTextTransform(rawValue: preferences.fanjianMode) ?? .original,
                     repository: container.readAloudProgressRepository, fromCurrentChapter: fromCurrentChapter, currentTextOffset: usesPDFImageLayout ? 0 : (textOffset ?? 0),
                     currentPageLength: currentPageUTF16Length, checkPositionConflict: !useStored)
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            Button(action: finish) {
                Image("target_back").resizable().scaledToFit().frame(width: 30, height: 30).frame(width: 44, height: 44)
            }.accessibilityLabel("返回")
                .accessibilityIdentifier("local.reader.back")
            Text(book.title).appChromeFont(size: 17).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let image = originalImageInToolbar {
                Button {
                    setBars(false)
                    originalImagePreview = image
                } label: {
                    Text("查看图片").appChromeFont(size: 14).padding(.horizontal, 8).frame(minHeight: 44)
                }
                .accessibilityIdentifier("local.reader.image.open")
            }
            Button { open(.more) } label: {
                Image("target_more").resizable().scaledToFit().frame(width: 30, height: 30).frame(width: 44, height: 44)
            }.accessibilityLabel("更多")
                .accessibilityIdentifier("local.reader.more")
        }
        .padding(.horizontal, 6).foregroundStyle(ReadingChromeStyle.iconTint)
        .buttonStyle(ReaderToolbarButtonStyle())
        .frame(height: ReadingChromeStyle.topBarHeight)
    }

    private func localDynamicFooterClearance(viewportWidth: CGFloat, safeBottom: CGFloat) -> CGFloat {
        let insets = preferences.widgetInsets
        let footerWidth = max(0, viewportWidth - insets.left - insets.right)
        let footerHeight = ReaderViewportLayout.resolvedFooterHeight(
            for: preferences.pageInfoVisibility,
            availableWidth: footerWidth
        )
        let footerAboveSafeArea = ReaderViewportLayout.footerSafeAreaPadding(insets.bottom, safeAreaBottom: safeBottom)
        return max(16, footerAboveSafeArea + footerHeight + 12)
    }

    private func openTypographyEditor() {
        guard !usesOriginalEPUB && !usesPDFImageLayout else { return }
        autoReadSession.pause()
        closePanel()
        let viewportSize = windowMetrics.size
        let physicalInsets = ReaderViewportLayout.currentWindowSafeAreaInsets()
        let safeInsets = UIEdgeInsets(
            top: max(viewportSafeAreaInsets.top, physicalInsets.top),
            left: max(viewportSafeAreaInsets.leading, physicalInsets.left),
            bottom: max(viewportSafeAreaInsets.bottom, physicalInsets.bottom),
            right: max(viewportSafeAreaInsets.trailing, physicalInsets.right)
        )
        let dialogueHighlight = preferences.effectiveDialogueHighlight(
            for: annotationBookID,
            allowed: allowsDialogueHighlight
        )
        let anchorChapter = chapter
        let anchorOffset = textOffset ?? initialTextOffset
        let context: ReaderLivePreviewContext
        if let content = paging.chapters[chapter],
           !content.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let projection = filteredLocalContent(for: content)
            context = ReaderLivePreviewContext(
                chapterTitle: title,
                contentTitle: nil,
                bodyText: projection.text,
                mediaHTML: content.mediaHTML,
                textOffset: projection.displayOffset(forSourceOffset: anchorOffset ?? 0),
                isSampleContent: false,
                referenceViewportSize: viewportSize,
                referenceSafeAreaInsets: safeInsets,
                theme: theme,
                dialogueHighlight: dialogueHighlight,
                allowsDoubleColumn: preferences.iPadDoubleCol,
                turnPageType: preferences.turnPageType,
                currentPageNumber: visiblePage + 1,
                totalPageCount: max(visiblePageCount, 1),
                bookProgress: bookProgress
            )
        } else {
            var sample = ReaderLivePreviewContext.sample(
                referenceViewportSize: viewportSize,
                referenceSafeAreaInsets: safeInsets,
                theme: theme,
                allowsDoubleColumn: preferences.iPadDoubleCol,
                turnPageType: preferences.turnPageType
            )
            sample.dialogueHighlight = dialogueHighlight
            context = sample
        }
        typographyEditorSession = LocalTypographyEditorSession(
            context: context,
            anchorChapter: anchorChapter,
            anchorTextOffset: anchorOffset
        )
    }

    private func setBars(_ visible: Bool) {
        if visible {
            autoReadSession.pause()
            updateSwipeGestureHint(nil)
        } else {
            originalImageInToolbar = nil
        }
        withAnimation(AppMotion.panel(reduceMotion: reduceMotion)) { barsVisible = visible }
    }
    private func open(_ target: Panel) {
        autoReadSession.pause()
        updateSwipeGestureHint(nil)
        withAnimation(AppMotion.panel(reduceMotion: reduceMotion)) { panel = target; barsVisible = true }
    }
    private func closeCatalogToReading() {
        originalImageInToolbar = nil
        withAnimation(AppMotion.panel(reduceMotion: reduceMotion)) {
            panel = nil
            barsVisible = false
        }
    }
    private func finishInteractiveCatalogDismissToReading() {
        originalImageInToolbar = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            panel = nil
            barsVisible = false
        }
    }
    private func closePanel() {
        withAnimation(AppMotion.panel(reduceMotion: reduceMotion)) { panel = nil }
    }
    private func seek(_ value: Double) {
        if usesPageControls {
            followsSpeech = false
            goToChapter(Int((value * Double(max(chapterCount - 1, 0))).rounded()))
        } else if usesOriginalEPUB {
            originalTargetPath = nil
            resourcePath = book.chapters[safeLocal: chapter]?.path
            textOffset = nil
            progression = value
            navigationRevision += 1
        }
        else { legacyProgress = nil; visiblePage = Int((value * Double(max(visiblePageCount - 1, 0))).rounded()); progression = value }
    }
    private func toggleNight() {
        wallpaperActionTask?.cancel()
        if !usesPDFImageLayout, preferences.toggleSessionAppearanceIfFollowingSystem(isDark: theme.isDark) { return }
        if preferences.toggleBookAppearance() { return }
        let wasDark = theme.isDark
        if wasDark { preferences.preferredNightThemeIndex = theme.storageIndex }
        guard appearance.theme(for: preferences.themeIndex).isDark == wasDark else { return }
        if wasDark {
            let previous = appearance.theme(for: preferences.previousThemeIndex)
            preferences.themeIndex = !previous.isDark && appearance.canRestoreTheme(previous) ? previous.storageIndex : 0
        }
        else {
            preferences.previousThemeIndex = preferences.themeIndex
            preferences.themeIndex = appearance.preferredNightPaper(for: preferences)?.storageIndex ?? 11
        }
    }

    private func selectTheme(_ selected: ReaderThemeOption) {
        wallpaperActionTask?.cancel()
        wallpaperActionTask = Task {
            do {
                try await appearance.selectReadingTheme(selected, for: preferences,
                    systemScheme: usesPDFImageLayout ? nil : readerSystemColorScheme)
                preferences.clearSessionAppearanceOverride()
            } catch is CancellationError {
            } catch let required as PremiumRequiredError {
                wallpaperPaywallFeature = required.feature
            } catch {
                appearanceMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var readerContent: some View {
        if let error = loadingError ?? paging.error {
            VStack(spacing: AppSpacing.compact) {
                Text(error)
                Button("重试") {
                    loadingError = nil
                    retryRevision += 1
                    syncLocalReadingSession()
                }
                Button("原书页面") { openOriginal() }
                Button("返回书架", action: finish)
            }.padding().background(theme.fallbackBackgroundColor)
        } else if let content = paging.chapters[chapter], content.pdfDisplayMode == pdfDisplayMode {
            TimelineView(.everyMinute) { context in
                nativeReader(content, date: context.date)
            }
        } else {
            ProgressView("正在打开书籍…").frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle()).onTapGesture { setBars(true) }
        }
    }

    private func nativeReader(_ content: LocalBookPublicationChapter, date: Date) -> some View {
        let index = chapter
        let filtered = filteredLocalContent(for: content)
        let resolvedInitialTextOffset = restoredNativeOffset(in: content, filtered: filtered)
        return ReaderRendererHost(
            bookID: LocalBookReadAloudSource.bookID(for: book), chapterID: localChapterID(chapter),
            chapterIndex: chapter, chapterURL: content.path, chapterSourceID: "local",
            bookTitle: book.title, chapterTitle: title,
            text: filtered.text,
            contentRevision: localChapterContentRevision(content),
            attributedText: nil, adjacentPageCandidates: adjacentCandidates,
            initialPage: visiblePage, initialTextOffset: resolvedInitialTextOffset ?? 0, jumpToLastPage: jumpToLastPage,
            gesturesEnabled: panel == nil, fontName: preferences.fontName,
            fontSize: preferences.fontSize, lineSpacing: preferences.lineSpacing, alignment: readerAlignment,
            typography: .init(headIndentCharacters: preferences.headIndentCharacters, fontWeight: preferences.fontWeight,
                wordSpacing: preferences.wordSpacing, paragraphSpacing: preferences.paragraphSpacing,
                titleWordSpacing: preferences.titleWordSpacing, titleLineSpacing: preferences.titleLineSpacing,
                titleTopSpacing: preferences.titleTopSpacing, titleBottomSpacing: preferences.titleBottomSpacing,
                titleFontWeight: preferences.titleFontWeight,
                titleFontSizeOffset: preferences.titleFontSizeOffset, titleAlignmentRaw: preferences.titleAlignmentRaw),
            typesetStyle: preferences.typesetStyle,
            dialogueHighlight: preferences.effectiveDialogueHighlight(for: annotationBookID, allowed: allowsDialogueHighlight),
            pageTurnAnimationEnabled: preferences.pageTurnAnimationEnabled && !reduceMotion,
            pageInfoVisibility: preferences.pageInfoVisibility,
            pageInfoSnapshot: .init(clockText: ReaderPageInfoText.clock(date),
                batteryLevel: UIDevice.current.batteryLevel >= 0 ? UIDevice.current.batteryLevel : nil),
            useDoubleColumnOnPad: !usesPDFImageLayout && preferences.iPadDoubleCol, horizontalPadding: preferences.horizontalPadding,
            verticalPadding: preferences.verticalPadding, topMargin: preferences.topMargin, bottomMargin: preferences.bottomMargin,
            widgetInsets: preferences.widgetInsets,
            turnPageType: preferences.turnPageType, totalChapterCount: chapterCount,
            textColor: theme.textColor, readerBackgroundColor: theme.fallbackBackgroundColor,
            currentPage: $visiblePage, totalPages: $visiblePageCount,
            onConsumeJumpToLast: { jumpToLastPage = false },
            onPageSelectionChange: { selection in
                receivePage(selection, filtered: selection.chapterIndex == index ? filtered : nil)
            },
            onPaginationComplete: { total in
                if book.format != .epub, let ratio = legacyProgress {
                    legacyProgress = nil
                    DispatchQueue.main.async { visiblePage = Int((ratio * Double(max(total - 1, 0))).rounded()) }
                }
            },
            isChromeVisible: barsVisible || panel != nil, onCenterTap: {
                if !barsVisible, panel == nil, autoReadSession.revealCollapsedControls() { return }
                setBars(!barsVisible)
            },
            onReachLeadingEdge: { changeChapter(-1, lastPage: true) }, onReachTrailingEdge: { changeChapter(1) },
            speechPosition: usesPDFImageLayout ? nil : displaySpeechPosition(in: filtered),
            speechFollowMode: followsSpeech ? .following : .browsing,
            onUserPageNavigation: { followsSpeech = false },
            restoreTextOffset: resolvedInitialTextOffset != nil, navigationRevision: navigationRevision,
            mediaHTML: content.mediaHTML,
            onInlineAction: { action, _, chapterPath, _ in
                let owner = paging.chapters.values.first { $0.path == chapterPath }
                if action.hasPrefix("local-footnote:") {
                    let noteID = String(action.dropFirst("local-footnote:".count))
                    if let note = owner?.footnotes[noteID] {
                        if note.body != nil { nativeFootnote = note }
                        else { pendingNativeFootnote = note }
                    }
                } else if action.hasPrefix("local-table:") {
                    let tableID = String(action.dropFirst("local-table:".count))
                    if let table = owner?.tables[tableID] {
                        nativeTable = table
                    }
                } else if action.hasPrefix("local-link:") {
                    selectCatalogChapter(.init(sourceID: "local", title: "书内链接", url: String(action.dropFirst("local-link:".count)), bookUrl: book.id, index: 0))
                } else if action.hasPrefix("local-image:") {
                    let relativePath = String(action.dropFirst("local-image:".count))
                    if barsVisible || panel != nil {
                        let chapterImages = owner?.chapterImages ?? []
                        let gallery = chapterImages.compactMap { item in
                            LocalEPUBImageReference(path: item.path, root: root, alternativeText: item.alt)
                        }
                        let alt = chapterImages.first { $0.path == relativePath }?.alt ?? ""
                        if let tapped = LocalEPUBImageReference(path: relativePath, root: root, alternativeText: alt) {
                            originalImageGallery = gallery
                            originalImagePreview = tapped
                        } else {
                            originalPresented = true
                        }
                    } else {
                        setBars(true)
                    }
                } else if action == "local-epub-media" {
                    webError = nil
                    originalResourcePath = chapterPath
                    originalPresented = true
                } else if action.hasPrefix("local-pdf:") {
                    // 插图常常占满整页：点它等于点屏幕，先切换工具栏（返回、目录都在里面），
                    // 工具栏已显示时再点才打开原图。否则满页插图的书没有任何退出入口。
                    if barsVisible || panel != nil {
                        originalPDFPageIndex = owner?.index
                        originalPresented = true
                    } else { setBars(true) }
                }
            },
            backgroundTheme: theme,
            viewportInsets: UIEdgeInsets(top: viewportSafeAreaInsets.top, left: viewportSafeAreaInsets.leading,
                bottom: viewportSafeAreaInsets.bottom, right: viewportSafeAreaInsets.trailing),
            isViewportReady: hasMeasuredViewport,
            defersAdjacentPagination: preferences.isAdjustingTypography,
            allowsCustomSwipeGestures: allowsCustomLocalSwipeGestures,
            supportedCustomSwipeActions: supportedLocalCustomSwipeActions,
            supportedSelectionMenuItems: supportedLocalSelectionMenuItems,
            onCustomSwipeGesture: { direction, action in
                guard allowsCustomLocalSwipeGestures else { return }
                handleCustomSwipeGesture(direction, action: action)
            },
            onSwipeHintChange: updateSwipeGestureHint,
            onReadFromSelection: { selection, _ in
                let sourceRange = sourceSelectionRange(selection, displayedChapter: index, filtered: filtered)
                followsSpeech = true
                speech.start(book: book, currentChapter: selection.chapterIndex, pdfPageCount: pdf?.pageCount ?? 0,
                    transform: ReadAloudTextTransform(rawValue: preferences.fanjianMode) ?? .original,
                    repository: container.readAloudProgressRepository, fromCurrentChapter: true,
                    currentTextOffset: sourceRange.location, currentPageLength: sourceRange.length,
                    checkPositionConflict: false)
            },
            annotations: annotationsForDisplay(current: filtered, chapterIndex: index),
            onSelectionAction: { context, chapterText in
                if context.action == .filterContent {
                    let trimmed = context.selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, book.format != .pdf else { return }
                    selectionFilterDraft = LocalSelectionFilterDraft(pattern: trimmed)
                    return
                }
                let annotationInput = self.annotationInput(context, chapterText: chapterText, displayedChapter: index, filtered: filtered)
                guard let annotationInput else { return }
                annotationController.handleSelectionAction(
                    annotationInput.context,
                    chapterText: annotationInput.chapterText,
                    bookID: annotationBookID,
                    bookTitle: book.title,
                    author: book.author,
                    repository: container.bookAnnotationRepository,
                    onReadFromHere: { selection, _ in
                        let sourceRange = sourceSelectionRange(selection, displayedChapter: index, filtered: filtered)
                        followsSpeech = true
                        speech.start(book: book, currentChapter: selection.chapterIndex, pdfPageCount: pdf?.pageCount ?? 0,
                            transform: ReadAloudTextTransform(rawValue: preferences.fanjianMode) ?? .original,
                            repository: container.readAloudProgressRepository, fromCurrentChapter: true,
                            currentTextOffset: sourceRange.location, currentPageLength: sourceRange.length,
                            checkPositionConflict: false)
                    },
                    onToast: { _ in }
                )
            },
            autoReadNavigation: book.format == .pdf ? nil : ReaderAutoReadNavigation(
                session: autoReadSession,
                nextChapter: { index in (index + 1 < chapterCount) ? index + 1 : nil },
                openChapter: { _, index, _ in await openAutoReadChapter(index) }
            )
        )
    }

    private func displaySpeechPosition(in projection: ReaderContentFilter.FilteredTextResult) -> ReadAloudSpeechPosition? {
        guard let position = localSpeechPosition, position.chapterIndex == chapter else { return nil }
        let range = projection.displayRange(forSourceRange: position.range)
        guard range.length > 0 else { return nil }
        return ReadAloudSpeechPosition(bookID: position.bookID, sourceID: position.sourceID,
            chapterID: position.chapterID, chapterIndex: position.chapterIndex, range: range)
    }

    private func sourceSelectionRange(
        _ selection: ReaderRoleSelection,
        displayedChapter: Int,
        filtered: ReaderContentFilter.FilteredTextResult
    ) -> NSRange {
        let projection = selection.chapterIndex == displayedChapter
            ? filtered : paging.chapters[selection.chapterIndex].map { filteredLocalContent(for: $0) }
        return projection?.sourceRange(forDisplayRange: selection.range) ?? selection.range
    }

    private func annotationInput(
        _ context: ReaderSelectionActionContext,
        chapterText: String,
        displayedChapter: Int,
        filtered: ReaderContentFilter.FilteredTextResult
    ) -> (context: ReaderSelectionActionContext, chapterText: String)? {
        switch context.action {
        case .underline, .writeNote:
            let selection = context.selection
            guard let content = paging.chapters[selection.chapterIndex] else { return (context, chapterText) }
            let range = sourceSelectionRange(selection, displayedChapter: displayedChapter, filtered: filtered)
            guard range.length > 0 else { return nil }
            let rawSelection = ReaderRoleSelection(chapterID: selection.chapterID, sourceID: selection.sourceID,
                chapterIndex: selection.chapterIndex, range: range, text: selection.text)
            let rawContext = ReaderSelectionActionContext(selection: rawSelection, chapterTitle: context.chapterTitle,
                chapterURL: context.chapterURL, action: context.action, pendingAnnotationID: context.pendingAnnotationID)
            return (rawContext, content.text)
        default:
            return (context, chapterText)
        }
    }

    private func annotationsForDisplay(
        current: ReaderContentFilter.FilteredTextResult,
        chapterIndex: Int
    ) -> [BookAnnotationEntry] {
        let annotations = annotationController.annotations
        guard !annotations.isEmpty, book.format != .pdf else { return annotations }

        var projections = [chapterIndex: current]
        for index in [chapterIndex - 1, chapterIndex + 1] {
            if let content = paging.chapters[index] { projections[index] = filteredLocalContent(for: content) }
        }
        return annotations.compactMap { entry in
            guard let projection = projections[entry.chapterIndex], projection.hasEdits,
                  let content = paging.chapters[entry.chapterIndex],
                  BookAnnotationAnchorResolver.belongs(entry, toChapterID: localChapterID(entry.chapterIndex),
                      chapterURL: content.path, chapterIndex: entry.chapterIndex, sourceID: "local")
            else { return entry }
            guard let sourceRange = BookAnnotationAnchorResolver.resolveRange(for: entry, in: content.text)
            else { return nil }
            let range = projection.displayRange(forSourceRange: sourceRange)
            let context = BookAnnotationAnchorResolver.captureContext(in: projection.text, range: range)
            guard !context.quote.isEmpty else { return nil }
            return BookAnnotationEntry(id: entry.id, bookID: entry.bookID, sourceID: entry.sourceID,
                chapterID: entry.chapterID, chapterURL: entry.chapterURL, chapterTitle: entry.chapterTitle,
                chapterIndex: entry.chapterIndex, utf16Location: range.location, utf16Length: range.length,
                quoteText: context.quote, prefixContext: context.prefix, suffixContext: context.suffix,
                style: entry.style, color: entry.color, noteText: entry.noteText, createdAt: entry.createdAt,
                updatedAt: entry.updatedAt)
        }
    }

    private var localSpeechPosition: ReadAloudSpeechPosition? {
        guard let position = speechSession.activeSpeechPosition,
              position.bookID == LocalBookReadAloudSource.bookID(for: book) else { return nil }
        return position
    }
    private func localChapterID(_ index: Int) -> String {
        LocalBookReadAloudSource.bookID(for: book) + "::" + (book.format == .pdf ? "pdf-page-\(index)" : book.chapters[index].path)
    }
    private var adjacentCandidates: [ReaderAdjacentChapterPageCandidate] {
        [chapter - 1, chapter + 1].compactMap { index in
            guard let content = paging.chapters[index], (0..<chapterCount).contains(index) else { return nil }
            let item = ChapterItem(sourceID: "local", title: book.format == .pdf ? "第 \(index + 1) 页" : book.chapters[index].title,
                url: content.path, bookUrl: book.id, index: index)
            return .init(id: localChapterID(index), bookID: LocalBookReadAloudSource.bookID(for: book), chapter: item,
                chapterIndex: index, contentRevision: localChapterContentRevision(content),
                sourceID: "local", finalURL: nil, cleanContent: content.mediaHTML, nativeDisplayText: filteredLocalText(content.text), nativeChapterID: localChapterID(index))
        }
    }
    private func receivePage(
        _ selection: ReaderVisiblePageSelection,
        filtered: ReaderContentFilter.FilteredTextResult?
    ) {
        guard !usesOriginalEPUB, selection.bookID == LocalBookReadAloudSource.bookID(for: book),
              (0..<chapterCount).contains(selection.chapterIndex), selection.chapterID == localChapterID(selection.chapterIndex) else { return }
        if book.format == .epub { legacyProgress = nil }
        chapter = selection.chapterIndex
        resourcePath = book.chapters[safeLocal: chapter]?.path
        visiblePage = selection.pageIndex; visiblePageCount = selection.totalPages
        let displayRange = NSRange(location: selection.location.textOffset, length: selection.location.pageText.utf16.count)
        let projection = filtered ?? paging.chapters[chapter].map { filteredLocalContent(for: $0) }
        let sourceRange = projection?.sourceRange(forDisplayRange: displayRange) ?? displayRange
        textOffset = sourceRange.location
        currentPageUTF16Length = max(1, sourceRange.length)
        initialTextOffset = sourceRange.location
        if let targetPath, let fragment = try? LocalBookFiles.resource(targetPath, in: root).fragment,
           let projection,
           LocalBookFilteredContentResolver.shouldClearTargetPath(
               fragment: fragment,
               in: projection,
               visiblePageOffset: displayRange.location,
               visiblePageUTF16Length: displayRange.length
           ) {
            self.targetPath = nil
        }
        progression = Double(selection.pageIndex) / Double(max(selection.totalPages - 1, 1))
        syncLocalBookmarkStatus()
    }

    private func restoredNativeOffset(
        in content: LocalBookPublicationChapter,
        filtered: ReaderContentFilter.FilteredTextResult? = nil
    ) -> Int? {
        let resolved = filtered ?? filteredLocalContent(for: content)
        guard book.format == .epub else { return initialTextOffset.map { resolved.displayOffset(forSourceOffset: $0) } }
        if let targetPath, let fragment = try? LocalBookFiles.resource(targetPath, in: root).fragment,
           let anchor = LocalBookFilteredContentResolver.anchorOffset(forFragment: fragment, in: resolved) {
            return anchor
        }
        if let legacyProgress {
            return Int((legacyProgress * Double(max(0, resolved.text.utf16.count - 1))).rounded())
        }
        return initialTextOffset.map { resolved.displayOffset(forSourceOffset: $0) }
    }
    @ViewBuilder private var originalEPUBContent: some View {
        if let loadingError {
            VStack(spacing: AppSpacing.compact) {
                Text(loadingError).multilineTextAlignment(.center)
                Button("重试", action: retryReading)
                Button("简洁阅读", action: switchEPUBMode)
                Button("返回书架", action: finish)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let url = originalEPUBURL {
            let layout = epubSpineLayout[url]
            let fixed = layout == .fixed
            LocalEPUBReader(url: url, root: root, initialProgression: progression,
                style: LocalPublicationStyle(preferences: preferences, theme: theme, preservesPublisherStyles: true),
                navigationRevision: navigationRevision,
                onTap: { setBars(!barsVisible) },
                onPosition: receiveOriginalPosition,
                onLink: followOriginalLink,
                onError: { loadingError = $0 },
                onFootnote: showOriginalFootnote,
                footnoteFocusRevision: footnoteFocusRevision,
                adaptsWideTables: layout == .reflowable,
                onImage: showOriginalImage,
                fixedPageBackground: fixed ? UIColor(theme.fallbackBackgroundColor) : nil)
                .id("\(retryRevision):\(fixed)")
        } else {
            Button("返回书架", action: finish)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func receiveOriginalPosition(_ position: LocalEPUBScrollPosition) {
        guard usesOriginalEPUB, !originalPresented, originalFootnote == nil,
              originalImagePreview == nil, !isClosingEPUB else { return }
        if showsFixedEPUBPage {
            if position.restored {
                progression = 0
                textOffset = nil
            }
            return
        }
        if !position.restored, progression != position.progression {
            // The native UTF-16 offset no longer describes the current WebKit position.
            textOffset = nil
            if !position.isAtAnchor { resourcePath = book.chapters[safeLocal: chapter]?.path }
        }
        progression = position.progression
        visiblePage = position.page
        visiblePageCount = position.totalPages
    }

    private func openOriginal() {
        if book.format == .epub { switchEPUBMode() }
        else { originalPresented = true }
    }

    private func switchEPUBMode() {
        guard book.format == .epub else { return }
        autoReadSession.end()
        speech.cancelPendingStart()
        followsSpeech = false
        originalLinkOrigin = nil
        if usesOriginalEPUB {
            targetPath = resourcePath
            initialTextOffset = textOffset
            legacyProgress = textOffset == nil && progression > 0 ? progression : nil
        } else {
            originalTargetPath = targetPath ?? resourcePath
        }
        visiblePage = 0
        visiblePageCount = 1
        jumpToLastPage = false
        loadingError = nil
        webError = nil
        navigationRevision += 1
        prefersOriginalEPUB = !usesOriginalEPUB
        closePanel()
        setBars(false)
    }

    @ViewBuilder private var originalContent: some View {
        if let webError {
            VStack(spacing: AppSpacing.standard) {
                Text(webError).multilineTextAlignment(.center)
                Button("重试") { self.webError = nil }
            }.padding()
        } else if book.format == .pdf, let pdf {
            LocalPDFReader(document: pdf, pageIndex: originalPDFPageIndex ?? chapter, background: UIColor(theme.fallbackBackgroundColor),
                onToggleChrome: {}) { _ in }
        } else if let item = book.chapters[safeLocal: chapter], let url = try? LocalBookFiles.resource(originalResourcePath ?? targetPath ?? item.path, in: root) {
            LocalEPUBReader(url: url, root: root, initialProgression: originalResourcePath == nil ? progression : 0,
                style: LocalPublicationStyle(preferences: preferences, theme: theme), navigationRevision: navigationRevision,
                onTap: {},
                onPosition: { position in
                    if book.format != .epub && originalResourcePath == nil { progression = position.progression }
                },
                onLink: followOriginalLink,
                onError: { webError = $0 })
        }
    }
    @ViewBuilder private func panelHeader(_ target: Panel) -> some View {
        if target != .settings && target != .more {
            ReaderDrawerHeader(
                title: panelTitle(target),
                onBack: { open(.settings) },
                trailingAccessory: target == .interaction
                    ? AnyView(ReaderInteractionHelpMenu(chromeStyle: .readerChrome) {
                        closePanel()
                        tutorialPresented = true
                    })
                    : nil
            )
        } else {
        HStack {
            Button { closePanel() } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("关闭")
            Spacer()
            Text(panelTitle(target)).appChromeFont(size: 16, weight: .medium)
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }.foregroundStyle(ReadingChromeStyle.iconTint)
        .overlay(alignment: .bottom) { ReaderSettingsDivider() }
        }
    }
    private func panelHeight(for target: Panel, viewportHeight: CGFloat) -> CGFloat {
        let preferred: CGFloat
        switch target {
        case .settings: preferred = 412
        case .interaction: preferred = usesOriginalEPUB ? 180 : 376
        case .more: preferred = usesPDFImageLayout ? 314 : 248
        case .contents, .fonts, .theme, .paging: preferred = 480
        }
        return min(viewportHeight * 0.72, preferred)
    }

    private func panelTitle(_ target: Panel) -> String {
        switch target {
        case .contents: return "目录"
        case .settings: return "阅读设置"
        case .fonts: return "字体"
        case .theme: return "主题"
        case .paging: return "翻页方式"
        case .interaction: return "交互"
        case .more: return "更多功能"
        }
    }
    @ViewBuilder private func panelContent(_ target: Panel) -> some View {
        switch target {
        case .contents: EmptyView()
        case .settings:
            if book.format == .pdf {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PDF 阅读模式")
                            .appChromeFont(size: 13, weight: .medium)
                            .foregroundStyle(ReadingChromeStyle.iconTint.opacity(0.8))
                        AppSegmentedControl(
                            options: LocalPDFDisplayMode.allCases.map { ($0.rawValue, $0.title) },
                            selection: $pdfDisplayModeRaw,
                            style: .readerChrome,
                            height: 34,
                            accessibilityIdentifier: "local.pdf.displayMode"
                        )
                    }
                    .padding(.horizontal, AppSpacing.large)
                    .padding(.vertical, 10)
                    ReaderSettingsDivider()
                    if usesPDFReflow {
                        ReaderQuickSettingsPanel(fontSize: $preferences.fontSize, fontWeight: $preferences.fontWeight,
                            brightness: brightnessController.displayedBrightness,
                            followsSystemBrightness: brightnessController.followsSystemBrightness,
                            selectedTheme: theme, themeChoices: quickThemes,
                            onThemeSelect: { choice in
                                if choice.opensThemePanel { open(.theme) }
                                else { selectTheme(choice.theme) }
                            }, onOpenPageSettings: { open(.paging) }, onOpenLayoutSettings: { openTypographyEditor() },
                            onOpenFontSettings: { open(.fonts) }, onOpenMoreSettings: { open(.interaction) },
                            onBrightnessChange: { brightnessController.setManualBrightness($0) },
                            onFollowsSystemBrightnessChange: { brightnessController.setFollowsSystemBrightness($0) },
                            isBookAppearanceEnabled: preferences.isBookAppearanceEnabled,
                            bookAppearanceStatus: preferences.appearanceSchemeSummary,
                            editingScopeNotice: preferences.activeEditingScopeNotice,
                            onOpenBookAppearance: preferences.isBookAppearanceAvailable ? { openBookAppearanceEditor() } : nil)
                    } else {
                        Text(pdfDisplayMode == .trimmed ? "已自动裁剪页面四周留白，点按页面可缩放查看。" : "PDF 保留原书版面，点按页面可缩放查看。")
                            .appChromeFont(size: 13)
                            .foregroundStyle(ReadingChromeStyle.iconTint)
                            .padding()
                        ReaderSettingsDivider()
                        localBrightnessControl
                        ReaderSettingsDivider()
                        themeStrip
                        settingsAction("翻页方式") { open(.paging) }
                        settingsAction("交互") { open(.interaction) }
                    }
                }
            } else if usesOriginalEPUB {
                VStack(spacing: 0) {
                    localBrightnessControl
                    ReaderSettingsDivider()
                    settingsAction("主题") { open(.theme) }
                    settingsAction("交互") { open(.interaction) }
                }
            } else {
                ReaderQuickSettingsPanel(fontSize: $preferences.fontSize, fontWeight: $preferences.fontWeight,
                    brightness: brightnessController.displayedBrightness,
                    followsSystemBrightness: brightnessController.followsSystemBrightness,
                    selectedTheme: theme, themeChoices: quickThemes,
                    onThemeSelect: { choice in
                        if choice.opensThemePanel { open(.theme) }
                        else { selectTheme(choice.theme) }
                    }, onOpenPageSettings: { open(.paging) }, onOpenLayoutSettings: { openTypographyEditor() },
                    onOpenFontSettings: { open(.fonts) }, onOpenMoreSettings: { open(.interaction) },
                    onBrightnessChange: { brightnessController.setManualBrightness($0) },
                    onFollowsSystemBrightnessChange: { brightnessController.setFollowsSystemBrightness($0) },
                    isBookAppearanceEnabled: preferences.isBookAppearanceEnabled,
                    bookAppearanceStatus: preferences.appearanceSchemeSummary,
                    editingScopeNotice: preferences.activeEditingScopeNotice,
                    onOpenBookAppearance: preferences.isBookAppearanceAvailable ? { openBookAppearanceEditor() } : nil)
            }
        case .fonts:
            let selected = ReaderFontOption.normalizedFontName(preferences.fontName)
            VStack(spacing: 0) {
                fontManagementButton
                ReaderSettingsFontWeightStepper(fontWeight: $preferences.fontWeight)
                    .padding(.horizontal, AppSpacing.large)
                    .padding(.vertical, AppSpacing.compact)
                ReaderSettingsDivider()
                ForEach(appearance.fontOptions) { font in
                    settingsAction(font.title, selected: selected == font.fontName) { preferences.fontName = font.fontName }
                }
            }
        case .theme: themeStrip
        case .paging:
            ReaderPagingPanel(progress: usesPageControls ? bookProgress : progression,
                totalPages: usesPageControls ? chapterCount : visiblePageCount,
                currentPage: usesPageControls ? chapter : visiblePage,
                turnPageType: preferences.turnPageType, pageTurnAnimationEnabled: preferences.pageTurnAnimationEnabled,
                onTurnPageTypeChange: { preferences.turnPageType = $0 },
                onPageTurnAnimationChange: { preferences.pageTurnAnimationEnabled = $0 },
                onProgressChange: seek, onPreviousChapter: { changeChapter(-1) }, onNextChapter: { changeChapter(1) },
                onShowTutorial: { tutorialPresented = true })
        case .interaction: interactionPanel
        case .more: moreTools
        }
    }
    private var localBrightnessControl: some View {
        ReaderSettingsBrightnessControl(
            brightness: brightnessController.displayedBrightness,
            followsSystemBrightness: brightnessController.followsSystemBrightness,
            onChange: { brightnessController.setManualBrightness($0) },
            onFollowsSystemBrightnessChange: { brightnessController.setFollowsSystemBrightness($0) }
        )
        .padding(.horizontal, AppSpacing.large)
        .padding(.vertical, 10)
    }
    private var interactionPanel: some View {
        ReaderInteractionPanelView(
            style: .readerChrome,
            allowsSourceSwitch: false,
            allowsBookmark: false,
            supportedSelectionItems: supportedLocalSelectionMenuItems,
            isOriginalEPUB: usesOriginalEPUB,
            onOpenTapZoneEditor: {
                closePanel()
                showsTapZoneEditor = true
            },
            onOpenSelectionMenuEditor: {
                closePanel()
                showsSelectionMenuEditor = true
            },
            onShowTutorial: {
                closePanel()
                tutorialPresented = true
            }
        )
        .frame(maxWidth: .infinity)
        .background(ReaderSettingsStyle.panelBackground)
        .environment(\.colorScheme, AppSkinBehavior.active.readerFollowsThemeColorScheme ? (theme.isDark ? .dark : .light) : .dark)
    }
    private var moreTools: some View {
        let actionColumns = Array(repeating: GridItem(.flexible(), spacing: 0), count: (book.format != .pdf && !usesOriginalEPUB) ? 3 : 2)
        return VStack(spacing: 0) {
            if book.format == .txt {
                Button("重新识别目录", action: openChapterEditor)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("local.catalog.edit")
                ReaderSettingsDivider()
            }
            LazyVGrid(columns: actionColumns, spacing: 0) {
                if book.format != .pdf && !usesOriginalEPUB {
                    ReaderToolbarActionButton(title: String(localized: "自动阅读"), systemImage: "play.circle", action: startAutoRead)
                        .accessibilityIdentifier("reader.autoRead.start")
                        .disabled(!canStartAutoRead)
                }
                ReaderToolbarActionButton(title: "刷新", systemImage: "arrow.clockwise") {
                    retryReading()
                    closePanel()
                    setBars(false)
                }
                .accessibilityIdentifier("local.reader.more.refresh")
                ReaderToolbarActionButton(title: usesOriginalEPUB ? "简洁阅读" : "原书", systemImage: "doc.text", action: openOriginal)
                    .accessibilityIdentifier("local.reader.original")
            }.padding(.top, AppSpacing.small)
            ReaderSettingsDivider()
            HStack(spacing: 0) {
                ReaderToolbarTextButton(title: "常亮", isSelected: preferences.keepScreenOn) { preferences.keepScreenOn.toggle() }
                ReaderSettingsVerticalDivider()
                ReaderToolbarTextButton(title: "隐藏小横条", isSelected: preferences.autoHideHomeIndicator) { preferences.autoHideHomeIndicator.toggle() }
            }.padding(.horizontal, 18).padding(.vertical, 10)
            if usesPDFImageLayout {
                ReaderSettingsDivider()
                HStack(spacing: 0) {
                    ReaderToolbarTextButton(title: "章名", isSelected: preferences.showChapterTitle) { preferences.showChapterTitle.toggle() }
                    ReaderSettingsVerticalDivider()
                    ReaderToolbarTextButton(title: "进度", isSelected: preferences.showChapterProgress) { preferences.showChapterProgress.toggle() }
                    ReaderSettingsVerticalDivider()
                    ReaderToolbarTextButton(title: "百分比", isSelected: preferences.showBookProgress) { preferences.showBookProgress.toggle() }
                }.padding(.horizontal, 18).padding(.vertical, 10)
                ReaderSettingsDivider()
                HStack(spacing: 0) {
                    ReaderToolbarTextButton(title: "时间", isSelected: preferences.showTime) { preferences.showTime.toggle() }
                    ReaderSettingsVerticalDivider()
                    ReaderToolbarTextButton(title: "电池", isSelected: preferences.showBatteryView) { preferences.showBatteryView.toggle() }
                    ReaderSettingsVerticalDivider()
                    ReaderToolbarTextButton(title: "电量", isSelected: preferences.showBatteryLabel) { preferences.showBatteryLabel.toggle() }
                }.padding(.horizontal, 18).padding(.vertical, 10)
            }
        }.background(ReaderSettingsStyle.panelBackground)
    }
    private var quickThemes: [ReaderQuickThemeChoice] {
        [3, 0, 1, 9, 8].map { index in
            let option = ReaderThemeOption.option(forStorageIndex: index)
            return ReaderQuickThemeChoice(title: option.title, theme: option)
        } + [ReaderQuickThemeChoice(title: "更多", theme: theme, opensThemePanel: true)]
    }
    private var themeStrip: some View {
        VStack(spacing: 8) {
            Text(usesIsolatedOriginalLayout ? "原版版面背景与小说阅读方案独立，调整不会影响小说全局方案。" : preferences.activeEditingScopeNotice)
                .appChromeFont(size: 11.5)
                .foregroundStyle(preferences.isBookAppearanceEnabled && !usesIsolatedOriginalLayout ? ReadingChromeStyle.accent : ReadingChromeStyle.onChrome(0.58))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppSpacing.large)
                .padding(.top, 8)
            backgroundManagementButton
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 20) {
            ForEach(appearance.themeOptions) { option in
                ReaderSettingsThemeSwatch(choice: .init(title: option.title, theme: option), isSelected: theme.id == option.id) {
                    selectTheme($0.theme)
                }
            }
            }.padding(AppSpacing.large)
        }
    }
    private var fontManagementButton: some View {
        Button("导入与管理字体", systemImage: "square.and.arrow.down") { appearanceManagerMode = .fonts }
            .padding(AppSpacing.compact).foregroundStyle(ReadingChromeStyle.accent)
            .accessibilityIdentifier("reader.appearance.manage")
    }
    private var backgroundManagementButton: some View {
        Button("导入与管理自定义背景", systemImage: "square.and.arrow.down") { appearanceManagerMode = .backgrounds }
            .padding(AppSpacing.compact).foregroundStyle(ReadingChromeStyle.accent)
            .accessibilityIdentifier("reader.appearance.manageBackgrounds")
    }
    private func openBookAppearanceEditor() {
        wallpaperActionTask?.cancel()
        wallpaperActionTask = Task {
            do {
                bookAppearanceDraft = try await preferences.editBookAppearance(using: appearance)
            } catch is CancellationError {
            } catch let required as PremiumRequiredError {
                wallpaperPaywallFeature = required.feature
            } catch {
                appearanceMessage = error.localizedDescription
            }
        }
    }
    private func settingsAction(_ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title); Spacer(); if selected { Image(systemName: "checkmark") } }
                .foregroundStyle(selected ? ReadingChromeStyle.accent : ReadingChromeStyle.iconTint)
                .padding(.horizontal, AppSpacing.large).frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(alignment: .bottom) { ReaderSettingsDivider() }
    }
    private var catalog: some View {
        VStack(spacing: 0) {
        if book.format == .txt {
            HStack { Spacer(); Button("重新识别目录", action: openChapterEditor).padding(.horizontal, 16).frame(minHeight: 44) }
                .background(ReaderSettingsStyle.panelBackground)
                .accessibilityIdentifier("local.catalog.edit.panel")
        }
        CatalogPageView(bookTitle: book.title, chapters: catalogChapters,
            currentChapterID: CatalogReadingPosition.chapterID(
                visibleChapterID: currentCatalogChapterID, bookID: LocalBookReadAloudSource.bookID(for: book),
                sourceID: "", speech: speechSession.activeChapterPosition, followsSpeech: followsSpeech,
                chapters: catalogChapters), cachedChapterIDs: Set(catalogChapters.map(\.id)),
            bookmarks: localBookmarks, showsBookmarks: book.format != .pdf, isLoading: book.format == .pdf && pdf == nil,
            errorMessage: loadingError, continuationTitle: nil,
            isReversed: $catalogReversed, selectedSegment: $catalogSegment, searchText: $catalogSearch,
            onClose: closeCatalogToReading, onSelectChapter: selectCatalogChapter, onSelectBookmark: jumpToLocalBookmark,
            onRefresh: nil, onSwitchSource: nil,
            conversionMode: preferences.fanjianMode,
            annotations: annotationController.annotations,
            showsAnnotations: book.format != .pdf && !usesOriginalEPUB,
            onSelectAnnotation: { entry in jumpToAnnotation(entry) },
            onDeleteAnnotation: { entry in
                Task {
                    await annotationController.delete(
                        id: entry.id,
                        bookID: annotationBookID,
                        repository: container.bookAnnotationRepository,
                        onToast: { _ in }
                    )
                }
            },
            onDeleteBookmark: book.format != .pdf ? { bookmark in
                deleteLocalBookmark(bookmark)
            } : nil,
            onExportAnnotations: exportAnnotations)
        }
    }

    /// 划线导出 PR3：本地书用独立的一套 .fileExporter（见上方 annotationExportDocument）。
    private func exportAnnotations() {
        let entries = annotationController.annotations
        guard !entries.isEmpty else {
            annotationController.notify("暂无划线或笔记")
            return
        }
        let markdown = BookAnnotationExportFormatter.markdown(
            bookTitle: book.title, author: book.author, entries: entries
        )
        guard let data = markdown.data(using: .utf8) else { return }
        annotationExportDocument = ReaderExportDocument(
            data: data,
            suggestedFilename: BookAnnotationExportFormatter.suggestedFilename(bookTitle: book.title),
            contentType: UTType(filenameExtension: "md") ?? .plainText
        )
        isAnnotationExporterPresented = true
    }

    private func jumpToAnnotation(_ entry: BookAnnotationEntry) {
        let targetIndex: Int
        if (0..<chapterCount).contains(entry.chapterIndex),
           entry.chapterURL.isEmpty || book.chapters[safeLocal: entry.chapterIndex]?.path == entry.chapterURL {
            targetIndex = entry.chapterIndex
        } else if !entry.chapterURL.isEmpty,
                  let matched = book.chapters.firstIndex(where: { $0.path == entry.chapterURL }) {
            targetIndex = matched
        } else if (0..<chapterCount).contains(entry.chapterIndex) {
            targetIndex = entry.chapterIndex
        } else {
            return
        }
        followsSpeech = false
        if targetIndex == chapter {
            let chapterText = paging.chapters[targetIndex]?.text ?? ""
            let resolvedOffset = chapterText.isEmpty
                ? entry.utf16Location
                : (BookAnnotationAnchorResolver.resolveRange(for: entry, in: chapterText)?.location ?? entry.utf16Location)
            textOffset = resolvedOffset
            initialTextOffset = resolvedOffset
            navigationRevision += 1
        } else {
            goToChapter(targetIndex, offset: entry.utf16Location)
        }
        catalogSearch = ""
        closePanel()
        setBars(false)
    }
    private func openChapterEditor() {
        Task {
            await library.saveProgress(id: book.id, chapter: chapter, progression: progression, resourcePath: resourcePath, textOffset: textOffset)
            showsChapterEditor = true
        }
    }
    private var currentCatalogChapterID: String? {
        if book.format == .pdf {
            return catalogChapters.first(where: { $0.url == "pdf-page-\(chapter)" })?.id
        }
        let current = resourcePath ?? book.chapters[safeLocal: chapter]?.path
        if book.format == .txt, let item = catalogChapters[safeLocal: chapter], item.url == current {
            return item.id
        }
        let exact = catalogChapters.first(where: { $0.url == current || (!usesOriginalEPUB && $0.url == targetPath) })
        if let exact { return exact.id }
        guard let current else { return nil }
        let document = LocalBookFiles.documentPath(current)
        if let entry = catalogChapters.first(where: { LocalBookFiles.documentPath($0.url) == document }) {
            return entry.id
        }
        guard let path = try? LocalBookFiles.relativeURL(current, in: root).standardizedFileURL.path else { return nil }
        return catalogChapters.first(where: {
            (try? LocalBookFiles.relativeURL($0.url, in: root).standardizedFileURL.path) == path
        })?.id
    }
    private func makeCatalogChapters() -> [ChapterItem] {
        if book.format == .pdf {
            let titles = Dictionary(pdfOutline.map { ($0.page, $0.title) }, uniquingKeysWith: { first, _ in first })
            return (0..<chapterCount).map { page in
                ChapterItem(sourceID: "local", title: titles[page] ?? "第 \(page + 1) 页", url: "pdf-page-\(page)", bookUrl: book.id, index: page)
            }
        }
        return book.catalogEntries.enumerated().map { index, item in
            ChapterItem(sourceID: "local", title: item.title, url: item.path, bookUrl: book.id, index: index)
        }
    }
    private func selectCatalogChapter(_ item: ChapterItem) {
        followsSpeech = false
        if book.format == .pdf || book.format == .txt { goToChapter(item.index) }
        else if !openBookResource(item.url) { return }
        catalogSearch = ""; closePanel(); setBars(false)
    }

    private func followOriginalLink(_ path: String) {
        followsSpeech = false
        let origin = usesOriginalEPUB && !originalPresented
            ? OriginalLinkOrigin(chapter: chapter, progression: progression, resourcePath: resourcePath, textOffset: textOffset)
            : nil
        if openBookResource(path), usesOriginalEPUB && originalResourcePath == nil {
            originalPresented = false
            originalLinkOrigin = origin
        }
    }

    private func returnFromOriginalLink() {
        guard let origin = originalLinkOrigin else { return }
        goToChapter(origin.chapter, path: origin.resourcePath)
        progression = origin.progression
        textOffset = origin.textOffset
    }

    private func showOriginalFootnote(_ path: String) {
        guard usesOriginalEPUB, originalFootnote == nil, originalImagePreview == nil,
              !originalPresented, !isClosingEPUB else { return }
        if let url = try? LocalBookFiles.resource(path, in: root), url.fragment?.isEmpty == false,
           FileManager.default.isReadableFile(atPath: url.path) {
            originalFootnote = LocalEPUBFootnote(path: path, url: url)
        } else {
            followOriginalLink(path)
        }
    }

    private func finishOriginalFootnote() {
        if let deferredFootnoteLink {
            self.deferredFootnoteLink = nil
            followOriginalLink(deferredFootnoteLink)
        } else {
            footnoteFocusRevision += 1
        }
    }

    private func showOriginalImage(_ image: LocalEPUBImageReference?, fillsViewport: Bool) {
        guard usesOriginalEPUB, panel == nil, !originalPresented, originalFootnote == nil,
              originalImagePreview == nil, !isClosingEPUB else { return }
        if fillsViewport || image == nil {
            originalImageInToolbar = image
            setBars(true)
        } else {
            setBars(false)
            originalImagePreview = image
        }
    }

    private func openBookResource(_ path: String) -> Bool {
        do {
            switch try LocalBookNavigationTarget.resolve(path, book: book, root: root) {
            case .chapter(let index):
                goToChapter(index, path: path)
            case .resource:
                webError = nil
                originalResourcePath = path
                originalPresented = true
            }
            return true
        } catch {
            webError = error.localizedDescription
            return false
        }
    }

    private var canStartAutoRead: Bool {
        book.format != .pdf && !usesOriginalEPUB && paging.chapters[chapter] != nil && paging.error == nil && loadingError == nil
    }

    private func startAutoRead() {
        guard canStartAutoRead, scenePhase == .active else { return }
        followsSpeech = false
        closePanel()
        setBars(false)
        autoReadSession.start()
    }

    private func openAutoReadChapter(_ index: Int) async -> Bool {
        let transform = ReadAloudTextTransform(rawValue: preferences.fanjianMode) ?? .original
        guard (0..<chapterCount).contains(index), await paging.prepareChapter(index, transform: transform, pdfDisplayMode: pdfDisplayMode),
              !Task.isCancelled else { return false }
        goToChapter(index, fromAutoRead: true)
        return true
    }

    private func goToChapter(
        _ index: Int,
        path: String? = nil,
        offset: Int? = 0,
        pageIndex: Int = 0,
        lastPage: Bool = false,
        fromAutoRead: Bool = false
    ) {
        guard (0..<chapterCount).contains(index) else { return }
        if !fromAutoRead { autoReadSession.pause() }
        if book.format != .epub { save() }
        let isSameChapter = (chapter == index)
        let targetPage = lastPage ? 0 : max(pageIndex, 0)
        let targetOffset = lastPage ? nil : offset.map { max($0, 0) }
        chapter = index
        targetPath = path
        originalTargetPath = path
        originalResourcePath = nil
        originalLinkOrigin = nil
        resourcePath = path ?? book.chapters[safeLocal: index]?.path
        textOffset = usesOriginalEPUB ? nil : targetOffset
        initialTextOffset = targetOffset
        legacyProgress = nil
        jumpToLastPage = lastPage
        progression = 0
        visiblePage = usesOriginalEPUB ? 0 : targetPage
        if !isSameChapter {
            visiblePageCount = 1
        }
        navigationRevision += 1
        webError = nil
        if usesOriginalEPUB { loadingError = nil }
    }
    private var originalSheetTitle: String {
        if originalResourcePath == nil, let currentTitle = book.chapters[safeLocal: chapter]?.title, !currentTitle.isEmpty {
            return currentTitle
        }
        return "原书页面"
    }
    private func stepOriginalChapter(_ delta: Int) {
        originalResourcePath = nil
        if (0..<chapterCount).contains(chapter + delta) {
            changeChapter(delta)
        } else if delta < 0 {
            goToChapter(0)
        } else {
            goToChapter(max(0, chapterCount - 1))
        }
    }
    private func changeChapter(_ delta: Int, lastPage: Bool = false) {
        guard (0..<chapterCount).contains(chapter + delta) else { return }
        followsSpeech = false
        goToChapter(chapter + delta, lastPage: lastPage)
    }

    private func retryReading() {
        if usesOriginalEPUB { originalTargetPath = resourcePath }
        loadingError = nil
        webError = nil
        retryRevision += 1
        syncLocalReadingSession()
    }

    private func save() {
        guard !catalogWasRebuilt else { return }
        guard book.format != .pdf || pdf != nil else { return }
        let savedChapter = chapter, savedProgress = progression, savedPath = resourcePath, savedOffset = textOffset
        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        func finishBackgroundTask() {
            guard backgroundTask != .invalid else { return }
            let task = backgroundTask
            backgroundTask = .invalid
            UIApplication.shared.endBackgroundTask(task)
        }
        if UIApplication.shared.applicationState != .active {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "mtsk.localreader.flush") {
                finishBackgroundTask()
            }
        }
        Task {
            await library.saveProgress(id: book.id, chapter: savedChapter, progression: savedProgress, resourcePath: savedPath, textOffset: savedOffset, refreshShelf: true)
            finishBackgroundTask()
        }
    }
    private var supportedLocalCustomSwipeActions: Set<ReaderSwipeGestureAction> {
        var actions: Set<ReaderSwipeGestureAction> = [
            .exitReader, .openCatalog, .toggleNightMode, .toggleReadAloud, .toggleMenu
        ]
        if book.format != .pdf {
            actions.insert(.toggleBookmark)
        }
        return actions
    }

    private var currentLocalBookmarkChapterURL: String {
        paging.chapters[chapter]?.path
            ?? book.chapters[safeLocal: chapter]?.path
            ?? "local-chapter-\(chapter)"
    }

    private func loadLocalBookmarks() async {
        guard book.format != .pdf, !isWritingLocalBookmark else { return }
        let revision = localBookmarkRevision
        let bookID = annotationBookID
        guard let entries = try? await container.bookmarkRepository.fetch(bookID: bookID),
              !Task.isCancelled, revision == localBookmarkRevision, bookID == annotationBookID else { return }
        localBookmarks = entries
        loadedLocalBookmarksBookID = bookID
        syncLocalBookmarkStatus()
    }

    private var currentLocalPageRange: ReaderPageRange? {
        guard !usesOriginalEPUB, let start = textOffset ?? initialTextOffset else { return nil }
        return ReaderPageRange(location: max(start, 0), length: max(currentPageUTF16Length, 1))
    }

    private var currentLocalBookmarkEntry: BookmarkEntry? {
        guard book.format != .pdf else { return nil }
        let currentURL = currentLocalBookmarkChapterURL
        return ReaderBookmarkController.entry(
            in: localBookmarks,
            chapterURL: currentURL,
            pageIndex: visiblePage,
            pageRange: currentLocalPageRange,
            currentChapterURL: currentURL
        )
    }

    private func syncLocalBookmarkStatus() {
        isBookmarked = currentLocalBookmarkEntry != nil
    }

    private func toggleLocalBookmark() {
        guard book.format != .pdf, !isWritingLocalBookmark else { return }
        guard loadedLocalBookmarksBookID == annotationBookID else {
            annotationController.notify("书签尚未加载，请稍后重试")
            Task { await loadLocalBookmarks() }
            return
        }
        if let existing = currentLocalBookmarkEntry {
            deleteLocalBookmark(existing)
            return
        }

        let offset = usesOriginalEPUB ? nil : textOffset ?? initialTextOffset
        let chapterText = paging.chapters[chapter]?.text ?? ""
        let anchor: BookmarkContentAnchor
        if let offset {
            anchor = chapterText.isEmpty
                ? BookmarkContentAnchor(utf16Offset: offset, quote: "", prefix: "", suffix: "")
                : BookmarkAnchorResolver.capture(in: chapterText, utf16Offset: offset)
        } else {
            anchor = .empty
        }
        let entry = ReaderBookmarkController.makeEntry(
            bookID: annotationBookID, bookTitle: book.title, chapterURL: currentLocalBookmarkChapterURL,
            chapterTitle: title, pageIndex: max(visiblePage, 0), anchor: anchor
        )
        isWritingLocalBookmark = true
        localBookmarkRevision += 1
        Task {
            defer { isWritingLocalBookmark = false }
            do {
                try await container.bookmarkRepository.save(entry)
                guard entry.bookID == annotationBookID else { return }
                localBookmarks.removeAll { $0.id == entry.id }
                localBookmarks.insert(entry, at: 0)
                syncLocalBookmarkStatus()
                annotationController.notify("已添加书签")
            } catch {
                annotationController.notify("书签保存失败：\(error.localizedDescription)")
            }
        }
    }

    private func deleteLocalBookmark(_ bookmark: BookmarkEntry) {
        guard !isWritingLocalBookmark, bookmark.bookID == annotationBookID else { return }
        isWritingLocalBookmark = true
        localBookmarkRevision += 1
        Task {
            defer { isWritingLocalBookmark = false }
            do {
                try await container.bookmarkRepository.remove(
                    bookID: bookmark.bookID,
                    chapterURL: bookmark.chapterURL,
                    pageIndex: bookmark.pageIndex,
                    utf16Offset: bookmark.anchor.utf16Offset
                )
                guard bookmark.bookID == annotationBookID else { return }
                localBookmarks.removeAll { $0.id == bookmark.id }
                syncLocalBookmarkStatus()
                annotationController.notify("已移除书签")
            } catch {
                annotationController.notify("书签删除失败：\(error.localizedDescription)")
            }
        }
    }

    private func jumpToLocalBookmark(_ bookmark: BookmarkEntry) {
        followsSpeech = false
        let targetIndex: Int? = {
            if let idx = book.chapters.firstIndex(where: { $0.path == bookmark.chapterURL }) {
                return idx
            }
            if bookmark.chapterURL.hasPrefix("local-chapter-"),
               let parsed = Int(bookmark.chapterURL.dropFirst("local-chapter-".count)),
               (0..<chapterCount).contains(parsed) {
                return parsed
            }
            if let item = catalogChapters.first(where: { $0.url == bookmark.chapterURL }),
               (0..<chapterCount).contains(item.index) {
                return item.index
            }
            return nil
        }()
        guard let targetIndex else {
            annotationController.notify("书签章节不存在")
            return
        }
        let target = LocalBookmarkNavigationTarget.resolve(
            bookmark: bookmark,
            chapterIndex: targetIndex,
            chapterText: paging.chapters[targetIndex]?.text,
            usesOriginalEPUB: usesOriginalEPUB
        )
        goToChapter(
            target.chapterIndex,
            offset: target.initialTextOffset,
            pageIndex: target.pageIndex
        )
        catalogSearch = ""
        withAnimation(AppMotion.panel(reduceMotion: reduceMotion)) {
            panel = nil
            barsVisible = false
        }
    }

    private var localFilterBookScope: ReaderFilterBookScope? {
        guard book.format != .pdf else { return nil }
        return ReaderFilterBookScope(
            sourceID: "local",
            context: [
                "bookName": book.title,
                "author": book.author ?? "",
                "bookUrl": book.id
            ]
        )
    }

    private func filteredLocalText(_ raw: String) -> String {
        guard book.format != .pdf else { return raw }
        return ReaderContentFilterSnapshot.shared.snapshot.filter.forBook(localFilterBookScope).apply(to: raw)
    }

    private func filteredLocalContent(for content: LocalBookPublicationChapter) -> ReaderContentFilter.FilteredTextResult {
        filteredLocalContent(text: content.text, anchors: content.anchors)
    }

    private func filteredLocalContent(
        text: String,
        anchors: [String: Int]
    ) -> ReaderContentFilter.FilteredTextResult {
        LocalBookFilteredContentResolver.resolve(
            text: text,
            anchors: anchors,
            filter: ReaderContentFilterSnapshot.shared.snapshot.filter.forBook(localFilterBookScope),
            allowsFilter: book.format != .pdf
        )
    }

    private func localChapterContentRevision(_ content: LocalBookPublicationChapter) -> String {
        let base = content.contentRevision(
            bookID: book.id,
            textTransform: preferences.fanjianMode,
            retry: retryRevision
        )
        guard book.format != .pdf else { return base }
        return "\(base)-f\(contentFilterRevision)"
    }

    private var supportedLocalSelectionMenuItems: Set<ReaderSelectionMenuItem> {
        var items = Set(ReaderSelectionMenuItem.allCases)
        items.remove(.searchInBook)
        if book.format == .pdf {
            items.remove(.filterContent)
        }
        return items
    }


    private var allowsCustomLocalSwipeGestures: Bool {
        !barsVisible && panel == nil && !usesOriginalEPUB && !isClosingEPUB
    }

    private var currentSwipeActionContext: ReaderSwipeActionContext {
        let isPlayingCurrentBook = speechSession.readAloudBookID == LocalBookReadAloudSource.bookID(for: book)
            && speechSession.isPlaying
        return ReaderSwipeActionContext(
            isBookmarked: false,
            isDarkMode: theme.isDark,
            isMenuVisible: barsVisible,
            willPauseReadAloud: isPlayingCurrentBook,
            isReadAloudActive: isPlayingCurrentBook
        )
    }

    private func updateSwipeGestureHint(_ state: ReaderSwipeGestureHintState?) {
        if swipeGestureHint == nil && state != nil {
            didFireSwipeThresholdHaptic = false
        }
        if swipeGestureHint != state {
            swipeGestureHint = state
        }
    }

    private func handleChromeRightSwipeExit() {
        guard barsVisible, panel == nil, !isClosingEPUB else { return }
        let alreadyBuzzed = didFireSwipeThresholdHaptic
        didFireSwipeThresholdHaptic = false
        if !alreadyBuzzed {
            AppHaptics.light()
        }
        finish()
    }

    private func handleCustomSwipeGesture(_ direction: ReaderSwipeDirection, action: ReaderSwipeGestureAction) {
        guard supportedLocalCustomSwipeActions.contains(action) else { return }
        let alreadyBuzzed = didFireSwipeThresholdHaptic
        didFireSwipeThresholdHaptic = false
        if !alreadyBuzzed {
            AppHaptics.light()
        }
        switch action {
        case .exitReader:
            finish()
        case .toggleBookmark:
            toggleLocalBookmark()
        case .openCatalog:
            open(.contents)
        case .toggleNightMode:
            toggleNight()
        case .toggleReadAloud:
            if speechSession.readAloudBookID == LocalBookReadAloudSource.bookID(for: book) && speechSession.isPlaying {
                speechSession.pause()
            } else if !speech.isStarting && chapterCount > 0 {
                chooseListeningMode()
            }
        case .toggleMenu:
            setBars(!barsVisible)
        case .none, .openSourceSwitch:
            break
        }
    }

    private var isCurrentNativeContentReady: Bool {
        paging.chapters[chapter]?.pdfDisplayMode == pdfDisplayMode
    }

    private func canTrackLocalReadingSession(phase: ScenePhase? = nil) -> Bool {
        let isSceneActive = (phase ?? scenePhase) == .active
        let isViewVisible = isReaderVisible && typographyEditorSession == nil
        if usesOriginalEPUB {
            return LocalBookReadingSessionPolicy.canTrack(
                isSceneActive: isSceneActive,
                isViewVisible: isViewVisible,
                isClosing: isClosingEPUB,
                hasBlockingError: loadingError != nil || webError != nil,
                hasReadableContent: originalEPUBURL != nil
            )
        }
        return LocalBookReadingSessionPolicy.canTrack(
            isSceneActive: isSceneActive,
            isViewVisible: isViewVisible,
            isClosing: isClosingEPUB,
            hasBlockingError: loadingError != nil || paging.error != nil,
            hasReadableContent: (book.format != .pdf || pdf != nil) && isCurrentNativeContentReady
        )
    }

    private func syncLocalReadingSession(phase: ScenePhase? = nil) {
        readingSession.sync(
            bookID: annotationBookID,
            bookTitle: book.title,
            canTrack: canTrackLocalReadingSession(phase: phase)
        )
    }

    private func pauseLocalReadingSession() {
        readingSession.pause()
    }

    private func endLocalReadingSession() {
        readingSession.end()
    }

    private func finish() {
        isReaderVisible = false
        endLocalReadingSession()
        autoReadSession.end()
        if book.format == .epub {
            guard !isClosingEPUB else { return }
            isClosingEPUB = true
            Task {
                await library.saveProgress(id: book.id, chapter: chapter, progression: progression,
                    resourcePath: resourcePath, textOffset: textOffset, refreshShelf: true)
                closeReader()
            }
            return
        }
        save()
        closeReader()
    }

    private func closeReader() {
        // 从书架翻书进来的先合上封面再收起。
        if bookCloseAction?() == true { return }
        dismiss()
    }
    private var readerAlignment: NSTextAlignment {
        switch preferences.alignmentRaw {
        case 1: return .center
        case 2: return .right
        case 3: return .justified
        default: return .left
        }
    }
    private struct PDFOutlineRow: Identifiable {
        let id: String
        let title: String
        let page: Int
        let depth: Int
    }
    private static func outlineRows(_ document: PDFDocument) -> [PDFOutlineRow] {
        var result: [PDFOutlineRow] = []
        func visit(_ node: PDFOutline, depth: Int, path: String) {
            guard depth < 32, result.count < 10_000 else { return }
            if let destination = node.destination, let page = destination.page {
                let index = document.index(for: page)
                if index >= 0, index < document.pageCount {
                    result.append(PDFOutlineRow(id: path, title: node.label ?? "第 \(index + 1) 页", page: index, depth: max(depth - 1, 0)))
                }
            }
            for index in 0..<min(node.numberOfChildren, 10_000) {
                if let child = node.child(at: index) { visit(child, depth: depth + 1, path: path + ".\(index)") }
            }
        }
        if let outline = document.outlineRoot { visit(outline, depth: 0, path: "root") }
        return result
    }
}

private extension Array {
    subscript(safeLocal index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

private struct LocalPDFReader: UIViewRepresentable {
    let document: PDFDocument
    let pageIndex: Int
    let background: UIColor
    let onToggleChrome: () -> Void
    let onPage: (Int) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage, onToggleChrome: onToggleChrome) }
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = background
        view.document = document
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        context.coordinator.token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak view, weak coordinator = context.coordinator] _ in
            guard let view, let page = view.currentPage, let document = view.document else { return }
            coordinator?.onPage(document.index(for: page))
        }
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onPage = onPage
        context.coordinator.onToggleChrome = onToggleChrome
        view.backgroundColor = background
        if let current = view.currentPage, document.index(for: current) == pageIndex { return }
        if let page = document.page(at: pageIndex) { view.go(to: page) }
    }
    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        if let token = coordinator.token { NotificationCenter.default.removeObserver(token) }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onToggleChrome: () -> Void
        var onPage: (Int) -> Void
        var token: NSObjectProtocol?
        init(onPage: @escaping (Int) -> Void, onToggleChrome: @escaping () -> Void) {
            self.onPage = onPage; self.onToggleChrome = onToggleChrome
        }
        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let x = recognizer.location(in: view).x / max(view.bounds.width, 1)
            if x >= 0.3 && x <= 0.7 { onToggleChrome() }
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// A value snapshot keeps WebKit updates independent of scrolling and chrome changes.
private struct LocalPublicationStyle: Equatable {
    let css: String
    @MainActor init(preferences: ReaderPreferencesStore, theme: ReaderThemeOption, preservesPublisherStyles: Bool = false) {
        let color = UIColor(theme.textColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ink = "rgba(\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),\(a))"
        if preservesPublisherStyles {
            css = ":where(html){color-scheme:\(theme.isDark ? "dark" : "light");}:where(body){color:\(ink);}"
            return
        }
        let size = min(max(preferences.fontSize, 14), 32)
        let fontName = ReaderFontOption.normalizedFontName(preferences.fontName)
        let font = UIFont(name: fontName, size: size) ?? UIFont.systemFont(ofSize: size)
        let imported = ReaderAppearanceLibrary.shared.fonts.first { $0.postScriptName == fontName }
        let safeName = fontName.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let family = imported != nil ? "'MTSKImportedFont'" : (fontName.isEmpty ? "-apple-system" : "'\(safeName)'")
        let fontFace = imported.map {
            "@font-face{font-family:'MTSKImportedFont';src:url('mtsk-reader-font://resource/\($0.id.uuidString)');font-weight:normal;font-style:normal;}"
        } ?? ""
        let align = ["left", "center", "right", "justify"][min(max(preferences.alignmentRaw, 0), 3)]
        let cssWeight = max(100, min(900, 400 + Int(preferences.fontWeight.rounded() * 100)))
        let safeTitleSpacings = ReaderTypographyLimits.safeTitleSpacings(
            top: preferences.titleTopSpacing,
            bottom: preferences.titleBottomSpacing
        )
        css = """
        \(fontFace)
        html,body{background:transparent!important;color:\(ink)!important;-webkit-text-size-adjust:100%!important;}
        body{margin:0!important;padding:0 \(preferences.horizontalPadding)px!important;font-family:\(family)!important;font-size:\(size)px!important;font-weight:\(cssWeight)!important;line-height:\(font.lineHeight + preferences.lineSpacing)px!important;overflow-wrap:break-word;text-align:\(align)!important;}
        p,div,span,li{color:inherit!important;font-size:inherit!important;font-family:inherit!important;font-weight:inherit!important;line-height:inherit!important;letter-spacing:\(preferences.wordSpacing)px!important;}
        p{margin:0 0 \(preferences.paragraphSpacing)px!important;text-indent:\(preferences.headIndentCharacters)em!important;}
        h1,h2,h3{text-align:\(preferences.titleAlignmentRaw == 1 ? "center" : (preferences.titleAlignmentRaw == 2 ? "right" : "left"))!important;color:\(ink)!important;font-family:\(family)!important;font-size:\(size + preferences.titleFontSizeOffset)px!important;line-height:\(font.lineHeight + preferences.titleLineSpacing)px!important;margin:\(safeTitleSpacings.top)px 0 \(safeTitleSpacings.bottom)px!important;}
        img,svg{max-width:100%;}img{height:auto;}
        """
    }
}

private struct LocalEPUBFootnote: Identifiable {
    let path: String
    let url: URL
    var id: String { path }
}

private struct LocalEPUBFootnoteSheet: View {
    let footnote: LocalEPUBFootnote
    let root: URL
    let style: LocalPublicationStyle
    let background: Color
    let onClose: () -> Void
    let onOpenLink: (String) -> Void
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        if #available(iOS 16, *) {
            content.presentationDetents([.medium, .large])
        } else {
            content
        }
    }

    private var content: some View {
        CompatibleNavigationRoot {
            ZStack {
                background.ignoresSafeArea()
                if let error {
                    VStack(spacing: AppSpacing.compact) {
                        Text(error).multilineTextAlignment(.center)
                        Button("打开原页") { onOpenLink(footnote.path) }
                    }
                    .padding()
                } else {
                    LocalEPUBReader(url: footnote.url, root: root, initialProgression: 0, style: style, navigationRevision: 0,
                        onTap: {}, onPosition: { _ in loaded = true }, onLink: onOpenLink,
                        onError: { error = $0 }, isolatesFootnote: true)
                        .accessibilityHidden(!loaded)
                        .allowsHitTesting(loaded)
                    if !loaded { background.overlay { ProgressView("正在打开脚注…") } }
                }
            }
            .navigationTitle("脚注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭", action: onClose)
                        .accessibilityIdentifier("local.reader.footnote.close")
                }
            }
        }
    }
}

private struct LocalEPUBScrollPosition {
    let progression: Double
    let page: Int
    let totalPages: Int
    let restored: Bool
    let isAtAnchor: Bool
}

private struct LocalEPUBReader: UIViewRepresentable {
    let url: URL
    let root: URL
    let initialProgression: Double
    let style: LocalPublicationStyle
    let navigationRevision: Int
    let onTap: () -> Void
    let onPosition: (LocalEPUBScrollPosition) -> Void
    let onLink: (String) -> Void
    let onError: (String) -> Void
    var onFootnote: ((String) -> Void)? = nil
    var footnoteFocusRevision = 0
    var isolatesFootnote = false
    var adaptsWideTables = false
    var onImage: ((LocalEPUBImageReference?, Bool) -> Void)? = nil
    var fixedPageBackground: UIColor? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.setURLSchemeHandler(ReaderFontURLSchemeHandler(), forURLScheme: "mtsk-reader-font")
        config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "localProgress")
        config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "localTap")
        config.userContentController.addUserScript(WKUserScript(source: Self.observationScript,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        if onFootnote != nil {
            config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "localBookLink")
            config.userContentController.addUserScript(WKUserScript(source: Self.bookLinkScript,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            config.userContentController.addUserScript(WKUserScript(source: Self.wideTableScript,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        if onImage != nil {
            config.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "localBookImage")
            config.userContentController.addUserScript(WKUserScript(source: Self.bookImageScript,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        if fixedPageBackground != nil {
            config.userContentController.addUserScript(WKUserScript(source: Self.fixedPageScript,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        let fixedSurface = fixedPageBackground.map { LocalEPUBFixedPageSurface(webView: view, loadingBackground: $0) }
        context.coordinator.fixedSurface = fixedSurface
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "mtsk-local-publication-offline",
            encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#) {
                [weak view, weak coordinator = context.coordinator] list, error in
                guard let view, let coordinator, view.navigationDelegate === coordinator else { return }
                guard let list else {
                    coordinator.parent.onError("离线阅读配置失败：\(error?.localizedDescription ?? "未知错误")")
                    return
                }
                view.configuration.userContentController.add(list)
                coordinator.isReady = true
                coordinator.loadIfNeeded(view)
            }
        return fixedSurface.map { $0 as UIView } ?? view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        guard let webView = coordinator.fixedSurface?.webView ?? view as? WKWebView else { return }
        if let fixedPageBackground { coordinator.fixedSurface?.loadingBackground = fixedPageBackground }
        let refocus = coordinator.parent.footnoteFocusRevision != footnoteFocusRevision
        coordinator.parent = self
        coordinator.loadIfNeeded(webView)
        if refocus {
            webView.evaluateJavaScript("globalThis.mtskLocalReading?.footnoteReference?.focus({preventScroll: true})",
                in: nil, in: .defaultClient) { _ in }
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.isReady = false
        guard let view = coordinator.fixedSurface?.webView ?? view as? WKWebView else { return }
        view.navigationDelegate = nil
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "localProgress", contentWorld: .defaultClient)
        view.configuration.userContentController.removeScriptMessageHandler(forName: "localTap", contentWorld: .defaultClient)
        if coordinator.parent.onFootnote != nil {
            view.configuration.userContentController.removeScriptMessageHandler(forName: "localBookLink", contentWorld: .defaultClient)
        }
        if coordinator.parent.onImage != nil {
            view.configuration.userContentController.removeScriptMessageHandler(forName: "localBookImage", contentWorld: .defaultClient)
        }
    }

    private static let observationScript = #"""
    (() => {
        if (document.head && !document.querySelector('meta[name=viewport]')) {
            const viewport = document.createElementNS('http://www.w3.org/1999/xhtml', 'meta');
            viewport.name = 'viewport';
            viewport.content = 'width=device-width,initial-scale=1';
            document.head.appendChild(viewport);
        }
        // Some publications leave their media controls to scripts that are
        // disabled for offline reading. Expose WebKit's built-in controls.
        for (const media of document.querySelectorAll('audio, video')) {
            media.removeAttribute('autoplay');
            media.setAttribute('controls', '');
            if (media.localName === 'video') media.setAttribute('playsinline', '');
        }
        function epubTypes(element) {
            const value = element.getAttributeNS('http://www.idpf.org/2007/ops', 'type')
                ?? element.getAttribute('epub:type') ?? '';
            return value.split(/\s+/);
        }
        function roles(element) {
            return (element.getAttribute('role') ?? '').split(/\s+/);
        }
        const reading = {
            revision: 0,
            isNoteReference(link) {
                return epubTypes(link).includes('noteref') || roles(link).includes('doc-noteref');
            },
            isolateFootnote(anchor) {
                const body = document.body;
                if (!anchor || !body?.contains(anchor) || anchor === body) return false;
                let note = anchor.matches('a:empty') ? anchor.closest('p,li,dd,aside') ?? anchor : anchor;
                for (let target = anchor; target !== body; target = target.parentElement) {
                    if (epubTypes(target).some(type => type === 'footnote' || type === 'endnote' || type === 'rearnote') ||
                        roles(target).some(role => role === 'doc-footnote' || role === 'doc-endnote')) {
                        note = target;
                        break;
                    }
                }
                // Leave the note in its author-styled ancestors and keep its original base URL.
                for (let branch = note; branch !== body; branch = branch.parentElement) {
                    for (const sibling of Array.from(branch.parentElement.childNodes)) {
                        if (sibling === branch) continue;
                        if (sibling.style) sibling.style.setProperty('display', 'none', 'important');
                        else if (sibling.nodeType === Node.TEXT_NODE) sibling.remove();
                    }
                    branch.removeAttribute('hidden');
                    if (branch.getAttribute('aria-hidden') === 'true') branch.removeAttribute('aria-hidden');
                    if (getComputedStyle(branch).display === 'none')
                        branch.style.setProperty('display', 'block', 'important');
                    if (getComputedStyle(branch).visibility === 'hidden')
                        branch.style.setProperty('visibility', 'visible', 'important');
                }
                this.noteIsolated = true;
                return true;
            },
            metrics() {
                if (this.fixedLayout) {
                    return { revision: this.revision, progress: 0, total: 1, page: 0, isAtAnchor: !!this.anchor };
                }
                const surface = document.scrollingElement || document.documentElement;
                const height = Math.max(0, surface.scrollHeight - innerHeight);
                const total = Math.max(1, Math.ceil(surface.scrollHeight / Math.max(1, innerHeight)));
                const progress = height > 0 ? Math.min(1, Math.max(0, scrollY / height)) : 0;
                const isAtAnchor = !!this.anchor?.isConnected &&
                    Math.abs(this.anchor.getBoundingClientRect().top - this.anchorTop) <= 2;
                return { revision: this.revision, progress, total, isAtAnchor, page: Math.round(progress * (total - 1)) };
            }
        };
        globalThis.mtskLocalReading = reading;
        function report() {
            if (!reading.revision || reading.restoring || reading.fixedLayout) return;
            const metrics = reading.metrics();
            reading.lastReportedAtAnchor = metrics.isAtAnchor;
            window.webkit.messageHandlers.localProgress.postMessage(metrics);
        }
        reading.report = report;
        function reportLayout() {
            reading.resizeWideTables?.();
            report();
        }
        let start;
        addEventListener('touchstart', event => {
            const touch = event.touches[0];
            start = touch ? { x: touch.clientX, y: touch.clientY, time: Date.now() } : null;
        }, { passive: true });
        addEventListener('touchend', event => {
            const touch = event.changedTouches[0], origin = start;
            start = null;
            report();
            if (!origin || !touch || Date.now() - origin.time > 350 ||
                Math.hypot(touch.clientX - origin.x, touch.clientY - origin.y) > 12) return;
            if (event.target.closest?.('a,button,input,textarea,select,video,audio') || reading.previewImageForTarget?.(event.target) ||
                String(getSelection()).length) return;
            if (touch.clientX >= innerWidth * 0.2 && touch.clientX <= innerWidth * 0.8)
                window.webkit.messageHandlers.localTap.postMessage(true);
        }, { passive: true });
        let timer;
        addEventListener('scroll', () => {
            clearTimeout(timer);
            timer = setTimeout(report, 150);
        }, { passive: true });
        addEventListener('resize', reportLayout);
        new ResizeObserver(reportLayout).observe(document.documentElement);
    })();
    """#

    private static let fixedPageScript = #"""
    globalThis.mtskLocalReading.prepareFixedCanvas = () => {
        function size(width, height) {
            // WebKit caps numeric viewport dimensions at 10,000 CSS pixels.
            return Number.isFinite(width) && Number.isFinite(height) &&
                width > 0 && height > 0 && width <= 10000 && height <= 10000 ? { width, height } : null;
        }
        const root = document.documentElement;
        if (root.localName === 'svg' && root.namespaceURI === 'http://www.w3.org/2000/svg') {
            const box = root.getAttribute('viewBox')?.trim().split(/[\s,]+/).map(Number);
            const canvas = box?.length === 4 && box.every(Number.isFinite) ? size(box[2], box[3]) : null;
            if (canvas) {
                root.setAttribute('width', '100%');
                root.setAttribute('height', '100%');
            }
            return canvas ?? {};
        }
        if (!document.head) return {};
        const [viewport, ...additionalViewports] = document.head.querySelectorAll('meta[name="viewport" i]');
        if (!viewport) return {};
        const dimensions = {};
        for (const match of viewport.content.matchAll(/(?:^|[,\s;])(width|height)\s*=\s*([^,\s;]+)/gi)) {
            dimensions[match[1].toLowerCase()] ??= Number(match[2]);
        }
        const canvas = size(dimensions.width, dimensions.height);
        const width = canvas?.width ?? 'device-width';
        const height = canvas?.height ?? 'device-height';
        for (const additional of additionalViewports) additional.remove();
        viewport.content = "width=" + width + ",height=" + height + ",initial-scale=1,minimum-scale=1,maximum-scale=1";
        return canvas ?? {};
    };
    """#

    private static let bookLinkScript = """
    document.addEventListener('click', event => {
        if (event.defaultPrevented || event.button > 0) return;
        const link = event.target.closest?.('a');
        const reading = globalThis.mtskLocalReading;
        if (!link || !reading) return;
        const href = link.getAttribute('href') ?? link.getAttributeNS('http://www.w3.org/1999/xlink', 'href');
        if (href === null) return;
        let destination;
        try { destination = new URL(href, link.baseURI); }
        catch { return; }
        if (destination.protocol !== 'file:') return;
        event.preventDefault();
        const isFootnote = !!destination.hash && reading.isNoteReference(link);
        if (isFootnote) reading.footnoteReference = link;
        window.webkit.messageHandlers.localBookLink.postMessage({
            url: destination.href, isFootnote, position: reading.metrics()
        });
    }, true);
    """

    private static let bookImageScript = """
    (() => {
        const reading = globalThis.mtskLocalReading;
        function previewImageForTarget(target) {
            const image = target.closest?.('img,image');
            if (!image || image.closest('a,button,input,textarea,select,video,audio,[contenteditable=true]')) return null;
            const svg = image.namespaceURI === 'http://www.w3.org/2000/svg';
            const href = svg ? image.getAttribute('href') || image.getAttributeNS('http://www.w3.org/1999/xlink', 'href')
                : image.currentSrc || image.getAttribute('src');
            if (!href) return null;
            try {
                const url = new URL(href, image.baseURI);
                return url.protocol === 'file:' ? { image, url } : null;
            } catch {
                return null;
            }
        }
        reading.previewImageForTarget = previewImageForTarget;
        document.addEventListener('click', event => {
            if (event.defaultPrevented || event.button > 0 || reading.restoring ||
                !reading.revision || String(getSelection()).length) return;
            const target = previewImageForTarget(event.target);
            if (!target) return;
            const { image, url } = target;
            const bounds = image.getBoundingClientRect();
            const visibleWidth = Math.min(innerWidth, bounds.right) - Math.max(0, bounds.left);
            const visibleHeight = Math.min(innerHeight, bounds.bottom) - Math.max(0, bounds.top);
            const alt = image.getAttribute('alt') || image.getAttribute('aria-label') ||
                image.closest('figure')?.querySelector('figcaption')?.textContent || '';
            event.preventDefault();
            window.webkit.messageHandlers.localBookImage.postMessage({
                url: url.href, alt: alt.trim(), fillsViewport: visibleWidth >= innerWidth * 0.8 && visibleHeight >= innerHeight * 0.8,
                position: reading.metrics()
            });
        }, true);
    })();
    """

    private static let wideTableScript = #"""
    (() => {
        const reading = globalThis.mtskLocalReading;
        const html = 'http://www.w3.org/1999/xhtml';
        let refreshTables;
        reading.prepareWideTables = label => {
            if (refreshTables) {
                refreshTables();
                return;
            }
            const tables = Array.from(document.getElementsByTagNameNS(html, 'table'))
                .filter(table => !table.parentElement.closest('table'));
            if (!tables.length) return;
            const wrappers = new Map();
            let viewportWidth, viewportHeight;
            const pixels = value => parseFloat(value) || 0;

            function measure(table) {
                const parent = table.parentElement;
                const style = getComputedStyle(parent);
                const bounds = parent.getBoundingClientRect();
                const left = pixels(style.paddingLeft), right = pixels(style.paddingRight);
                const contentWidth = parent.clientWidth - left - right;
                const viewportSpace = style.direction === 'rtl'
                    ? bounds.right - right - pixels(style.borderRightWidth)
                    : viewportWidth - bounds.left - left - pixels(style.borderLeftWidth);
                const available = Math.floor(Math.min(contentWidth, viewportSpace));
                const width = table.getBoundingClientRect().width;
                const margins = getComputedStyle(table);
                const occupied = width + Math.max(0, pixels(margins.marginLeft)) + Math.max(0, pixels(margins.marginRight));
                if (width <= 0 || available <= 0 || occupied <= available + 1) return null;
                for (let ancestor = parent; ancestor && ancestor !== document.body; ancestor = ancestor.parentElement) {
                    if (/^(auto|scroll)$/.test(getComputedStyle(ancestor).overflowX)
                        && ancestor.scrollWidth > ancestor.clientWidth + 1) return null;
                }
                return { table, width, available };
            }

            const sizing = document.createElementNS(html, 'style');
            sizing.textContent = 'mtsk-table-scroll > table { min-width:var(--mtsk-author-table-width)!important; }';
            document.head?.appendChild(sizing);
            refreshTables = () => {
                viewportWidth = document.documentElement.clientWidth;
                viewportHeight = innerHeight;
                if (viewportWidth <= 0) return;
                const anchor = !reading.restoring && reading.lastReportedAtAnchor ? reading.anchor : null;
                const focused = document.activeElement;
                const offsets = new Map();
                // Measure in the publisher's original hierarchy before deciding which tables need scrolling.
                for (const [table, wrapper] of wrappers) {
                    offsets.set(table, wrapper.scrollLeft);
                    wrapper.replaceWith(table);
                }
                wrappers.clear();
                const wideTables = tables.map(measure).filter(Boolean);
                for (const { table, width, available } of wideTables) {
                    const wrapper = document.createElementNS(html, 'mtsk-table-scroll');
                    wrapper.style.cssText = 'display:block;box-sizing:border-box;min-width:0;width:100%;overflow-x:auto';
                    wrapper.style.maxWidth = `${available}px`;
                    wrapper.style.setProperty('--mtsk-author-table-width', `${width}px`);
                    wrapper.setAttribute('role', 'region');
                    wrapper.setAttribute('aria-label', table.caption?.textContent.trim() || label);
                    wrapper.tabIndex = 0;
                    table.replaceWith(wrapper);
                    wrapper.appendChild(table);
                    wrappers.set(table, wrapper);
                }
                for (const [table, wrapper] of wrappers) wrapper.scrollLeft = offsets.get(table) ?? 0;
                if (focused !== document.activeElement) focused?.focus({ preventScroll: true });
                if (anchor?.isConnected) {
                    scrollTo(scrollX, scrollY + anchor.getBoundingClientRect().top - reading.anchorTop);
                    reading.anchorTop = anchor.getBoundingClientRect().top;
                }
            };
            reading.resizeWideTables = () => {
                if (document.documentElement.clientWidth !== viewportWidth || innerHeight !== viewportHeight) refreshTables();
            };
            let scheduled = false;
            function refreshAfterLoad() {
                if (scheduled) return;
                scheduled = true;
                requestAnimationFrame(() => {
                    scheduled = false;
                    refreshTables();
                    reading.report();
                });
            }
            document.fonts?.addEventListener('loadingdone', refreshAfterLoad);
            document.addEventListener('load', event => {
                if (event.target.closest?.('table')) refreshAfterLoad();
            }, true);
            refreshTables();
        };
    })();
    """#

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private struct Request: Equatable {
            let document: URL
            let fragment: String?
            let revision: Int

            init(url: URL, revision: Int) {
                var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
                fragment = components?.fragment
                components?.fragment = nil
                components?.query = nil
                document = components?.url ?? url
                self.revision = revision
            }
        }

        var parent: LocalEPUBReader
        var isReady = false
        weak var fixedSurface: LocalEPUBFixedPageSurface?
        private var request: Request?
        private var navigation: WKNavigation?
        private var appliedStyle: LocalPublicationStyle?
        private var positionRevision = 0
        private var restoredRevision: Int?

        init(_ parent: LocalEPUBReader) { self.parent = parent }

        func loadIfNeeded(_ view: WKWebView) {
            guard isReady else { return }
            let next = Request(url: parent.url, revision: parent.navigationRevision)
            let previous = request
            request = next
            if previous?.document != next.document {
                positionRevision += 1
                restoredRevision = nil
                appliedStyle = nil
                fixedSurface?.beginPageLoad()
                navigation = view.loadFileURL(next.document, allowingReadAccessTo: parent.root)
            } else if navigation == nil, previous != next || appliedStyle != parent.style {
                applyPosition(view, request: next, preservePosition: previous == next)
            }
        }

        private func applyPosition(_ view: WKWebView, request: Request, preservePosition: Bool) {
            positionRevision += 1
            let revision = positionRevision
            restoredRevision = nil
            appliedStyle = parent.style
            let arguments: [String: Any] = [
                "revision": revision, "fragment": request.fragment ?? "", "css": parent.style.css,
                "progression": parent.initialProgression, "preservePosition": preservePosition,
                "isolatesFootnote": parent.isolatesFootnote, "adaptsWideTables": parent.adaptsWideTables,
                "fixedLayout": fixedSurface != nil,
                "tableScrollLabel": String(localized: "可横向滚动的表格")
            ]
            view.callAsyncJavaScript("""
                const reading = globalThis.mtskLocalReading;
                reading.revision = revision;
                reading.restoring = true;
                reading.fixedLayout = fixedLayout;
                const html = 'http://www.w3.org/1999/xhtml';
                if (document.head) {
                    if (!reading.style) {
                        reading.style = document.createElementNS(html, 'style');
                        document.head.appendChild(reading.style);
                    }
                    reading.style.textContent = css;
                }
                const target = fragment ? document.getElementById(fragment) || document.getElementsByName?.(fragment)?.[0] : null;
                if (fixedLayout) {
                    // The native viewport is about to change. Report the page before waiting on layout in WebKit.
                    reading.pageCanvas ??= reading.prepareFixedCanvas();
                    reading.anchor = target;
                    reading.restoring = false;
                    return { ...reading.metrics(), canvas: reading.pageCanvas };
                }
                const ratio = preservePosition ? reading.metrics().progress : progression;
                if (isolatesFootnote && !reading.noteIsolated && !reading.isolateFootnote(target)) return null;
                await document.fonts?.ready;
                await new Promise(resolve => requestAnimationFrame(resolve));
                if (reading.revision !== revision) return null;
                if (adaptsWideTables) reading.prepareWideTables(tableScrollLabel);
                const anchor = !preservePosition && !isolatesFootnote ? target : null;
                if (anchor) {
                    anchor.scrollIntoView();
                } else {
                    const surface = document.scrollingElement || document.documentElement;
                    scrollTo(0, Math.max(0, surface.scrollHeight - innerHeight) * Math.min(1, Math.max(0, ratio)));
                }
                await new Promise(resolve => requestAnimationFrame(resolve));
                if (reading.revision !== revision) return null;
                if (!preservePosition) {
                    reading.anchor = anchor;
                    reading.anchorTop = anchor?.getBoundingClientRect().top;
                }
                const metrics = reading.metrics();
                reading.lastReportedAtAnchor = metrics.isAtAnchor;
                reading.restoring = false;
                return metrics;
                """, arguments: arguments, in: nil, in: .defaultClient) { [weak self] result in
                guard let self, self.isReady, self.positionRevision == revision else { return }
                switch result {
                case .success(let metrics):
                    if self.parent.isolatesFootnote && !(metrics is [String: Any]) {
                        self.parent.onError("书中找不到这条脚注。")
                        return
                    }
                    if let fixedSurface = self.fixedSurface {
                        let coordinates = (metrics as? [String: Any])?["canvas"] as? [String: Any]
                        let size: CGSize?
                        if let width = coordinates?["width"] as? Double, let height = coordinates?["height"] as? Double,
                           width.isFinite, height.isFinite, width > 0, height > 0 {
                            size = CGSize(width: width, height: height)
                        } else { size = nil }
                        fixedSurface.showPage(canvas: size, resetZoom: !preservePosition)
                    }
                    self.restoredRevision = revision
                    self.publishPosition(metrics, restored: true)
                case .failure(let error):
                    self.parent.onError("阅读位置无法恢复：\(error.localizedDescription)")
                }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard isReady, message.frameInfo.isMainFrame else { return }
            if message.name == "localTap" {
                parent.onTap()
            } else if message.name == "localProgress" {
                publishPosition(message.body, restored: false)
            } else if message.name == "localBookImage", let onImage = parent.onImage,
                      let data = message.body as? [String: Any], let position = data["position"] as? [String: Any],
                      let restoredRevision, position["revision"] as? Int == restoredRevision,
                      let value = data["url"] as? String, let url = URL(string: value) {
                let image = relativeBookLink(url).flatMap {
                    LocalEPUBImageReference(path: $0, root: parent.root, alternativeText: data["alt"] as? String ?? "")
                }
                publishPosition(position, restored: false)
                onImage(image, data["fillsViewport"] as? Bool == true)
            } else if message.name == "localBookLink", let link = message.body as? [String: Any],
                      let value = link["url"] as? String, let url = URL(string: value), let path = relativeBookLink(url) {
                if let position = link["position"] { publishPosition(position, restored: false) }
                if link["isFootnote"] as? Bool == true { parent.onFootnote?(path) }
                else { parent.onLink(path) }
            }
        }

        private func publishPosition(_ value: Any, restored: Bool) {
            guard let restoredRevision, let metrics = value as? [String: Any],
                  metrics["revision"] as? Int == restoredRevision,
                  let progress = metrics["progress"] as? Double, progress.isFinite,
                  let page = metrics["page"] as? Int, let total = metrics["total"] as? Int, total > 0 else { return }
            parent.onPosition(LocalEPUBScrollPosition(progression: min(max(progress, 0), 1),
                page: min(max(page, 0), total - 1), totalPages: total,
                restored: restored, isAtAnchor: metrics["isAtAnchor"] as? Bool == true))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation === self.navigation, let request else { return }
            self.navigation = nil
            applyPosition(webView, request: request, preservePosition: false)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, let path = relativeBookLink(url) else {
                decisionHandler(.cancel)
                return
            }
            if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame != false {
                decisionHandler(.cancel)
                parent.onLink(path)
            } else {
                decisionHandler(.allow)
            }
        }

        private func relativeBookLink(_ url: URL) -> String? {
            guard url.isFileURL else { return nil }
            let prefix = parent.root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(prefix) else { return nil }
            let relative = String(path.dropFirst(prefix.count))
            let encoded = relative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "%#?"))) ?? relative
            let fragment = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedFragment
            return encoded + (fragment.map { "#" + $0 } ?? "")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard navigation === self.navigation else { return }
            self.navigation = nil
            let failure = error as NSError
            guard failure.domain != NSURLErrorDomain || failure.code != NSURLErrorCancelled else { return }
            parent.onError("章节打开失败：\(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.webView(webView, didFail: navigation, withError: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.onError("阅读页面已释放，轻点重试。")
        }
    }
}
