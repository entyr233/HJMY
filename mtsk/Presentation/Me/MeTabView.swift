//
//  MeTabView.swift
//  mtsk
//
//  Created by Codex on 2026/3/20.
//

import SwiftUI
import UniformTypeIdentifiers
import JavaScriptCore
import UIKit

struct MeTabView: View {
    @EnvironmentObject private var container: DependencyContainer
    @StateObject var viewModel: MeViewModel
    let initialDestination: MeDestination?
    /// 云备份页里的「本地书库」用；为 nil 时不显示该分区。
    let localLibrary: LocalBookLibrary?
    @State private var selectedDestination: MeDestination?
    @State private var showsDictionaryRules = false
    @ObservedObject private var ttsProfiles = TTSProfileStore.shared
    @AppStorage("bs_autoAddOnRead") private var autoAddOnRead = false
    @AppStorage("bs_sortType") private var sortTypeRaw = BookshelfSortMode.mixed.rawValue
    @AppStorage("bs_updateType") private var updateTypeRaw = BookshelfUpdatePolicy.everyHalfHour.rawValue
    @AppStorage("bs_notifyOnUpdate") private var notifyOnUpdate = false
    @AppStorage("autoRead") private var autoRead = false
    @AppStorage("bs_tapCoverOpensDetail") private var tapCoverOpensDetail = false
    @AppStorage("bs_showUpdateBadge") private var showsUpdateBadge = true
    @AppStorage("sourceCheck.showBanner") private var showSourceCheckBanner = false
    @AppStorage(BookOpenAnimationPreference.key) private var bookOpenAnimation = true
    @AppStorage(ReadingStatsHomePreference.key) private var showHomeReadingStats = ReadingStatsHomePreference.defaultValue

    init(viewModel: MeViewModel, initialDestination: MeDestination? = nil, localLibrary: LocalBookLibrary? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.initialDestination = initialDestination
        self.localLibrary = localLibrary
    }

    var body: some View {
        List {
            if PremiumAvailability.isEntryVisible() {
                PremiumEntrySection(store: container.entitlementStore)
            }

            AppearanceSettingsSection(store: container.skinStore, premiumGate: container.premiumGate)

            Section {
                Group {
                    Picker("书架排序方式", selection: $sortTypeRaw) {
                        ForEach(BookshelfSortMode.allCases) { mode in
                            Text(mode.title).tag(mode.rawValue)
                        }
                    }
                    Picker("书架更新策略", selection: $updateTypeRaw) {
                        ForEach(BookshelfUpdatePolicy.allCases) { policy in
                            Text(policy.title).tag(policy.rawValue)
                        }
                    }
                    .onChangeCompat(of: updateTypeRaw) { _ in
                        BookshelfBackgroundRefreshScheduler.shared.scheduleFromCurrentSettings()
                    }
                    Toggle("新章节通知", isOn: $notifyOnUpdate)
                        .accessibilityIdentifier("settings.bookshelf.notifyOnUpdate")
                        .onChangeCompat(of: notifyOnUpdate) { enabled in
                            if enabled {
                                BookshelfUpdateNotificationService.shared.requestAuthorizationIfNeeded()
                            }
                        }
                    Toggle("显示书架更新标记", isOn: $showsUpdateBadge)
                        .accessibilityIdentifier("settings.bookshelf.updateBadge")
                    Toggle("启动后继续上次阅读", isOn: $autoRead)
                }
                Group {
                    Toggle("开始阅读自动加入书架", isOn: $autoAddOnRead)
                    Toggle("点击书封进入详情页", isOn: $tapCoverOpensDetail)
                        .accessibilityIdentifier("settings.bookshelf.tapDetail")
                    Toggle("打开书籍时播放翻书动画", isOn: $bookOpenAnimation)
                        .accessibilityIdentifier("settings.bookshelf.openAnimation")
                    Toggle(String(localized: "首页显示统计"), isOn: $showHomeReadingStats)
                        .accessibilityIdentifier("settings.home.readingStatsTab")
                    Toggle("显示书源检测进度条", isOn: $showSourceCheckBanner)
                }
            } header: {
                Text("书架与首页")
            } footer: {
                Text("「新章节通知」按更新策略检测到新章节时发送系统通知；关闭通知不影响书架内显示更新标记。关闭「显示书源检测进度条」时，书架顶部不显示“快速检测中”，检测完成后仅提示结果。")
            }

            Section {
                settingsRow(title: String(localized: "文本阅读"), destination: .readerSettings)
                settingsRow(title: String(localized: "漫画阅读"), destination: .comicReaderSettings)
                NavigationLink {
                    TTSConfigSettingsView()
                } label: {
                    HStack {
                        Text("听书设置")
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(ttsProfiles.activeProfile.name)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .accessibilityIdentifier("settings.tts")
                Button("词典规则") { showsDictionaryRules = true }
            } header: {
                Text("阅读与听书")
            } footer: {
                Text("文本、漫画与听书设置各自独立；前往「听书设置」可直接管理语音服务与语音包。")
            }

            Section {
                settingsRow(title: String(localized: "搜索设置"), destination: .searchSettings)
                settingsRow(title: String(localized: "存储与缓存管理"), destination: .cacheManagement)
            } header: {
                Text("搜索与存储")
            } footer: {
                Text("管理搜索历史、结果过滤方式，以及临时缓存、离线下载与搜索历史占用的存储空间。")
            }
        }
        .appReadableListWidth()
        .compatibleNavigationDestination(item: $selectedDestination) { destination in
            destinationView(for: destination)
        }
        .inkScrollBackground()
        .sheet(isPresented: $showsDictionaryRules) { ReaderDictionaryRulesView() }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .hidesNavigationBarCompat(false)
        .task {
            await viewModel.loadSummary()
        }
        .onAppear {
            if selectedDestination == nil {
                selectedDestination = initialDestination
            }
        }
        .alert("提示", isPresented: Binding(
            get: { selectedDestination != .cloudBackup && viewModel.actionMessage != nil },
            set: { newValue in
                if !newValue {
                    viewModel.dismissMessage()
                }
            }
        )) {
            Button("知道了", role: .cancel) {
                viewModel.dismissMessage()
            }
        } message: {
            Text(viewModel.actionMessage ?? "")
        }
        .pageLifecycleLog("MeTabView") {
            "destination=\(selectedDestination?.rawValue ?? "root")"
        }
    }

    private var currentSortTitle: String {
        BookshelfSortMode.fromPersistedValue(sortTypeRaw).title
    }

    private var currentUpdateTitle: String {
        BookshelfUpdatePolicy.fromPersistedValue(updateTypeRaw).title
    }

    private func settingsRow(title: String, value: String? = nil, destination: MeDestination) -> some View {
        Button {
            selectedDestination = destination
        } label: {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                if let value, !value.isEmpty {
                    Text(value)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AppRowHighlightButtonStyle())
    }

    @ViewBuilder
    private func destinationView(for destination: MeDestination) -> some View {
        Group {
            switch destination {
            case .readerSettings:
                ReaderSettingsPage()
            case .searchSettings:
                SearchSettingsPage()
            case .bookshelfSettings:
                BookshelfSettingsPage()
            case .comicReaderSettings:
                ComicReaderSettingsPage()
            case .rssSubscriptions:
                RSSSubscriptionsPage(container: container)
            case .sourceDebugger:
                SourceDebuggerSettingsPage(container: container)
            case .cacheManagement:
                CacheManagementPage(viewModel: viewModel)
            case .cloudBackup:
                CloudBackupPage(viewModel: viewModel, localLibrary: localLibrary)
            case .about:
                AboutPage(viewModel: viewModel)
            case .readingStats:
                ReadingStatsPage(viewModel: ReadingStatsViewModel(repository: container.readingStatsRepository))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .hidesNavigationBarCompat(false)
    }
}

private struct ReaderSettingsPage: View {
    private struct TypographyEditorPresentation: Identifiable {
        let id = UUID()
        let context: ReaderLivePreviewContext
    }

    @ObservedObject private var appearance = ReaderAppearanceLibrary.shared
    @ObservedObject private var presetStore = ReaderLayoutPresetStore.shared
    @StateObject private var appearancePreferences = ReaderPreferencesStore()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.windowMetrics) private var windowMetrics
    @State private var appearanceManagerMode: ReaderAppearanceManagerMode?
    @State private var globalAppearanceDraft: ReaderBookAppearanceDraft?
    @State private var typographyEditorPresentation: TypographyEditorPresentation?
    @State private var paywallFeature: PremiumFeature?
    @State private var themeSelectionTask: Task<Void, Never>?
    @AppStorage("reader.theme.index") private var themeIndex = 0
    @AppStorage("fanjianZi") private var fanjianMode = 0
    @AppStorage("tr_iPadDoubleCol") private var iPadDoubleCol = false
    @AppStorage("changLiang") private var keepScreenOn = false
    @AppStorage("tr_autoHomeIndicator") private var autoHideHomeIndicator = true
    @AppStorage("reader.page.turn.animation") private var pageTurnAnimationEnabled = true
    @State private var showsTapZoneEditor = false
    @AppStorage(ReaderPrefetchPolicy.forwardCountKey) private var prefetchForwardCount = ReaderPrefetchPolicy.normalForwardCount
    @AppStorage("tr_useLongPress") private var longPressSelectText = true
    @AppStorage(ReaderPreferencesStore.readerTutorialNeverShowKey) private var hidesReaderTutorial = false

    private var currentWindowSafeAreaInsets: UIEdgeInsets {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        if let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first {
            return window.safeAreaInsets
        }
        #endif
        return .zero
    }

    private var activePresetSummary: String {
        switch presetStore.matchState(for: appearancePreferences.currentLayoutPreferences, deviceClass: windowMetrics.readerDeviceClass) {
        case .exact(let entry):
            return entry.name
        case .modified(let entry):
            return "\(entry.name) · 已修改"
        case .unsaved:
            return "自定义排版"
        }
    }

    private var typographyDetailSummary: String {
        let headerStatus = appearancePreferences.showChapterTitle ? "页眉开" : "页眉关"
        let footerStatus = appearancePreferences.pageInfoVisibility.showsFooter ? "页脚开" : "页脚关"
        return "字号 \(Int(appearancePreferences.fontSize)) · 行距 \(Int(appearancePreferences.lineSpacing)) · \(headerStatus) · \(footerStatus)"
    }

    private func openTypographyEditor() {
        appearancePreferences.syncStandardPreferencesFromDefaults()
        let context = ReaderLivePreviewContext.sample(
            referenceViewportSize: windowMetrics.size,
            referenceSafeAreaInsets: currentWindowSafeAreaInsets,
            theme: appearance.theme(for: themeIndex),
            allowsDoubleColumn: iPadDoubleCol,
            turnPageType: appearancePreferences.turnPageType
        )
        typographyEditorPresentation = TypographyEditorPresentation(context: context)
    }

    private var fontNameBinding: Binding<String> {
        Binding(
            get: { appearancePreferences.fontName },
            set: { newValue in
                appearancePreferences.fontName = newValue
                ReaderPreferencesStore.notifyStandardLayoutReloaded(in: .standard)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Button {
                    themeSelectionTask?.cancel()
                    appearancePreferences.syncStandardPreferencesFromDefaults()
                    themeSelectionTask = Task {
                        do {
                            globalAppearanceDraft = try await appearancePreferences.editGlobalAppearance(
                                using: appearance,
                                systemIsDark: colorScheme == .dark
                            )
                        } catch is CancellationError {
                        } catch let required as PremiumRequiredError {
                            paywallFeature = required.feature
                        } catch {}
                    }
                } label: {
                    HStack {
                        Text("全局昼夜阅读方案")
                        Spacer()
                        Text(appearancePreferences.hasEnabledGlobalAppearance ? "已启用" : "未启用")
                            .foregroundStyle(appearancePreferences.hasEnabledGlobalAppearance ? XiangseStyle.accent : .secondary)
                    }
                }
                .accessibilityIdentifier("reader.settings.globalAppearance")
                Picker("默认背景", selection: Binding(
                    get: { appearance.theme(for: themeIndex).storageIndex },
                    set: { nextIndex in
                        let option = appearance.theme(for: nextIndex)
                        guard option.storageIndex != themeIndex else { return }
                        themeSelectionTask?.cancel()
                        themeSelectionTask = Task {
                            do {
                                try await appearance.requireThemeSelection(option)
                                themeIndex = option.storageIndex
                            } catch is CancellationError {
                            } catch let required as PremiumRequiredError {
                                paywallFeature = required.feature
                            } catch {}
                        }
                    }
                )) {
                    ForEach(appearance.themeOptions) { option in
                        Text(option.title).tag(option.storageIndex)
                    }
                }
                .accessibilityIdentifier("reader.settings.defaultBackground")
                Button("自定义背景与 XMS 主题") { appearanceManagerMode = .backgrounds }
                    .accessibilityIdentifier("reader.settings.manageBackgrounds")
                Picker("字体", selection: fontNameBinding) {
                    ForEach(appearance.fontOptions.filter { $0.fontName.isEmpty || UIFont(name: $0.fontName, size: 20) != nil }) { option in
                        Text(option.title).tag(option.fontName)
                    }
                }
                Button("字体管理") { appearanceManagerMode = .fonts }
                    .accessibilityIdentifier("reader.settings.manageFonts")
                Button {
                    openTypographyEditor()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("排版设置")
                                .foregroundStyle(.primary)
                            Text(typographyDetailSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(activePresetSummary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .accessibilityIdentifier("reader.settings.typographyEditor")
            } header: {
                Text("字体与排版（默认值）")
            } footer: {
                Text("在「排版设置」中可实时预览并调整正文、标题、页眉、页脚与自定义排版方案。优先级：单书独立方案 > 全局昼夜方案 > 默认阅读设置。")
            }

            Section {
                Picker("繁简转换", selection: $fanjianMode) {
                    ForEach(ReaderChineseConversionMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
            } header: {
                Text("文字转换")
            } footer: {
                Text("听书服务商、语速与语音包已独立至「设置 → 听书设置」。")
            }

            Section("设备行为") {
                Toggle("阅读时屏幕常亮", isOn: $keepScreenOn)
                Toggle("阅读时自动深色模式", isOn: Binding(
                    get: { appearancePreferences.globalOrStandardAutoDarkMode },
                    set: { appearancePreferences.setGlobalOrStandardAutoDarkMode($0, systemIsDark: colorScheme == .dark) }
                ))
                if appearancePreferences.hasEnabledGlobalAppearance {
                    Text("当前已启用全局昼夜方案，此开关同步控制全局方案是否跟随系统切换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("阅读时自动隐藏小横条", isOn: $autoHideHomeIndicator)
                ReaderStatusBarSettings()
                Text("控制系统状态栏的时间、信号和电量。章节标题、阅读进度、时间与电池请在上方「排版设置」中调整。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("轻点翻页动画", isOn: $pageTurnAnimationEnabled)
                Text("关闭后，轻点直接翻页，手指滑动仍跟手翻页。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("小说自动预缓存", selection: $prefetchForwardCount) {
                    ForEach(ReaderPrefetchPolicy.forwardCountChoices, id: \.self) { count in
                        Text("后续 \(count) 章").tag(count)
                    }
                }
                Toggle("宽屏时双栏阅读", isOn: $iPadDoubleCol)
            }

            Section("交互") {
                NavigationLink {
                    ReaderInteractionSettingsPage()
                } label: {
                    HStack {
                        Text("阅读交互")
                        Spacer()
                        Text("滑动、点击与选字")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("reader.settings.interaction")
            }
        }
        .appReadableListWidth()
        .sheet(item: $appearanceManagerMode) { mode in
            ReaderAppearanceManager(fontName: fontNameBinding, themeIndex: $themeIndex, mode: mode)
        }
        .sheet(item: $globalAppearanceDraft) { draft in
            ReaderBookAppearanceEditor(draft: draft, preferences: appearancePreferences, appearance: appearance)
        }
        .sheet(isPresented: $showsTapZoneEditor) {
            ReaderTapZoneEditor()
        }
        .premiumPaywallSheet(feature: $paywallFeature)
        .background(
            Color.clear
                .fullScreenCover(item: $typographyEditorPresentation) { presentation in
                    ReaderUnifiedTypographyEditorView(
                        preferences: appearancePreferences,
                        presetStore: presetStore,
                        appearance: appearance,
                        previewContext: presentation.context,
                        forceStandardScope: true,
                        bookID: nil,
                        allowsDialogueHighlight: false,
                        showDialogueHighlight: false,
                        onDidCommit: { _ in
                            ReaderPreferencesStore.notifyStandardLayoutReloaded(in: .standard)
                        },
                        onDidCancel: {}
                    )
                }
        )
        .onAppear { appearancePreferences.syncStandardPreferencesFromDefaults() }
        .onDisappear { themeSelectionTask?.cancel() }
        .inkScrollBackground()
        .navigationTitle("文本阅读")
        .pageLifecycleLog("ReaderSettingsPage") {
            "fontSize=\(Int(appearancePreferences.fontSize)) lineSpacing=\(Int(appearancePreferences.lineSpacing)) headIndent=\(Int(appearancePreferences.headIndentCharacters))"
        }
    }
}

private struct SearchSettingsPage: View {
    @AppStorage("search_showHis") private var showSearchHistory = true
    @AppStorage("search_showRel") private var showSearchRel = true
    @AppStorage("search_filterResultT") private var resultFilterRaw = SearchResultFilterMode.noFilter.rawValue
    @AppStorage("search_filterSourceT") private var sourceTypeFilterRaw = SearchSourceTypeFilter.all.rawValue
    @AppStorage("search.prioritizeUsedSources") private var prioritizeUsedSources = true

    var body: some View {
        Form {
            Section("展示内容") {
                Toggle("显示搜索历史", isOn: $showSearchHistory)
                Toggle("输入时显示联想词", isOn: $showSearchRel)
            }

            Section {
                Picker("书源类型筛选", selection: $sourceTypeFilterRaw) {
                    ForEach(SearchSourceTypeFilter.allCases) { filter in
                        Text(filter.title).tag(filter.rawValue)
                    }
                }
                Picker("搜索结果过滤方式", selection: $resultFilterRaw) {
                    ForEach(SearchResultFilterMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
            } header: {
                Text("过滤方式")
            } footer: {
                Text("重要提示：书太多或找不到书时请尝试更改过滤方式")
            }

            Section {
                Toggle("优先常用书源", isOn: $prioritizeUsedSources)
            } header: {
                Text("搜索顺序")
            } footer: {
                Text("先按书源权重，同权重时优先本机阅读过书籍较多的书源；不缩减搜索范围。此排序不使用其他用户的数据。")
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle("搜索设置")
        .pageLifecycleLog("SearchSettingsPage") {
            "history=\(showSearchHistory) related=\(showSearchRel)"
        }
    }
}

private struct BookshelfSettingsPage: View {
    @AppStorage("bs_autoAddOnRead") private var autoAddOnRead = false
    @AppStorage("autoRead") private var autoRead = false
    @AppStorage("bs_sortType") private var sortTypeRaw = BookshelfSortMode.mixed.rawValue
    @AppStorage("bs_updateType") private var updateTypeRaw = BookshelfUpdatePolicy.everyHalfHour.rawValue
    @AppStorage("bs_notifyOnUpdate") private var notifyOnUpdate = false

    var body: some View {
        Form {
            Section {
                Toggle("开始阅读自动加入书架", isOn: $autoAddOnRead)
                Picker("书架排序方式", selection: $sortTypeRaw) {
                    ForEach(BookshelfSortMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                Picker("书架更新策略", selection: $updateTypeRaw) {
                    ForEach(BookshelfUpdatePolicy.allCases) { policy in
                        Text(policy.title).tag(policy.rawValue)
                    }
                }
                .onChangeCompat(of: updateTypeRaw) { _ in
                    BookshelfBackgroundRefreshScheduler.shared.scheduleFromCurrentSettings()
                }
                Toggle("新章节通知", isOn: $notifyOnUpdate)
                    .accessibilityIdentifier("settings.bookshelf.notifyOnUpdate")
                    .onChangeCompat(of: notifyOnUpdate) { enabled in
                        if enabled { BookshelfUpdateNotificationService.shared.requestAuthorizationIfNeeded() }
                    }
                Toggle("启动后继续上次阅读", isOn: $autoRead)
            } header: {
                Text("书架界面")
            } footer: {
                Text("列表模式书架可左滑置顶以达到手动排序功能\n‘按更新排’需站点规则中的‘最后一章节更新时间’配合\n新章节通知：按上面的更新策略检查到新章节时发系统通知，点击直达该书")
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle("书架设置")
        .pageLifecycleLog("BookshelfSettingsPage") {
            "autoRead=\(autoRead) sort=\(sortTypeRaw) update=\(updateTypeRaw) notify=\(notifyOnUpdate)"
        }
    }
}

private struct ComicReaderSettingsPage: View {
    @AppStorage(ReaderPopGestureMode.comicPopGestureKey) private var popGestureType = ReaderPopGestureMode.guarded.rawValue
    @AppStorage("comic.chapter.fontSize") private var chapterFontSize = 15.0
    @AppStorage("comic.chapter.fontWeight") private var chapterFontWeight = 2.0
    @AppStorage("cr_showCpTitle") private var showChapterTitle = true
    @AppStorage("cr_showPProgress") private var showChapterProgress = true
    @AppStorage("cr_showFProgress") private var showBookProgress = false
    @AppStorage("cr_fastS") private var fastScroll = false
    @AppStorage("cr_showS") private var showDivider = false
    @AppStorage("cr_showSI") private var showScrollIndicator = false

    var body: some View {
        Form {
            Section {
                Picker("阅读时侧滑返回方式", selection: $popGestureType) {
                    ForEach(ReaderPopGestureMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
            }

            Section("进度信息") {
                Toggle("显示章节标题", isOn: $showChapterTitle)
                ReaderHeaderTypographyControls(fontSize: $chapterFontSize, fontWeight: $chapterFontWeight, title: String(localized: "章节标题"))
                Toggle("显示章节页进度", isOn: $showChapterProgress)
                Toggle("显示全书百分比进度", isOn: $showBookProgress)
            }

            Section("滚动模式") {
                Toggle("快速滚动", isOn: $fastScroll)
                Text("开启后，松手滑行距离更长，适合快速浏览长条漫画。")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("显示分割线", isOn: $showDivider)
                Toggle("显示滚动条", isOn: $showScrollIndicator)
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle("漫画阅读")
        .pageLifecycleLog("ComicReaderSettingsPage") {
            "fastScroll=\(fastScroll) showDivider=\(showDivider)"
        }
    }
}

struct SourceDebuggerSettingsPage: View {
    let sourceAlias: String?
    @StateObject private var sourceViewModel: SourceLibraryViewModel
    @StateObject private var debugServer: LegadoSourceDebugServer
    @State private var wsServerEnabled = false
    @State private var replayTargetSource: SourceSummary?
    @State private var ruleTargetSource: StoredSource?
    @State private var keywordDraft = ""
    @State private var searchText = ""
    @State private var ruleBreakpointText = ""
    @State private var pauseEveryRule = false
    @State private var selectedRuleTraceEventID: SourceRuleDebugTraceEvent.ID?
    @State private var ruleOutputOverrideText = ""
    @State private var ruleVariableOverrideText = ""

    init(container: DependencyContainer, sourceAlias: String? = nil) {
        self.sourceAlias = sourceAlias
        _sourceViewModel = StateObject(
            wrappedValue: SourceLibraryViewModel(
                importSourcesUseCase: container.importSourcesUseCase,
                sourceRepository: container.sourceRepository,
                logger: container.logger,
                fetchSourceBookWorldUseCase: container.fetchSourceBookWorldUseCase,
                replaySourceWorkflowUseCase: container.replaySourceWorkflowUseCase,
                discoverEntryResolver: container.discoverEntryResolver,
                sourceCheckService: container.sourceCheckService,
                checkCoordinator: container.sourceCheckCoordinator
            )
        )
        _debugServer = StateObject(wrappedValue: container.legadoSourceDebugServer)
    }

    var body: some View {
        List {
            Section("WebSocket 调试服务") {
                Toggle("启用调试服务", isOn: $wsServerEnabled)
                    .onChangeCompat(of: wsServerEnabled) { enabled in
                        if enabled {
                            debugServer.start()
                        } else {
                            debugServer.stop()
                        }
                    }
                if debugServer.isRunning {
                    Label(debugServer.endpointDescription, systemImage: "network")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("支持 legado Web 前端 /bookSourceDebug 协议：发送 {\"tag\":\"书源URL\",\"key\":\"调试关键词或URL\"}")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                if let error = debugServer.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("调试参数") {
                TextField("搜索关键词", text: $keywordDraft)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                if sourceAlias == nil {
                    TextField("筛选书源", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                }
                TextField("运行断点 action / rule / output", text: $ruleBreakpointText)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                Toggle("每条规则都暂停", isOn: $pauseEveryRule)
            }

            if let error = sourceViewModel.errorMessage ?? sourceViewModel.replayErrorMessage {
                Section("提示") {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("书源") {
                if sourceViewModel.sources.isEmpty && !sourceViewModel.isLoaded {
                    ProgressView("正在读取书源…")
                } else if filteredSources.isEmpty {
                    Text("没有匹配的书源")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredSources) { source in
                        VStack(alignment: .leading, spacing: AppSpacing.small) {
                            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                                Text(source.name)
                                    .foregroundStyle(.primary)
                                Text(source.alias)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(source.sourceURL)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            HStack(spacing: 10) {
                                Button {
                                    replayTargetSource = source
                                } label: {
                                    Label("四步回放", systemImage: "play.rectangle")
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    Task { ruleTargetSource = await sourceViewModel.loadSource(source) }
                                } label: {
                                    Label("规则清单", systemImage: "curlybraces")
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    Task {
                                        await sourceViewModel.runRuleTrace(
                                            sourceAlias: source.alias,
                                            keyword: keywordDraft,
                                            breakpointText: ruleBreakpointText,
                                            pauseEveryRule: pauseEveryRule
                                        )
                                        selectedRuleTraceEventID = sourceViewModel.ruleTraceEvents.first?.id
                                    }
                                } label: {
                                    Label("逐条规则", systemImage: "list.bullet.rectangle")
                                }
                                .buttonStyle(.borderless)
                                .disabled(sourceViewModel.isTracingRules)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            if sourceViewModel.isTracingRules {
                Section("逐条规则调试") {
                    HStack(spacing: AppSpacing.small) {
                        ProgressView()
                        Text(sourceViewModel.pausedRuleTraceEvent == nil ? String(localized: "正在执行规则并采集输入输出…") : String(localized: "已在断点暂停"))
                    }
                    if let paused = sourceViewModel.pausedRuleTraceEvent {
                        SourceRuleTraceEventRow(event: paused, initiallyExpanded: true)
                        TextEditor(text: $ruleOutputOverrideText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(minHeight: 80)
                            .overlay(alignment: .topLeading) {
                                if ruleOutputOverrideText.isEmpty {
                                    Text("覆盖输出，每行一个结果；留空则使用原输出")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, AppSpacing.small)
                                        .allowsHitTesting(false)
                                }
                            }
                        TextEditor(text: $ruleVariableOverrideText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(minHeight: 64)
                            .overlay(alignment: .topLeading) {
                                if ruleVariableOverrideText.isEmpty {
                                    Text("@put/@get 变量覆盖：每行 key=value")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, AppSpacing.small)
                                        .allowsHitTesting(false)
                                }
                            }
                        HStack {
                            Button {
                                sourceViewModel.resumeRuleTrace()
                                clearRuleTraceOverrides()
                            } label: {
                                Label("继续", systemImage: "play.fill")
                            }
                            Button {
                                sourceViewModel.resumeRuleTrace(
                                    outputOverrideText: ruleOutputOverrideText,
                                    variableOverrideText: ruleVariableOverrideText
                                )
                                clearRuleTraceOverrides()
                            } label: {
                                Label("覆盖并继续", systemImage: "wand.and.stars")
                            }
                            .disabled(
                                ruleOutputOverrideText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    && ruleVariableOverrideText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            )
                            Spacer()
                            Button(role: .destructive) {
                                sourceViewModel.stopRuleTrace()
                                clearRuleTraceOverrides()
                            } label: {
                                Label("不再暂停", systemImage: "stop.fill")
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } else if !sourceViewModel.ruleTraceEvents.isEmpty {
                Section("逐条规则调试") {
                    if let report = sourceViewModel.ruleTraceReport {
                        Text("流程结果：\(report.overallOutcome.rawValue)，共 \(sourceViewModel.ruleTraceEvents.count) 条规则事件")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text("回放过滤会复用上方断点关键词。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SourceRuleStepDebugger(
                        events: filteredRuleTraceEvents,
                        selectedID: $selectedRuleTraceEventID
                    )
                    ForEach(filteredRuleTraceEvents) { event in
                        SourceRuleTraceEventRow(event: event)
                    }
                }
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle("书源调试器")
        .task {
            await sourceViewModel.loadSources()
        }
        .sheet(item: $replayTargetSource) { source in
            SourceReplayWorkflowView(
                source: source,
                viewModel: sourceViewModel,
                keywordDraft: $keywordDraft
            )
        }
        .sheet(item: $ruleTargetSource) { source in
            SourceRuleInspectorView(source: source)
        }
        .onChangeCompat(of: sourceViewModel.ruleTraceEvents.map(\.id)) { ids in
            if selectedRuleTraceEventID == nil || !ids.contains(selectedRuleTraceEventID!) {
                selectedRuleTraceEventID = ids.first
            }
        }
        .onChangeCompat(of: sourceViewModel.pausedRuleTraceEvent?.id) { _ in
            clearRuleTraceOverrides()
        }
        .pageLifecycleLog("SourceDebuggerSettingsPage") {
            "sources=\(sourceViewModel.sources.count) filter=\(searchText.count)"
        }
    }

    private var filteredSources: [SourceSummary] {
        if let sourceAlias { return sourceViewModel.sources.filter { $0.alias == sourceAlias } }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sourceViewModel.sources }
        return sourceViewModel.sources.filter { source in
            source.alias.localizedCaseInsensitiveContains(trimmed)
                || source.name.localizedCaseInsensitiveContains(trimmed)
                || source.sourceURL.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var filteredRuleTraceEvents: [SourceRuleDebugTraceEvent] {
        let trimmed = ruleBreakpointText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sourceViewModel.ruleTraceEvents }
        return sourceViewModel.ruleTraceEvents.filter { event in
            event.actionID.localizedCaseInsensitiveContains(trimmed)
                || event.ruleKind.localizedCaseInsensitiveContains(trimmed)
                || event.rule.localizedCaseInsensitiveContains(trimmed)
                || event.inputPreview.localizedCaseInsensitiveContains(trimmed)
                || event.outputPreview.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private func clearRuleTraceOverrides() {
        ruleOutputOverrideText = ""
        ruleVariableOverrideText = ""
    }
}

private struct SourceRuleStepDebugger: View {
    let events: [SourceRuleDebugTraceEvent]
    @Binding var selectedID: SourceRuleDebugTraceEvent.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    moveSelection(by: -1)
                } label: {
                    Label("上一步", systemImage: "chevron.left")
                }
                .disabled(selectedIndex <= 0)

                Spacer()

                Text(stepLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    moveSelection(by: 1)
                } label: {
                    Label("下一步", systemImage: "chevron.right")
                }
                .disabled(selectedIndex < 0 || selectedIndex >= events.count - 1)
            }
            .buttonStyle(.borderless)

            if let event = selectedEvent {
                SourceRuleTraceEventRow(event: event, initiallyExpanded: true)
            } else {
                Text("没有命中断点过滤条件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, AppSpacing.xSmall)
        .onAppear {
            if selectedID == nil {
                selectedID = events.first?.id
            }
        }
        .onChangeCompat(of: events.map(\.id)) { ids in
            guard !ids.isEmpty else {
                selectedID = nil
                return
            }
            if let selectedID, ids.contains(selectedID) {
                return
            }
            self.selectedID = ids.first
        }
    }

    private var selectedEvent: SourceRuleDebugTraceEvent? {
        guard let selectedID else { return events.first }
        return events.first { $0.id == selectedID } ?? events.first
    }

    private var selectedIndex: Int {
        guard let selectedEvent else { return -1 }
        return events.firstIndex { $0.id == selectedEvent.id } ?? -1
    }

    private var stepLabel: String {
        guard selectedIndex >= 0 else { return "0 / \(events.count)" }
        return "\(selectedIndex + 1) / \(events.count)"
    }

    private func moveSelection(by delta: Int) {
        let nextIndex = selectedIndex + delta
        guard events.indices.contains(nextIndex) else { return }
        selectedID = events[nextIndex].id
    }
}

private struct SourceRuleTraceEventRow: View {
    let event: SourceRuleDebugTraceEvent
    @State private var expanded = false

    init(event: SourceRuleDebugTraceEvent, initiallyExpanded: Bool = false) {
        self.event = event
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            Button {
                expanded.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
                    Text(event.actionID.isEmpty ? "rule" : event.actionID)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(event.ruleKind)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    Spacer()
                    Text("\(event.outputCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(event.rule)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(expanded ? nil : 2)
                .textSelection(.enabled)

            if expanded {
                traceBlock(String(localized: "输入"), text: event.inputPreview)
                traceBlock(String(localized: "输出"), text: event.outputPreview.isEmpty ? String(localized: "空") : event.outputPreview)
                Text("耗时 \(event.elapsedMs)ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, AppSpacing.xSmall)
    }

    private func traceBlock(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .padding(AppSpacing.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: AppRadius.small))
        }
    }
}

private struct SourceRuleInspectorView: View {
    let source: StoredSource
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatibleNavigationRoot {
            List {
                Section("书源") {
                    ruleRow("sourceName", value: source.source.sourceName)
                    ruleRow("sourceUrl", value: source.source.sourceUrl)
                    ruleRow("alias", value: source.alias)
                }

                if let legado = source.source.legadoSource {
                    Section("Legado 入口") {
                        ruleRow("searchUrl", value: legado.searchUrl)
                        ruleRow("exploreUrl", value: legado.exploreUrl)
                        ruleRow("bookSourceGroup", value: legado.bookSourceGroup)
                    }
                    ruleSection("ruleSearch", value: legado.ruleSearch)
                    ruleSection("ruleBookInfo", value: legado.ruleBookInfo)
                    ruleSection("ruleToc", value: legado.ruleToc)
                    ruleSection("ruleContent", value: legado.ruleContent)
                    ruleSection("ruleExplore", value: legado.ruleExplore)
                } else {
                    ruleSection("searchBook", value: source.source.searchBook)
                    ruleSection("bookDetail", value: source.source.bookDetail)
                    ruleSection("chapterList", value: source.source.chapterList)
                    ruleSection("chapterContent", value: source.source.chapterContent)
                    if let bookWorld = source.source.bookWorld, !bookWorld.isEmpty {
                        ForEach(bookWorld.keys.sorted(), id: \.self) { key in
                            if let action = bookWorld[key] {
                                ruleSection("bookWorld.\(key)", value: action)
                            }
                        }
                    }
                }
            }
            .appReadableListWidth()
            .inkScrollBackground()
            .navigationTitle("规则清单")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func ruleSection<T: Encodable>(_ title: String, value: T?) -> some View {
        if let value {
            let fields = encodedFields(value)
            Section(title) {
                if fields.isEmpty {
                    Text("无可显示字段")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(fields) { field in
                        ruleRow(field.key, value: field.value)
                    }
                }
            }
        }
    }

    private func ruleRow(_ title: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(nonEmpty(value) ?? String(localized: "空"))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .foregroundStyle((nonEmpty(value) == nil) ? .secondary : .primary)
        }
        .padding(.vertical, 2)
        .contextMenu {
            if let value, !value.isEmpty {
                Button {
                    UIPasteboard.general.string = value
                } label: {
                    Label("复制规则", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private func encodedFields<T: Encodable>(_ value: T) -> [SourceRuleField] {
        guard let data = try? JSONEncoder().encode(value),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return object.compactMap { key, value in
            guard let text = nonEmpty(stringify(value)) else { return nil }
            return SourceRuleField(key: key, value: text)
        }
        .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func stringify(_ value: Any) -> String? {
        if value is NSNull {
            return nil
        }
        if let string = value as? String {
            return string
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        if let dictionary = value as? [String: Any] {
            guard let data = try? JSONSerialization.data(withJSONObject: dictionary, options: [.prettyPrinted]),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return text
        }
        if let array = value as? [Any] {
            guard let data = try? JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted]),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return text
        }
        return String(describing: value)
    }
}

private struct SourceRuleField: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let value: String
}

private struct CacheManagementPage: View {
    @ObservedObject var viewModel: MeViewModel
    @State private var pendingClear: CacheClearAction?

    /// 清理前先确认：正文与漫画缓存里含离线下载的内容，误点一下就要重新下载。
    private enum CacheClearAction: String, Identifiable {
        case chapters, covers, comicImages, speechAudio, searchHistory, all
        var id: String { rawValue }

        var title: String {
            switch self {
            case .chapters: return String(localized: "清理正文缓存？")
            case .covers: return String(localized: "清理封面缓存？")
            case .comicImages: return String(localized: "清理漫画图片缓存？")
            case .speechAudio: return String(localized: "清理朗读音频缓存？")
            case .searchHistory: return String(localized: "清理搜索历史？")
            case .all: return String(localized: "全部清理？")
            }
        }

        var message: String {
            switch self {
            case .chapters: return String(localized: "已缓存和离线下载的章节正文（含正文里的图片）都会删除，之后阅读需要重新联网下载。")
            case .covers: return String(localized: "封面会在下次显示时重新下载。")
            case .comicImages: return String(localized: "已缓存和离线下载的漫画图片都会删除，之后阅读需要重新联网下载。")
            case .speechAudio: return String(localized: "正在使用的音频会保留。其余音频会在需要时重新生成，在线音色需要联网。")
            case .searchHistory: return String(localized: "搜索历史将被清空。")
            case .all: return String(localized: "将清理正文、封面、漫画图片、朗读音频缓存和搜索历史，其中包括离线下载内容。正在使用的朗读音频会保留。")
            }
        }
    }

    var body: some View {
        List {
            Section {
                statRow(
                    String(localized: "封面缓存"),
                    value: String(localized: "\(viewModel.cacheSummary.coverCacheCount) 张 · \(ByteCountFormatter.string(fromByteCount: viewModel.cacheSummary.coverCacheBytes, countStyle: .file))")
                )
                statRow(
                    String(localized: "朗读音频缓存"),
                    value: ByteCountFormatter.string(fromByteCount: viewModel.cacheSummary.speechCacheBytes, countStyle: .file)
                )
                actionButton(String(localized: "清理封面缓存"), role: .destructive) { pendingClear = .covers }
                actionButton(String(localized: "清理朗读音频缓存"), role: .destructive) { pendingClear = .speechAudio }
            } header: {
                Text("临时缓存")
            } footer: {
                Text("封面和朗读音频为临时缓存，清理后会在需要时重新下载或生成（正在使用的朗读音频会保留）。")
            }

            Section {
                statRow(
                    String(localized: "正文缓存"),
                    value: String(localized: "\(viewModel.cacheSummary.chapterCacheCount) 章 · \(ByteCountFormatter.string(fromByteCount: viewModel.cacheSummary.chapterCacheBytes, countStyle: .file))")
                )
                statRow(
                    String(localized: "正文图片"),
                    value: ByteCountFormatter.string(fromByteCount: viewModel.cacheSummary.contentImageBytes, countStyle: .file)
                )
                statRow(
                    String(localized: "漫画图片"),
                    value: ByteCountFormatter.string(fromByteCount: viewModel.cacheSummary.comicImageBytes, countStyle: .file)
                )
                actionButton(
                    String(localized: "清理正文缓存"),
                    subtitle: String(localized: "含离线下载章节与正文图片"),
                    role: .destructive
                ) { pendingClear = .chapters }
                actionButton(
                    String(localized: "清理漫画图片缓存"),
                    subtitle: String(localized: "含离线下载漫画图片"),
                    role: .destructive
                ) { pendingClear = .comicImages }
            } header: {
                Text("离线下载与阅读缓存")
            } footer: {
                Text("正文与漫画缓存同时包含离线下载内容，清理后再次阅读需要重新联网下载。漫画图片缓存超过 512 MB 会自动清理较早的页。")
            }

            Section {
                statRow(
                    String(localized: "搜索历史"),
                    value: String(localized: "\(viewModel.cacheSummary.searchHistoryCount) 条")
                )
                actionButton(String(localized: "清理搜索历史"), role: .destructive) { pendingClear = .searchHistory }
            } header: {
                Text("搜索历史")
            } footer: {
                Text("仅清空本机搜索记录，不影响书架、书源与离线下载内容。")
            }

            Section {
                actionButton(
                    String(localized: "全部清理"),
                    subtitle: String(localized: "包含临时缓存、离线下载与搜索历史"),
                    role: .destructive
                ) { pendingClear = .all }
            } header: {
                Text("一键清理")
            } footer: {
                Text("将一次性清理临时缓存（封面、朗读音频）、离线下载（正文与漫画图片）以及搜索历史；正在使用的朗读音频会保留。")
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle("存储与缓存")
        .task { await viewModel.loadSummary() }
        .alert(
            pendingClear?.title ?? "",
            isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } }),
            presenting: pendingClear
        ) { action in
            Button("取消", role: .cancel) { pendingClear = nil }
            Button("清理", role: .destructive) {
                pendingClear = nil
                Task { await perform(action) }
            }
        } message: { action in
            Text(action.message)
        }
        .overlay {
            if viewModel.isClearing {
                ProgressView("处理中…")
                    .padding(AppSpacing.standard)
                    .appBlurBackground(in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .pageLifecycleLog("CacheManagementPage") {
            "chapterCache=\(viewModel.cacheSummary.chapterCacheCount) coverCache=\(viewModel.cacheSummary.coverCacheCount) clearing=\(viewModel.isClearing)"
        }
    }

    private func statRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func perform(_ action: CacheClearAction) async {
        switch action {
        case .chapters: await viewModel.clearChapterCache()
        case .covers: await viewModel.clearCoverCache()
        case .comicImages: await viewModel.clearComicImageCache()
        case .speechAudio: await viewModel.clearSpeechCache()
        case .searchHistory: await viewModel.clearSearchHistory()
        case .all: await viewModel.clearAllCache()
        }
    }

    @ViewBuilder
    private func actionButton(_ title: String, subtitle: String? = nil, role: ButtonRole?, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if viewModel.isClearing {
                    ProgressView()
                        .scaleEffect(0.75)
                }
            }
        }
        .disabled(viewModel.isClearing)
    }
}

struct CloudBackupPage: View {
    @EnvironmentObject private var container: DependencyContainer
    @StateObject var viewModel: MeViewModel
    var localLibrary: LocalBookLibrary? = nil
    @AppStorage("webdav.endpoint") private var webDAVEndpoint = ""
    @AppStorage("webdav.username") private var webDAVUsername = ""
    @AppStorage("webdav.autoSync") private var webDAVAutoSync = false
    @AppStorage("webdav.autoSyncIntervalHours") private var webDAVAutoSyncIntervalHours = 24
    @AppStorage("bookshelf.batchExportFormat") private var batchExportFormatRaw = ReaderExportFormat.txt.rawValue
    @AppStorage("webdav.restoreStrategy") private var webDAVRestoreStrategyRaw = BackupRestoreMergeStrategy.keepNewer.rawValue
    @State private var webDAVCredentialState = WebDAVCredentialFormState()
    @State private var exportSelectionExpanded = false
    @State private var webDAVHistoryExpanded = false
    @State private var exportDocument: BackupFileDocument?
    @State private var bookshelfIndexDocument: PlainTextFileDocument?
    @State private var bookshelfArchiveDocument: BinaryFileDocument?
    @State private var isExporterPresented = false
    @State private var isBookshelfIndexExporterPresented = false
    @State private var isBookshelfArchiveExporterPresented = false
    @State private var isImporterPresented = false
    @State private var isCategoryPageActive = false
    @State private var isICloudWorking = false
    @State private var exportPaywallFeature: PremiumFeature?

    var body: some View {
        backupListContent
            .background(backupFileTransferHooks)
            .alert("提示", isPresented: Binding(
                get: { !isCategoryPageActive && viewModel.actionMessage != nil },
                set: { newValue in
                    if !newValue {
                        viewModel.dismissMessage()
                    }
                }
            )) {
                Button("知道了", role: .cancel) {
                    viewModel.dismissMessage()
                }
            } message: {
                Text(viewModel.actionMessage ?? "")
            }
            .overlay {
                if viewModel.isSyncingBackup {
                    ProgressView("处理中…")
                        .padding(AppSpacing.standard)
                        .appBlurBackground(in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .pageLifecycleLog("CloudBackupPage") {
                "syncing=\(viewModel.isSyncingBackup) webdavAutoSync=\(webDAVAutoSync) webdavFiles=\(viewModel.webDAVRemoteFiles.count)"
            }
    }

    private var backupListContent: some View {
        backupList
            .appReadableListWidth()
            .inkScrollBackground()
            .navigationTitle("备份与同步")
            .navigationBarTitleDisplayMode(.inline)
            .hidesNavigationBarCompat(false)
            .disabled(isICloudWorking)
            .onReceive(container.iCloudBackupController.$isWorking) { isICloudWorking = $0 }
            .premiumPaywallSheet(feature: $exportPaywallFeature)
            .tint(XiangseStyle.accent)
            .onAppear {
                webDAVCredentialState.loadInitial(endpoint: webDAVEndpoint, username: webDAVUsername)
                let initialConfiguration = webDAVConfiguration
                Task {
                    await viewModel.loadSummary()
                    await viewModel.loadBookshelfExportItems()
                    let currentConfiguration = webDAVConfiguration
                    guard currentConfiguration == initialConfiguration else { return }
                    await viewModel.performWebDAVAutoSyncIfNeeded(
                        configuration: currentConfiguration,
                        enabled: webDAVAutoSync,
                        intervalHours: webDAVAutoSyncIntervalHours
                    )
                }
            }
            .onChangeCompat(of: webDAVEndpoint) { endpoint in
                if webDAVCredentialState.handleEndpointChange(endpoint, username: webDAVUsername) {
                    viewModel.clearWebDAVRemoteState()
                }
                WebDAVBackgroundSyncScheduler.shared.scheduleFromCurrentSettings()
            }
            .onChangeCompat(of: webDAVUsername) { username in
                if webDAVCredentialState.handleUsernameChange(username, endpoint: webDAVEndpoint) {
                    viewModel.clearWebDAVRemoteState()
                }
                WebDAVBackgroundSyncScheduler.shared.scheduleFromCurrentSettings()
            }
            .onChangeCompat(of: webDAVAutoSync) { _ in
                webDAVCredentialState.handleAutoSyncToggle()
                WebDAVBackgroundSyncScheduler.shared.scheduleFromCurrentSettings()
            }
            .onChangeCompat(of: webDAVAutoSyncIntervalHours) { _ in
                WebDAVBackgroundSyncScheduler.shared.scheduleFromCurrentSettings()
            }
    }

    private var backupFileTransferHooks: some View {
        ZStack {
            Color.clear
                .fileExporter(
                    isPresented: $isExporterPresented,
                    document: exportDocument,
                    contentType: BackupFileDocument.backupType,
                    defaultFilename: exportDocument?.suggestedFilename ?? "mtsk-backup.mtskbackup"
                ) { result in
                    switch result {
                    case .success:
                        viewModel.markBackupExported()
                    case .failure(let error):
                        viewModel.actionMessage = String(localized: "导出失败：\(error.localizedDescription)")
                    }
                    exportDocument = nil
                }

            Color.clear
                .fileExporter(
                    isPresented: $isBookshelfIndexExporterPresented,
                    document: bookshelfIndexDocument,
                    contentType: .plainText,
                    defaultFilename: bookshelfIndexDocument?.suggestedFilename ?? "mtsk-bookshelf.txt"
                ) { result in
                    switch result {
                    case .success:
                        viewModel.actionMessage = String(localized: "书架清单已导出。")
                    case .failure(let error):
                        viewModel.actionMessage = String(localized: "书架清单导出失败：\(error.localizedDescription)")
                    }
                    bookshelfIndexDocument = nil
                }

            Color.clear
                .fileExporter(
                    isPresented: $isBookshelfArchiveExporterPresented,
                    document: bookshelfArchiveDocument,
                    contentType: UTType(filenameExtension: "zip") ?? .data,
                    defaultFilename: bookshelfArchiveDocument?.suggestedFilename ?? "mtsk-bookshelf.zip"
                ) { result in
                    switch result {
                    case .success:
                        viewModel.actionMessage = String(localized: "书架整本 ZIP 已导出。")
                    case .failure(let error):
                        viewModel.actionMessage = String(localized: "书架整本导出失败：\(error.localizedDescription)")
                    }
                    bookshelfArchiveDocument = nil
                }

            Color.clear
                .fileImporter(
                    isPresented: $isImporterPresented,
                    allowedContentTypes: BackupFileDocument.importContentTypes,
                    allowsMultipleSelection: false,
                    onCompletion: handleBackupImportResult
                )
        }
    }

    private func handleBackupImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            Task {
                do {
                    let data = try await BackupFileLoader.readBackupData(from: url)
                    let localBooks: [LocalBook]
                    if let localLibrary {
                        localBooks = (try? await localLibrary.snapshotForBackup()) ?? []
                    } else {
                        localBooks = []
                    }
                    await viewModel.restoreBackup(from: data, localBooks: localBooks)
                } catch {
                    viewModel.actionMessage = String(localized: "读取备份失败：\(error.localizedDescription)")
                }
            }
        case .failure(let error):
            viewModel.actionMessage = String(localized: "打开备份失败：\(error.localizedDescription)")
        }
    }

    private var backupList: some View {
        List {
            cloudSyncGroup
            bookshelfAndSourceBackupGroup
            webDAVGroup
            bookshelfBatchExportSection
        }
    }

    @ViewBuilder
    private var cloudSyncGroup: some View {
        CloudReadingSyncSection()
            .disabled(viewModel.isSyncingBackup)
        ICloudBackupSection(controller: container.iCloudBackupController)
            .disabled(viewModel.isSyncingBackup)
    }

    @ViewBuilder
    private var bookshelfAndSourceBackupGroup: some View {
        Section {
            NavigationLink {
                CloudBackupCategoryPage(
                    viewModel: viewModel,
                    category: .sources,
                    count: viewModel.librarySummary.sourceCount,
                    isActive: $isCategoryPageActive
                )
            } label: {
                cloudCategoryRow(.sources, count: viewModel.librarySummary.sourceCount)
            }
            NavigationLink {
                CloudBackupCategoryPage(
                    viewModel: viewModel,
                    category: .bookshelf,
                    count: viewModel.librarySummary.bookshelfCount,
                    isActive: $isCategoryPageActive
                )
            } label: {
                cloudCategoryRow(.bookshelf, count: viewModel.librarySummary.bookshelfCount)
            }
            NavigationLink {
                CloudBackupCategoryPage(
                    viewModel: viewModel,
                    category: .readingHistory,
                    count: viewModel.librarySummary.readingHistoryCount,
                    isActive: $isCategoryPageActive
                )
            } label: {
                cloudCategoryRow(.readingHistory, count: viewModel.librarySummary.readingHistoryCount)
            }

            Button {
                Task {
                    do {
                        let artifact = try await viewModel.exportBackupData()
                        exportDocument = BackupFileDocument(
                            data: artifact.data,
                            suggestedFilename: artifact.suggestedFilename
                        )
                        isExporterPresented = true
                    } catch {
                        handleExportError(error, prefix: String(localized: "备份生成失败"))
                    }
                }
            } label: {
                Label("导出完整备份到文件", systemImage: "square.and.arrow.up")
            }
            .disabled(viewModel.isSyncingBackup)

            Button {
                isImporterPresented = true
            } label: {
                Label("从备份文件恢复", systemImage: "square.and.arrow.down")
            }
            .disabled(viewModel.isSyncingBackup)

            if let lastBackupAt = viewModel.lastBackupAt {
                infoRow(String(localized: "最近备份"), value: lastBackupAt.formatted(date: .abbreviated, time: .shortened))
            } else {
                Label("尚未导出备份", systemImage: "icloud.slash")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("书架与书源备份")
        } footer: {
            Text("站点、书架和阅读足迹可分别导入或导出，也可导出完整备份文件。恢复会合并书源与书架记录，并覆盖已备份的阅读设置、搜索历史与书签。")
        }

        if let localLibrary {
            LocalLibraryBackupSection(library: localLibrary) { viewModel.actionMessage = $0 }
        }
    }

    @ViewBuilder
    private var webDAVGroup: some View {
        Section {
            TextField("WebDAV 地址", text: $webDAVEndpoint)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .keyboardType(.URL)
            TextField("用户名", text: $webDAVUsername)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            SecureField("密码", text: webDAVPasswordBinding)
                .textContentType(.password)
            Toggle("自动同步到 WebDAV", isOn: $webDAVAutoSync)
            if webDAVAutoSync {
                Stepper("同步间隔 \(webDAVAutoSyncIntervalHours) 小时", value: $webDAVAutoSyncIntervalHours, in: 1...168)
            }
            Picker("恢复冲突策略", selection: webDAVRestoreStrategyBinding) {
                ForEach(BackupRestoreMergeStrategy.allCases) { strategy in
                    Text(strategy.title).tag(strategy)
                }
            }

            Button {
                Task {
                    do {
                        try await PremiumBackupAccess.requireExport(using: container.premiumGate)
                        let configuration = webDAVConfiguration
                        let succeeded = await viewModel.uploadBackupToWebDAV(configuration: configuration)
                        if succeeded {
                            webDAVCredentialState.commitConfirmedPassword(for: configuration)
                        }
                    } catch { handleExportError(error, prefix: String(localized: "WebDAV 备份未执行")) }
                }
            } label: {
                Label("上传备份到 WebDAV", systemImage: "icloud.and.arrow.up")
            }
            .disabled(viewModel.isSyncingBackup || !webDAVConfigurationIsUsable)

            Button {
                Task {
                    let configuration = webDAVConfiguration
                    let succeeded = await viewModel.refreshWebDAVBackups(configuration: configuration)
                    if succeeded {
                        webDAVCredentialState.commitConfirmedPassword(for: configuration)
                    }
                }
            } label: {
                if viewModel.isRefreshingWebDAV {
                    HStack(spacing: AppSpacing.small) {
                        ProgressView()
                        Text("正在读取云端列表…")
                    }
                } else {
                    Label("读取云端备份列表", systemImage: "list.bullet.rectangle")
                }
            }
            .disabled(viewModel.isRefreshingWebDAV || !webDAVConfigurationIsUsable)
        } header: {
            Text("WebDAV")
        } footer: {
            Text("地址填写到目录即可（坚果云直接填 https://dav.jianguoyun.com/dav/ 会自动使用 mtsk 子目录，请使用坚果云第三方应用密码），上传时会自动使用当前备份文件名。密码存入系统钥匙串，不进入备份文件；自动同步会注册 iOS 后台刷新任务，进入本页时也会按间隔补触发一次。")
        }

        Section("WebDAV 云端文件") {
            if viewModel.webDAVRemoteFiles.isEmpty {
                Label("尚未读取云端备份列表", systemImage: "tray")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.webDAVRemoteFiles) { file in
                    remoteFileRow(file)
                }
            }
        }

        if let preview = viewModel.webDAVRestorePreview {
            Section("WebDAV 恢复预览") {
                Text(preview.file.name)
                    .font(.subheadline.weight(.semibold))
                Text(preview.conflictSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                infoRow(String(localized: "本地较新"), value: "\(preview.localNewerCount)")
                infoRow(String(localized: "云端较新"), value: "\(preview.remoteNewerCount)")
                infoRow(String(localized: "云端新增"), value: "\(preview.onlyRemoteCount)")
                if preview.conflictDetails.isEmpty {
                    Text("没有需要人工判断的书架冲突。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    DisclosureGroup("逐条冲突 \(preview.conflictDetails.count)") {
                        ForEach(preview.conflictDetails.prefix(80)) { detail in
                            webDAVConflictRow(detail)
                        }
                        if preview.conflictDetails.count > 80 {
                            Text("仅显示前 80 条，其余会按当前恢复策略自动处理。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }

        if !viewModel.webDAVRetryQueue.isEmpty {
            Section("WebDAV 失败重试") {
                ForEach(viewModel.webDAVRetryQueue) { item in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                            Text(item.kind.title)
                                .font(.subheadline.weight(.semibold))
                            if let file = item.file {
                                Text(file.name)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.message)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button("重试") {
                            Task {
                                let configuration = webDAVConfiguration
                                let succeeded = await viewModel.retryWebDAVOperation(item, configuration: configuration)
                                if succeeded {
                                    webDAVCredentialState.commitConfirmedPassword(for: configuration)
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(viewModel.isSyncingBackup || viewModel.isRefreshingWebDAV || !webDAVConfigurationIsUsable)
                    }
                }
            }
        }

        if !viewModel.webDAVSyncHistory.isEmpty {
            Section {
                DisclosureGroup("WebDAV 同步历史 \(viewModel.webDAVSyncHistory.count)", isExpanded: $webDAVHistoryExpanded) {
                    ForEach(viewModel.webDAVSyncHistory) { entry in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: entry.success ? "checkmark.circle" : "exclamationmark.triangle")
                                .foregroundStyle(entry.success ? .green : .orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.operation.title)
                                Text(entry.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var bookshelfBatchExportSection: some View {
        Section {
            Button {
                Task {
                    do {
                        let artifact = try await viewModel.exportBookshelfIndexData()
                        bookshelfIndexDocument = PlainTextFileDocument(
                            data: artifact.data,
                            suggestedFilename: artifact.suggestedFilename
                        )
                        isBookshelfIndexExporterPresented = true
                    } catch {
                        handleExportError(error, prefix: String(localized: "书架清单导出失败"))
                    }
                }
            } label: {
                Label("导出书架清单 TXT", systemImage: "books.vertical")
            }

            Picker("整本导出格式", selection: batchExportFormatBinding) {
                ForEach(ReaderExportFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            DisclosureGroup(isExpanded: $exportSelectionExpanded) {
                HStack {
                    Button("全选") { viewModel.selectAllBookshelfExportItems() }
                    Spacer()
                    Button("清空") { viewModel.clearBookshelfExportSelection() }
                    if !viewModel.bookshelfBatchExportFailures.isEmpty {
                        Spacer()
                        Button("选择失败项") { viewModel.selectFailedBookshelfExportItems() }
                    }
                }
                .buttonStyle(.borderless)

                ForEach(viewModel.bookshelfExportItems) { item in
                    bookshelfExportSelectionRow(for: item)
                }
            } label: {
                Text("选择书籍：\(viewModel.selectedBookshelfExportIDs.count) / \(viewModel.bookshelfExportItems.count)")
            }

            if viewModel.bookshelfBatchExportProgress.total > 0 {
                VStack(alignment: .leading, spacing: AppSpacing.small) {
                    ProgressView(value: viewModel.bookshelfBatchExportProgress.fraction)
                    Text("正在导出 \(viewModel.bookshelfBatchExportProgress.current)/\(viewModel.bookshelfBatchExportProgress.total)：\(viewModel.bookshelfBatchExportProgress.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("取消批量导出") {
                        viewModel.cancelBookshelfBatchExport()
                    }
                    .disabled(viewModel.bookshelfBatchExportProgress.isCancelling)
                }
            }

            if !viewModel.bookshelfBatchExportFailures.isEmpty {
                DisclosureGroup("失败项 \(viewModel.bookshelfBatchExportFailures.count)") {
                    ForEach(viewModel.bookshelfBatchExportFailures) { failure in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(failure.title)
                            Text(failure.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Button {
                Task {
                    do {
                        let artifact = try await viewModel.exportBookshelfArchiveData(format: batchExportFormat)
                        bookshelfArchiveDocument = BinaryFileDocument(
                            data: artifact.data,
                            suggestedFilename: artifact.suggestedFilename
                        )
                        isBookshelfArchiveExporterPresented = true
                    } catch is CancellationError {
                        viewModel.actionMessage = String(localized: "批量导出已取消。")
                    } catch {
                        handleExportError(error, prefix: String(localized: "书架整本导出失败"))
                    }
                }
            } label: {
                Label("批量导出书架整本 ZIP", systemImage: "archivebox")
            }
            .disabled(viewModel.isSyncingBackup || viewModel.selectedBookshelfExportIDs.isEmpty)
        } header: {
            Text("批量导出")
        } footer: {
            Text("可导出书架清单 TXT，或多选书架书籍逐本刷新目录并导出整本 TXT 或 EPUB，最终打包为 ZIP。导出中可取消，失败项会保留用于重试。")
        }
    }

    private func handleExportError(_ error: Error, prefix: String) {
        if let required = error as? PremiumRequiredError { exportPaywallFeature = required.feature }
        else { viewModel.actionMessage = String(localized: "\(prefix)：\(error.localizedDescription)") }
    }

    private func cloudCategoryRow(_ category: BackupContentCategory, count: Int) -> some View {
        HStack(spacing: AppSpacing.compact) {
            Image(systemName: category == .sources ? "globe" : (category == .bookshelf ? "books.vertical" : "clock.arrow.circlepath"))
                .foregroundStyle(XiangseStyle.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(category.title)
                    .foregroundStyle(.primary)
                Text(category.countText(count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func batchExportSubtitle(for item: BookshelfBatchExportItem) -> String {
        [
            trimmedNonEmpty(item.author),
            trimmedNonEmpty(item.chapterTitle)
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    private func bookshelfExportSelectionRow(for item: BookshelfBatchExportItem) -> some View {
        let isSelected = viewModel.selectedBookshelfExportIDs.contains(item.id)

        return Button {
            viewModel.setBookshelfExportSelection(bookID: item.id, selected: !isSelected)
        } label: {
            HStack(spacing: AppSpacing.compact) {
                AppSelectionCheckmark(isSelected: isSelected, style: .circle, size: 20)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(batchExportSubtitle(for: item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AppRowHighlightButtonStyle())
        .accessibilityValue(isSelected ? String(localized: "已选中") : String(localized: "未选中"))
        .accessibilityHint("双击切换是否导出这本书")
    }

    private func trimmedNonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var webDAVConfigurationIsUsable: Bool {
        webDAVConfiguration.isUsable
    }

    private var batchExportFormat: ReaderExportFormat {
        ReaderExportFormat(rawValue: batchExportFormatRaw) ?? .txt
    }

    private var batchExportFormatBinding: Binding<ReaderExportFormat> {
        Binding(
            get: { batchExportFormat },
            set: { batchExportFormatRaw = $0.rawValue }
        )
    }

    private var webDAVRestoreStrategy: BackupRestoreMergeStrategy {
        BackupRestoreMergeStrategy(rawValue: webDAVRestoreStrategyRaw) ?? .keepNewer
    }

    private var webDAVRestoreStrategyBinding: Binding<BackupRestoreMergeStrategy> {
        Binding(
            get: { webDAVRestoreStrategy },
            set: { webDAVRestoreStrategyRaw = $0.rawValue }
        )
    }

    private var webDAVPasswordBinding: Binding<String> {
        Binding(
            get: {
                webDAVCredentialState.displayedPassword(
                    endpoint: webDAVEndpoint,
                    username: webDAVUsername
                )
            },
            set: { newValue in
                webDAVCredentialState.updatePassword(
                    newValue,
                    endpoint: webDAVEndpoint,
                    username: webDAVUsername
                )
            }
        )
    }

    private var webDAVConfiguration: WebDAVBackupConfiguration {
        webDAVCredentialState.configuration(
            endpoint: webDAVEndpoint,
            username: webDAVUsername
        )
    }

    private func remoteFileRow(_ file: WebDAVBackupRemoteFile) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.badge.clock")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.name)
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 10) {
                        if let modifiedAt = file.modifiedAt {
                            Text(modifiedAt.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let size = file.size {
                            Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack {
                Button {
                    Task {
                        await viewModel.previewWebDAVBackup(file, configuration: webDAVConfiguration)
                    }
                } label: {
                    Label("预览冲突", systemImage: "doc.text.magnifyingglass")
                }
                .disabled(viewModel.isRefreshingWebDAV)

                Spacer()

                Button {
                    Task {
                        await viewModel.restoreWebDAVBackup(
                            file,
                            configuration: webDAVConfiguration,
                            strategy: webDAVRestoreStrategy
                        )
                    }
                } label: {
                    Label("按策略恢复", systemImage: "arrow.triangle.merge")
                }
                .disabled(viewModel.isSyncingBackup)

                Spacer()

                Button(role: .destructive) {
                    Task {
                        await viewModel.deleteWebDAVBackup(file, configuration: webDAVConfiguration)
                    }
                } label: {
                    Label("删除远端", systemImage: "trash")
                }
                .disabled(viewModel.isSyncingBackup)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, AppSpacing.xSmall)
    }

    private func webDAVConflictRow(_ detail: WebDAVRestoreConflictDetail) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            HStack {
                Text(detail.title.isEmpty ? detail.id : detail.title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(detail.recordKind.title)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Text(detail.kind.title)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }
            if !detail.author.isEmpty {
                Text(detail.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("云端：\(detail.remoteUpdatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let localUpdatedAt = detail.localUpdatedAt {
                Text("本地：\(localUpdatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("本地：不存在")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            AppSegmentedControl(
                options: WebDAVRestoreRecordDecision.allCases.map { ($0, $0.title) },
                selection: Binding(
                    get: { viewModel.webDAVRestoreDecisions[detail.id] ?? .useGlobal },
                    set: { viewModel.setWebDAVRestoreDecision(recordKey: detail.id, decision: $0) }
                ),
                style: .surface,
                height: 32
            )
        }
        .padding(.vertical, AppSpacing.xSmall)
    }
}

private struct CloudBackupCategoryPage: View {
    @ObservedObject var viewModel: MeViewModel
    let category: BackupContentCategory
    let count: Int
    @Binding var isActive: Bool
    @State private var document: BackupFileDocument?
    @State private var isExporterPresented = false
    @State private var isImporterPresented = false
    @State private var exportPaywallFeature: PremiumFeature?

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("本地记录")
                    Spacer()
                    Text(category.countText(count))
                        .foregroundStyle(.secondary)
                }
                Text(categoryDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    Task {
                        do {
                            let artifact = try await viewModel.exportBackupData(category: category)
                            document = BackupFileDocument(data: artifact.data, suggestedFilename: artifact.suggestedFilename)
                            isExporterPresented = true
                        } catch {
                            if let required = error as? PremiumRequiredError { exportPaywallFeature = required.feature }
                            else { viewModel.actionMessage = String(localized: "\(category.title)导出失败：\(error.localizedDescription)") }
                        }
                    }
                } label: {
                    Label("导出\(category.title)", systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.isSyncingBackup)

                Button {
                    isImporterPresented = true
                } label: {
                    Label("恢复\(category.title)", systemImage: "square.and.arrow.down")
                }
                .disabled(viewModel.isSyncingBackup)
            } header: {
                Text("分类备份")
            } footer: {
                Text("导出的 .mtskbackup 文件只包含本分类数据。选择保存位置时可选 iCloud Drive；恢复会合并本分类记录，不修改其他分类。")
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .navigationTitle(category.title)
        .premiumPaywallSheet(feature: $exportPaywallFeature)
        .background(
            Color.clear
                .fileExporter(
                    isPresented: $isExporterPresented,
                    document: document,
                    contentType: BackupFileDocument.backupType,
                    defaultFilename: document?.suggestedFilename ?? "mtsk-\(category.fileNameComponent).mtskbackup"
                ) { result in
                    switch result {
                    case .success:
                        viewModel.markBackupExported()
                    case .failure(let error):
                        viewModel.actionMessage = String(localized: "\(category.title)导出失败：\(error.localizedDescription)")
                    }
                    document = nil
                }
        )
        .background(
            Color.clear
                .fileImporter(
                    isPresented: $isImporterPresented,
                    allowedContentTypes: BackupFileDocument.importContentTypes,
                    allowsMultipleSelection: false
                ) { result in
                    switch result {
                    case .success(let urls):
                        guard let url = urls.first else { return }
                        Task {
                            do {
                                let data = try await BackupFileLoader.readBackupData(from: url)
                                await viewModel.restoreBackup(from: data, expectedCategory: category)
                            } catch {
                                viewModel.actionMessage = String(localized: "读取\(category.title)备份失败：\(error.localizedDescription)")
                            }
                        }
                    case .failure(let error):
                        viewModel.actionMessage = String(localized: "打开\(category.title)备份失败：\(error.localizedDescription)")
                    }
                }
        )
        .overlay {
            if viewModel.isSyncingBackup {
                ProgressView("处理中…")
                    .padding(AppSpacing.standard)
                    .appBlurBackground(in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .onAppear { isActive = true }
        .onDisappear { isActive = false }
        .alert("提示", isPresented: Binding(
            get: { isActive && viewModel.actionMessage != nil },
            set: { newValue in
                if !newValue {
                    viewModel.dismissMessage()
                }
            }
        )) {
            Button("知道了", role: .cancel) {
                viewModel.dismissMessage()
            }
        } message: {
            Text(viewModel.actionMessage ?? "")
        }
    }

    private var categoryDescription: String {
        switch category {
        case .sources:
            return String(localized: "单独管理导入的书源站点。恢复后按更新时间合并站点。")
        case .bookshelf:
            return String(localized: "单独管理书架条目和当前阅读进度。恢复后按更新时间合并。")
        case .readingHistory:
            return String(localized: "单独管理不在书架中的阅读足迹，并一并备份搜索历史。")
        }
    }
}

private struct BackupFileDocument: FileDocument {
    static let backupType = UTType("com.mantou.mtsk.backup") ?? UTType(filenameExtension: "mtskbackup") ?? .json
    static var readableContentTypes: [UTType] { [backupType, .json] }
    /// 包含 `.data`，避免 iCloud Drive、微信/QQ 或第三方网盘把 `.mtskbackup` 识别为通用二进制时在系统文件选择器中被置灰。
    static var importContentTypes: [UTType] { [backupType, .json, .data] }

    let data: Data
    let suggestedFilename: String

    init(data: Data, suggestedFilename: String) {
        self.data = data
        self.suggestedFilename = suggestedFilename
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw ReaderError.storageFailure(String(localized: "备份文件为空。"))
        }
        self.data = data
        self.suggestedFilename = configuration.file.filename ?? "mtsk-backup.json"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct PlainTextFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    let data: Data
    let suggestedFilename: String

    init(data: Data, suggestedFilename: String) {
        self.data = data
        self.suggestedFilename = suggestedFilename
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        suggestedFilename = configuration.file.filename ?? "mtsk-bookshelf.txt"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct BinaryFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }

    let data: Data
    let suggestedFilename: String

    init(
        data: Data,
        suggestedFilename: String
    ) {
        self.data = data
        self.suggestedFilename = suggestedFilename
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        suggestedFilename = configuration.file.filename ?? "export.bin"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private let redJianDisclaimerText = """
红笺墨语提醒您：在使用红笺墨语前，请您务必仔细阅读并充分理解本声明内容。您可以选择不使用红笺墨语，但如果您使用红笺墨语，您的使用行为表示您知悉、理解并同意接受本声明的全部内容。

红笺墨语是一款可编程的网络浏览器（Web Browser），可通过编程浏览网络内容，包括但不限于文字、图片、音频和视频等。红笺墨语本身不提供任何数字内容，也不会对网络内容自动转码阅读，亦不会在服务器端保存任何数据。

您可以通过本地导入或通过访问网络的方式来使用红笺墨语。红笺墨语对其概不负责，亦不承担任何法律责任。任何通过使用红笺墨语而链接到第三方网页将视为附件或提供，您可能从这些网页中获取相关信息或服务，红笺墨语对其合法性概不负责，亦不承担任何责任。
"""

struct AboutPage: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var container: DependencyContainer
    @ObservedObject var viewModel: MeViewModel
    @State private var isDisclaimerPresented = false
    @State private var diagnosticPreview: AppLogger.DiagnosticExportPreview?
    @State private var pendingDiagnosticShareURL: URL?
    @State private var pendingDiagnosticError: String?
    @State private var shareErrorMessage: String?
    @StateObject private var sharePresenter = SystemSharePresenter()
    @State private var diagnosticExcludedCategories: Set<LogCategory> = []
    @State private var diagnosticExcludingSensitive = false
    @State private var isBuildingPreview = false
    @State private var isXProfileActionPresented = false
    @State private var didCopyXProfileLink = false

    private let contactGroupURL = URL(string: "https://qm.qq.com/q/hnQ9sXO6Uo")!
    private let developerGroupURL = URL(string: "https://qm.qq.com/q/izSWsOvSv0")!
    private let appStoreURL = URL(string: "https://apps.apple.com/us/app/%E7%BA%A2%E7%AC%BA%E5%A2%A8%E8%AF%AD/id6768168121")!
    private let sourceRepositoryURL = URL(string: "https://github.com/cloudmantou/mtsk-open-source")!
    private let bilibiliProfileURL = URL(string: "https://bili2233.cn/EQjJDx3")!

    private var feedbackPageURL: URL {
        let base = URL(string: "https://cloudmantoua.top/post/hongjian-mtsk#feedback")!
        guard var components = URLComponents(string: "https://cloudmantoua.top/post/hongjian-mtsk") else { return base }
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let versionParam = buildNumber.isEmpty ? shortVersion : "\(shortVersion)（\(buildNumber)）"
        let device = UIDevice.current
        let envParam = "\(device.model) / \(device.systemName) \(device.systemVersion)"
        components.queryItems = [
            URLQueryItem(name: "appVersion", value: versionParam),
            URLQueryItem(name: "environment", value: envParam),
        ]
        components.fragment = "feedback"
        return components.url ?? base
    }
    @State private var showsAnnouncement = false
    private let xProfileURL = URL(string: "https://x.com/cloud8813942671")!

    private var appShortVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return "v\(short)"
    }

    /// 版本号后面带括号标出 build，方便区分同版本的不同构建。
    private var appVersionText: String {
        guard let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String, !build.isEmpty else {
            return appShortVersionText
        }
        return "\(appShortVersionText) (\(build))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: AppSpacing.compact) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(XiangseStyle.accent)
                        .frame(width: 60, height: 60)
                        .overlay {
                            Image(systemName: "books.vertical.fill")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    Text(appVersionText)
                        .appFont(size: 18)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, AppSpacing.large)
            }

            actionRow("意见反馈", subtitle: String(localized: "直达红笺墨语反馈页，查看回复与处理进度"))
            actionRow("版本更新", subtitle: String(localized: "前往官方网站查看更新"))
            Button {
                showsAnnouncement = true
            } label: {
                HStack {
                    Text("公告")
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .accessibilityIdentifier("about.announcement")
            actionRow("官方网站", subtitle: AppAnnouncements.officialWebsiteURL.absoluteString)
            actionRow("GitHub 源码仓库", subtitle: "cloudmantou/mtsk-open-source")
                .accessibilityIdentifier("about.sourceRepository")
            actionRow("App Store（美区）")
                .accessibilityIdentifier("about.usAppStore")
            actionRow(
                "在 X 上关注开发者",
                subtitle: didCopyXProfileLink
                    ? String(localized: "链接已复制 · @cloud8813942671")
                    : String(localized: "获取更新动态与开发进展 · @cloud8813942671"),
                subtitleLineLimit: 2
            )
            .accessibilityIdentifier("about.xProfile")
            actionRow("在哔哩哔哩关注开发者")
                .accessibilityIdentifier("about.bilibiliProfile")
            actionRow("红笺墨语开发交流群", subtitle: String(localized: "点击加入 QQ 群聊"))
                .accessibilityIdentifier("about.developerGroup")
            actionRow("联系我们", subtitle: String(localized: "点击链接加入群聊【红笺墨语】"))
            actionRow("发送日志", subtitle: String(localized: "预览确认后导出最近日志与书源回放记录"))
            actionRow("分享 App")
            actionRow("隐私政策")
            actionRow("用户协议")
            actionRow("免责声明")
        }
        .appReadableListWidth()
        .listStyle(.insetGrouped)
        .inkScrollBackground()
        .navigationTitle("关于我们")
        .sheet(isPresented: $showsAnnouncement) {
            NavigationView {
                AnnouncementPage()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showsAnnouncement = false }
                        }
                    }
            }
            .navigationViewStyle(.stack)
        }
        .background(SystemShareAnchor(presenter: sharePresenter).frame(width: 0, height: 0))
        .confirmationDialog("在 X 上关注开发者", isPresented: $isXProfileActionPresented, titleVisibility: .visible) {
            Button("打开 X 主页") {
                openURL(xProfileURL) { accepted in
                    if !accepted {
                        shareErrorMessage = String(localized: "无法打开 X 主页，请复制链接后在浏览器中访问。")
                    }
                }
            }
            Button("复制链接") {
                UIPasteboard.general.string = xProfileURL.absoluteString
                didCopyXProfileLink = true
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text(xProfileURL.absoluteString)
        }
        .sheet(isPresented: $isDisclaimerPresented) {
            DisclaimerSheet()
        }
        .sheet(
            isPresented: Binding(
                get: { diagnosticPreview != nil },
                set: { isPresented in
                    if !isPresented {
                        diagnosticPreview = nil
                    }
                }
            ),
            onDismiss: {
                if let url = pendingDiagnosticShareURL {
                    pendingDiagnosticShareURL = nil
                    presentShare(items: [url], diagnostic: true)
                } else if let error = pendingDiagnosticError {
                    pendingDiagnosticError = nil
                    shareErrorMessage = error
                }
            }
        ) {
            if let preview = diagnosticPreview {
                DiagnosticPreviewSheet(
                    preview: preview,
                    excludedCategories: $diagnosticExcludedCategories,
                    excludingSensitive: $diagnosticExcludingSensitive,
                    onConfirm: confirmDiagnosticShare,
                    onCancel: { diagnosticPreview = nil }
                )
            }
        }
        .alert("提示", isPresented: Binding(
            get: { shareErrorMessage != nil },
            set: { if !$0 { shareErrorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { shareErrorMessage = nil }
        } message: {
            Text(shareErrorMessage ?? "")
        }
        .pageLifecycleLog("AboutPage") {
            "disclaimerPresented=\(isDisclaimerPresented), diagnosticPreviewPresented=\(diagnosticPreview != nil)"
        }
    }

    private func actionRow(_ title: String, subtitle: String? = nil, subtitleLineLimit: Int = 1) -> some View {
        Button {
            guard !isBuildingPreview, !sharePresenter.isBusy,
                  diagnosticPreview == nil, pendingDiagnosticShareURL == nil else { return }
            handleAction(title)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    // `title` doubles as the action key in handleAction; only the label is localized.
                    Text(LocalizedStringKey(title))
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .appFont(size: 13)
                            .foregroundStyle(.secondary)
                            .lineLimit(subtitleLineLimit)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AppRowHighlightButtonStyle())
    }

    private func handleAction(_ title: String) {
        switch title {
        case "在 X 上关注开发者":
            isXProfileActionPresented = true
        case "官方网站":
            openURL(AppAnnouncements.officialWebsiteURL)
        case "GitHub 源码仓库":
            openURL(sourceRepositoryURL)
        case "App Store（美区）":
            openURL(appStoreURL)
        case "在哔哩哔哩关注开发者":
            openURL(bilibiliProfileURL)
        case "红笺墨语开发交流群":
            openURL(developerGroupURL)
        case "联系我们":
            openURL(contactGroupURL)
        case "意见反馈":
            openURL(feedbackPageURL)
        case "隐私政策":
            openURL(AppAnnouncements.privacyPolicyURL)
        case "用户协议":
            openURL(AppAnnouncements.termsOfServiceURL)
        case "免责声明":
            isDisclaimerPresented = true
        case "发送日志":
            buildDiagnosticPreview()
        case "版本更新":
            openURL(AppAnnouncements.officialWebsiteURL)
        case "分享 App":
            presentShare(items: [
                "红笺墨语 \(appShortVersionText)",
                AppAnnouncements.officialWebsiteURL
            ])
        default:
            break
        }
    }

    /// 先搭预览快照再弹确认页；快照构建在后台线程，不卡 UI。
    private func buildDiagnosticPreview() {
        guard !isBuildingPreview else { return }
        isBuildingPreview = true
        diagnosticExcludedCategories = []
        diagnosticExcludingSensitive = false
        let logger = container.logger
        Task {
            let preview = await Task.detached(priority: .userInitiated) {
                logger.buildExportPreview()
            }.value
            await MainActor.run {
                isBuildingPreview = false
                if !preview.hasExportableContent {
                    shareErrorMessage = String(localized: "暂无可导出的日志。")
                } else {
                    diagnosticPreview = preview
                }
            }
        }
    }

    /// 预览页确认后才真正导出并调起系统分享。
    private func confirmDiagnosticShare() {
        guard diagnosticPreview != nil else { return }
        container.logger.log("diagnostic share preview confirmed", category: .diagnostic)
        do {
            let url = try container.logger.exportDiagnosticLog(
                excludingCategories: diagnosticExcludedCategories,
                excludingSensitive: diagnosticExcludingSensitive
            )
            pendingDiagnosticShareURL = url
            diagnosticPreview = nil
        } catch {
            pendingDiagnosticError = String(localized: "日志导出失败：\(error.localizedDescription)")
            diagnosticPreview = nil
        }
    }

    private func presentShare(items: [Any], diagnostic: Bool = false) {
        sharePresenter.present(items: items) { result in
            switch result {
            case .dismissed:
                if diagnostic {
                    container.logger.log("diagnostic share dismissed", category: .diagnostic)
                }
            case .unavailable:
                container.logger.log("system share unavailable: \(sharePresenter.failureReason ?? "unknown")", category: .diagnostic)
                shareErrorMessage = String(localized: "暂时无法打开分享，请关闭其他弹窗后重试。")
            }
        }
    }
}

/// 原生 sheet 展示的免责声明页面
private struct DisclaimerSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CompatibleNavigationRoot {
            ScrollView {
                Text(redJianDisclaimerText)
                    .appFont(size: 15)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(6)
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, AppSpacing.large)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .inkScrollBackground()
            .navigationTitle("免责声明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("知晓并同意") { dismiss() }
                        .buttonStyle(AppPressableButtonStyle())
                        .appFont(size: 16, weight: .medium)
                        .foregroundStyle(XiangseStyle.readerAccent)
                }
            }
        }
    }
}

/// 「外观与反馈」分区：内置主题（灯下需要 Pro）、已安装的导入主题、应用图标与全局振动反馈。
private struct AppearanceSettingsSection: View {
    @Environment(\.readerSystemColorScheme) private var readerSystemColorScheme
    @ObservedObject var store: AppSkinStore
    let premiumGate: PremiumGate
    @AppStorage(AppHaptics.userDefaultsKey) private var hapticsEnabled = true
    @State private var isSwitching = false
    @State private var switchTask: Task<Void, Never>?
    @State private var pendingThemeID: String?
    @State private var showsConfirmation = false
    @State private var applyError: String?
    @State private var paywallFeature: PremiumFeature?
    /// 被付费拦下的主题：在付费页解锁后直接切过去。
    @State private var blockedThemeID: String?

    private struct Option: Identifiable {
        let id: String
        let title: String
    }

    private var options: [Option] {
        AppTheme.builtins.map { Option(id: $0.id, title: $0.requiredFeature == nil ? $0.title : "\($0.title)（Pro）") }
            + store.installed.filter(\.isUsable).map { Option(id: $0.id, title: $0.title) }
    }

    private var currentTitle: String { store.theme.title }

    private var brokenThemes: [ThemeLibrary.Entry] { store.installed.filter { !$0.isUsable } }

    private func switchTheme(to themeID: String) {
        guard !isSwitching else { return }
        isSwitching = true
        switchTask = Task {
            defer { isSwitching = false }
            do {
                try await store.applyResolved(themeID: themeID, systemScheme: readerSystemColorScheme)
            } catch is CancellationError {
                return
            } catch {
                if let feature = error.premiumRequiredFeature {
                    blockedThemeID = themeID
                    paywallFeature = feature
                } else {
                    applyError = error.localizedDescription
                }
            }
        }
    }

    var body: some View {
        Section {
            Picker("界面风格", selection: Binding(
                get: { store.theme.id },
                set: { selection in
                    guard selection != store.theme.id else { return }
                    pendingThemeID = selection
                    showsConfirmation = true
                }
            )) {
                ForEach(options) { option in
                    Text(option.title).tag(option.id)
                }
            }
            .pickerStyle(.menu)
            .disabled(isSwitching)
            .onDisappear { switchTask?.cancel() }
            .accessibilityIdentifier("app.skin.picker")
            .accessibilityValue(currentTitle)
            .premiumPaywallSheet(feature: $paywallFeature) { _ in
                guard let themeID = blockedThemeID else { return }
                blockedThemeID = nil
                switchTheme(to: themeID)
            }
            .alert("切换界面风格？", isPresented: $showsConfirmation) {
                Button("取消", role: .cancel) { pendingThemeID = nil }
                Button("切换") {
                    guard let selection = pendingThemeID else { return }
                    pendingThemeID = nil
                    switchTheme(to: selection)
                }
            } message: {
                Text("切换后界面会重新加载")
            }
            .alert("主题无法使用", isPresented: Binding(
                get: { applyError != nil },
                set: { if !$0 { applyError = nil } }
            )) {
                Button("好", role: .cancel) { applyError = nil }
            } message: {
                Text(applyError ?? "")
            }

            if isSwitching { ProgressView("正在确认购买权益…") }

            if store.theme.id == AppTheme.blackHoleID {
                BlackHoleAppearanceSettings()
            }

            if store.theme.id == AppTheme.yelanID {
                YelanAppearanceSettings()
            }

            NavigationLink {
                ThemeManagerView(store: store)
            } label: {
                HStack(spacing: 12) {
                    Text("管理与导入主题")
                    Spacer(minLength: 8)
                    if store.isReadingImport {
                        ProgressView()
                    } else if !store.installed.isEmpty {
                        Text("已导入 \(store.installed.count) 个").foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("app.theme.installed")

            NavigationLink {
                AppIconSettingsView(gate: premiumGate)
            } label: {
                HStack {
                    Text("应用图标")
                    PremiumFeatureBadge()
                }
            }
            .accessibilityIdentifier("settings.appIcons")

            Toggle("振动反馈", isOn: $hapticsEnabled)
                .accessibilityIdentifier("settings.haptics.enabled")
        } header: {
            Text("外观与反馈")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("切换界面风格后会重新加载；关闭振动反馈后，App 内的按键、目录和列表操作均不触发振动。")
                if let reason = store.fallbackReason {
                    (Text(Image(systemName: "exclamationmark.triangle.fill")) + Text(" " + reason))
                        .foregroundStyle(.orange)
                }
                if !brokenThemes.isEmpty {
                    Text("有 \(brokenThemes.count) 个导入的主题无法使用，可在「管理与导入主题」里查看原因或删除。")
                }
            }
        }
        .task { await store.reloadInstalledInBackground() }
    }
}

private extension BackupContentCategory {
    func countText(_ count: Int) -> String {
        switch self {
        case .sources: String(localized: "\(count) 个站点")
        case .bookshelf: String(localized: "\(count) 本")
        case .readingHistory: String(localized: "\(count) 条")
        }
    }
}
