//
//  SiteManagerReplicaView.swift
//  mtsk
//
//  Created by Codex on 2026/4/18.
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct SiteManagerReplicaView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var container: DependencyContainer
    @ObservedObject var viewModel: SourceLibraryViewModel

    @State private var filterState: SiteReplicaStateFilter = .all
    @State private var filterFormat: SiteReplicaFormatFilter = .all
    @State private var searchText = ""
    @State private var appliedSearchText = ""
    @State private var projectionCache = SiteManagerProjectionCache()
    @State private var isImportMenuPresented = false
    @State private var isLocalFilePickerPresented = false
    @State private var isURLImportPresented = false
    @State private var isQRScannerPresented = false
    @State private var hasClipboardURLHint = false
    @State private var dismissedClipboardBanner = false
    @State private var importURLText = ""
    @State private var isImportPreviewPresented = false
    @State private var isEditingList = false
    @State private var selectedSourceIDs: Set<String> = []
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var suppressedNoticeID: String?
    @State private var exportDocument: SourceExportDocument?
    /// 还没弹出保存的导出文件（选了两种书源时有两个，一个接一个弹）。
    @State private var exportQueue: [SourceExportFile] = []
    /// 选中的书源里有香色书源：先问导出成 `.xbs` 还是 JSON。
    @State private var xiangseExportCandidates: [SourceSummary]?
    @State private var isSourceExporterPresented = false
    @State private var deleteConfirmation: SiteDeleteConfirmation?
    @State private var selectedDetailSource: StoredSource?
    @State private var isCheckSheetPresented = false
    @State private var isSourceDebuggerPresented = false
    @State private var isDisableSearchFailingConfirmPresented = false
    @State private var isDisableRedundantMirrorsConfirmPresented = false
    @State private var pinnedTopIDs: Set<String> = {
        let saved = UserDefaults.standard.stringArray(forKey: "site_manager_pinned_top_ids") ?? []
        return Set(saved)
    }()

    var body: some View {
        let snapshot = listSnapshot
        let visibleSelected = visibleSelectedSources(in: snapshot.filteredSources)
        let visibleSelectedCount = visibleSelected.count

        ZStack(alignment: .bottom) {
            InkPaper.groupedCanvas
                .ignoresSafeArea()

            VStack(spacing: 0) {
                SiteManagerHeader(
                    totalCount: snapshot.displayedSiteCount,
                    // 与 totalCount 同一范围（当前搜索 / 启用筛选后的结果），不会出现「共 2 个 · 已启用 169」。
                    enabledCount: snapshot.filteredSources.reduce(0) { $0 + ($1.isEnabled ? 1 : 0) },
                    onBack: { dismiss() },
                    onImport: { isImportMenuPresented = true },
                    moreMenu: {
                        siteMoreMenuContent(
                            filteredSources: snapshot.filteredSources,
                            visibleSelected: visibleSelected
                        )
                    }
                )

                // 宽屏上过滤栏与列表一起限制宽度并居中；手机上无变化。
                VStack(spacing: 0) {
                    if hasClipboardURLHint && !dismissedClipboardBanner {
                        HStack(spacing: 10) {
                            Image(systemName: "link.badge.plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(InkPaper.accent)
                            Text("检测到剪贴板有链接，点击一键导入书源")
                                .appFont(size: 12.5, weight: .medium)
                                .foregroundStyle(InkPaper.ink)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button("导入") {
                                importFromClipboard()
                            }
                            .appFont(size: 12.5, weight: .semibold)
                            .foregroundStyle(InkPaper.accent)
                            Button {
                                dismissedClipboardBanner = true
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(InkPaper.inkTertiary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(InkPaper.accentSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    }

                    SiteManagerFilterPanel(
                        filterState: $filterState,
                        filterFormat: $filterFormat,
                        formatCounts: projectionCache.formatCounts(
                            owner: ObjectIdentifier(viewModel), revision: viewModel.sourcesRevision,
                            sources: viewModel.sources, state: filterState, query: appliedSearchText
                        ),
                        searchText: $searchText,
                        isEditingList: isEditingList,
                        selectedCount: visibleSelectedCount
                    )

                    if snapshot.displayedSiteCount == 0 && viewModel.sources.isEmpty {
                        emptySourceState
                    } else {
                        SiteManagerTableView(
                            sections: snapshot.sectionModels,
                            isEditingList: isEditingList,
                            selectedSourceIDs: Set(visibleSelected.map(\.id)),
                            pinnedTopIDs: pinnedTopIDs,
                            searchFailingAliases: viewModel.searchFailingAliases,
                            bottomPadding: siteListBottomPadding,
                            onTap: { summary in
                                Task { selectedDetailSource = await viewModel.loadSource(summary) }
                            },
                            onToggleEnabled: { source in
                                Task { await viewModel.setSourcesEnabled([source], enabled: !source.isEnabled) }
                            },
                            onLongPress: { source in
                                if !isEditingList {
                                    withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
                                        isEditingList = true
                                        selectedSourceIDs.insert(source.id)
                                    }
                                }
                            },
                            onToggleTop: { source in
                                toggleToTop(for: source)
                            },
                            onShare: { source in
                                exportSources([source])
                            },
                            onDelete: { source in
                                requestDelete(sources: [source], title: "删除站点")
                            },
                            onToggleSelection: { source in
                                toggleSelection(for: source)
                            }
                        )
                    }
                }
                .appReadableListWidth()
            }
            // 撑满整屏并顶部对齐：空列表时内容高度不足，ZStack(alignment: .bottom)
            // 会把整个 VStack 压到屏幕下半部分，顶栏跑到屏幕中间。
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear { presentExternalImportPreviewIfPending() }
            .onChangeCompat(of: viewModel.isExternalImportPreviewPending) { _ in presentExternalImportPreviewIfPending() }
            .sheet(isPresented: importPreviewPresentation) {
                if let preview = viewModel.importPreview {
                    SourceImportPreviewSheet(
                        preview: preview,
                        isImporting: viewModel.isImporting,
                        onCancel: {
                            viewModel.cancelImportPreview()
                            isImportPreviewPresented = false
                        },
                        onImport: { selectedAliases in
                            Task {
                                await viewModel.confirmImportPreview(selectedAliases: selectedAliases)
                                if viewModel.importPreview == nil {
                                    isImportPreviewPresented = false
                                }
                                showToast(viewModel.notice?.message ?? "导入已完成")
                            }
                        }
                    )
                }
            }
            .sheet(item: $selectedDetailSource) { source in
                CompatibleNavigationRoot {
                    SourceDetailView(viewModel: viewModel.makeSourceDetailViewModel(source: source))
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button("关闭") {
                                    selectedDetailSource = nil
                                }
                            }
                        }
                }
            }

            .sheet(isPresented: $isCheckSheetPresented) {
                SiteCheckSheet(viewModel: viewModel, targets: currentCheckTargets)
            }
            .sheet(isPresented: $isSourceDebuggerPresented) {
                CompatibleNavigationRoot {
                    SourceDebuggerSettingsPage(container: container)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button("关闭") {
                                    isSourceDebuggerPresented = false
                                }
                            }
                        }
                }
            }

            if isEditingList {
                VStack(spacing: AppSpacing.small) {
                    siteBatchAvailabilityBar(visibleSelected: visibleSelected)

                    SiteListBatchActionBar(
                        selectedCount: visibleSelectedCount,
                        totalCount: snapshot.filteredSources.count,
                        isChecking: viewModel.isCheckingSources,
                        checkProgress: viewModel.isCheckingSources ? viewModel.sourceCheckProgress : nil,
                        onDone: {
                            exitEditingMode()
                        },
                        onSelectAll: { selectAllFilteredSources() },
                        onClearSelection: { clearSelectedSources() },
                        onExport: { exportActionTargets() },
                        onFlip: { invertFilteredSourceSelection() },
                        onDelete: { requestDeleteSelectedSources() },
                        onCheck: { checkActionTargets() }
                    )
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
                .transition(.appMoveFade(edge: .bottom))
            }

            if let toastMessage {
                VStack {
                    Spacer()
                    AppToastBanner(message: toastMessage)
                        .padding(.bottom, 26)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(AppMotion.overlay(reduceMotion: reduceMotion), value: isEditingList)
        .animation(AppMotion.overlay(reduceMotion: reduceMotion), value: viewModel.sourceCheckProgress != nil)
        .hidesNavigationBarCompat()
        .confirmationDialog(
            "禁用搜索屡次失败的站点",
            isPresented: $isDisableSearchFailingConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("禁用 \(viewModel.enabledSearchFailingSources.count) 个站点", role: .destructive) {
                Task {
                    await viewModel.disableSearchFailingSources()
                    showToast(viewModel.notice?.message ?? "已禁用")
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(disableSearchFailingMessage)
        }
        .confirmationDialog(
            "整理重复站点",
            isPresented: $isDisableRedundantMirrorsConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("每组保留一个，禁用 \(viewModel.redundantMirrorSources.count) 个", role: .destructive) {
                Task {
                    await viewModel.disableRedundantMirrorSources()
                    showToast(viewModel.notice?.message ?? "已禁用")
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(disableRedundantMirrorsMessage)
        }
        .confirmationDialog("导入书源", isPresented: $isImportMenuPresented, titleVisibility: .visible) {
            Button("扫码导入书源") {
                isQRScannerPresented = true
            }
            Button("从剪贴板一键导入") {
                importFromClipboard()
            }
            Button("从 URL 导入") {
                isURLImportPresented = true
            }
            Button("从本地文件选择") {
                isLocalFilePickerPresented = true
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("支持香色 (.xbs) 与阅读 (.json) 书源直链、一键导入链接、二维码扫描或本地文件导入。")
        }
        .sheet(isPresented: $isQRScannerPresented) {
            SourceQRCodeScannerSheet { scannedText in
                Task {
                    showToast("正在解析二维码书源…")
                    guard let parsed = await viewModel.importFromScannedText(scannedText) else { return }
                    if parsed {
                        presentImportPreviewAfterModalDismissal()
                        showToast("已解析，请确认导入")
                    } else {
                        showToast(viewModel.notice?.message ?? "二维码书源解析失败")
                    }
                }
            }
        }
        .onAppear {
            probeClipboardForURL()
        }
        .sheet(isPresented: $isLocalFilePickerPresented) {
            LocalDocumentImportPicker(
                allowedContentTypes: supportedImportTypes,
                allowsMultipleSelection: false,
                onPick: { result in
                    isLocalFilePickerPresented = false
                    switch result {
                    case .success(let urls):
                        guard let url = urls.first else { return }
                        Task {
                            guard let parsed = await viewModel.previewFileImport(at: url) else { return }
                            if parsed {
                                presentImportPreviewAfterModalDismissal()
                                showToast("已解析，请确认导入")
                            } else {
                                showToast(viewModel.notice?.message ?? "导入失败")
                            }
                        }
                    case .failure(let error):
                        showToast(error.localizedDescription)
                    }
                },
                onCancel: {
                    isLocalFilePickerPresented = false
                }
            )
        }
        .sheet(isPresented: $isURLImportPresented) {
            SourceURLImportSheet(
                urlText: $importURLText,
                isImporting: viewModel.isImporting,
                onCancel: {
                    isURLImportPresented = false
                },
                onImport: {
                    Task {
                        guard let parsed = await viewModel.importFromURL(importURLText) else { return }
                        if parsed {
                            isURLImportPresented = false
                            presentImportPreviewAfterModalDismissal()
                            showToast("已解析，请确认导入")
                        } else {
                            showToast(viewModel.notice?.message ?? "URL 导入失败")
                        }
                    }
                }
            )
        }
        .fileExporter(
            isPresented: $isSourceExporterPresented,
            document: exportDocument,
            contentType: exportDocument?.contentType ?? .json,
            defaultFilename: exportDocument?.suggestedFilename ?? "book-sources.json"
        ) { result in
            switch result {
            case .success:
                if exportQueue.isEmpty {
                    showToast("书源已导出")
                } else {
                    // 下一个文件（另一种格式），等这个保存面板收起再弹。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { presentNextExport() }
                }
            case .failure(let error):
                exportQueue.removeAll()
                showToast("导出失败：\(error.localizedDescription)")
            }
            exportDocument = nil
        }
        .confirmationDialog(
            xiangseExportTitle,
            isPresented: Binding(get: { xiangseExportCandidates != nil }, set: { if !$0 { xiangseExportCandidates = nil } }),
            titleVisibility: .visible
        ) {
            Button("香色 .xbs（推荐，可直接用香色或本 App 打开）") {
                if let sources = xiangseExportCandidates { startExport(sources, xiangseFormat: .xbs) }
                xiangseExportCandidates = nil
            }
            Button("JSON（不加密，便于编辑）") {
                if let sources = xiangseExportCandidates { startExport(sources, xiangseFormat: .json) }
                xiangseExportCandidates = nil
            }
            Button("取消", role: .cancel) { xiangseExportCandidates = nil }
        } message: {
            Text(xiangseExportMessage)
        }
        .alert(item: $deleteConfirmation) { request in
            Alert(
                title: Text(request.title),
                message: Text(request.message),
                primaryButton: .destructive(Text("删除")) {
                    performDelete(ids: request.sourceIDs)
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
        .overlay(alignment: .bottom) {
            if toastMessage == nil,
               let notice = viewModel.notice,
               notice.id != suppressedNoticeID {
                AppNoticeView(notice: notice)
                    .padding(.horizontal, AppSpacing.standard)
                    .padding(.bottom, AppSpacing.small)
                    .allowsHitTesting(false)
                    .transition(.appMoveFade(edge: .bottom))
            }
        }
        .onChangeCompat(of: viewModel.notice?.id) { newID in
            if newID == nil || newID != suppressedNoticeID {
                suppressedNoticeID = nil
            }
        }
        .task { await viewModel.loadSources() }
        .task(id: searchText) {
            let query = searchText
            if !query.isEmpty {
                do { try await Task.sleep(nanoseconds: 250_000_000) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            appliedSearchText = query
        }
        .pageLifecycleLog("SiteManagerReplicaView") {
            "filter=\(filterState.rawValue) displayed=\(snapshot.displayedSiteCount) sources=\(viewModel.sources.count) editing=\(isEditingList)"
        }
    }

    private struct ListSnapshot {
        let filteredSources: SiteManagerSourceCollection
        let sectionModels: [SiteManagerSectionModel]

        var displayedSiteCount: Int {
            filteredSources.count
        }
    }

    private var listSnapshot: ListSnapshot {
        let projection = projectionCache.project(
            owner: ObjectIdentifier(viewModel), revision: viewModel.sourcesRevision,
            sources: viewModel.sources, state: filterState, format: filterFormat, query: appliedSearchText, pinned: pinnedTopIDs)
        return ListSnapshot(filteredSources: projection.sources, sectionModels: projection.sections)
    }

    private var supportedImportTypes: [UTType] {
        SourceImportFileTypes.contentTypes
    }

    private var importPreviewPresentation: Binding<Bool> {
        Binding(
            get: {
                isImportPreviewPresented && viewModel.importPreview != nil
            },
            set: { isPresented in
                if !isPresented {
                    isImportPreviewPresented = false
                    viewModel.cancelImportPreview()
                }
            }
        )
    }

    /// 外部打开的书源（文件、链接）解析完了：和本页「导入」一样弹出预览，由用户确认。
    private func presentExternalImportPreviewIfPending() {
        guard viewModel.isExternalImportPreviewPending else { return }
        viewModel.isExternalImportPreviewPending = false
        presentImportPreviewAfterModalDismissal()
    }

    private func presentImportPreviewAfterModalDismissal() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if viewModel.importPreview != nil {
                isImportPreviewPresented = true
            }
        }
    }

    private var filteredSources: [SourceSummary] {
        Array(listSnapshot.filteredSources)
    }

    private func makeFilteredSources() -> SiteManagerSourceCollection {
        SiteManagerSourceCollection(viewModel.sources).filtering(state: filterState, format: filterFormat, query: searchText)
    }

    private func makeSectionModels(from sources: SiteManagerSourceCollection) -> [SiteManagerSectionModel] {
        sources.sectionModels(pinnedTopIDs: pinnedTopIDs)
    }

    private var siteListBottomPadding: CGFloat {
        isEditingList ? 240 : 48
    }

    private var disableRedundantMirrorsMessage: String {
        let targets = viewModel.redundantMirrorSources
        let preview = targets.prefix(3).map(\.name).joined(separator: "、")
        let suffix = targets.count > 3 ? "等" : ""
        return "有 \(viewModel.redundantMirrorGroupCount) 组书源在搜索里返回的结果逐条完全相同，多半是同一个站换了域名。"
            + "每组保留一个，禁用\(preview)\(suffix) \(targets.count) 个，搜索能少等这些页面加载。禁用后可随时在「禁用」里重新启用。"
    }

    private var disableSearchFailingMessage: String {
        let targets = viewModel.enabledSearchFailingSources
        let preview = targets.prefix(3).map(\.name).joined(separator: "、")
        let suffix = targets.count > 3 ? "等" : ""
        return "\(preview)\(suffix)在最近 \(SourceSearchHealthStore.flagThreshold) 次以上的搜索里都没有返回结果，"
            + "每次搜索仍要等它们超时。禁用后可随时在「禁用」里重新启用。"
    }

    @ViewBuilder
    private func siteMoreMenuContent(
        filteredSources: SiteManagerSourceCollection,
        visibleSelected: [SourceSummary]
    ) -> some View {
        let availabilityTargets = isEditingList ? visibleSelected : Array(filteredSources)
        let enableTargets = availabilityTargets.filter { !$0.isEnabled }
        let disableTargets = availabilityTargets.filter(\.isEnabled)
        let exportTargets = isEditingList ? visibleSelected : Array(filteredSources)

        Group {
            Button {
                exportActionTargets()
            } label: {
                Label(
                    isEditingList ? "导出已选（\(exportTargets.count)）" : "导出站点",
                    systemImage: "square.and.arrow.up"
                )
            }
            .disabled(exportTargets.isEmpty)

            Button {
                guard !isEditingList || !selectedRealSources.isEmpty else {
                    showToast("请先选中书源")
                    return
                }
                isCheckSheetPresented = true
            } label: {
                Label(
                    isEditingList ? "检测已选（\(visibleSelected.count)）" : "检测站点",
                    systemImage: "checkmark.shield"
                )
            }
            .disabled(isEditingList && visibleSelected.isEmpty)

            Button {
                isSourceDebuggerPresented = true
            } label: {
                Label("书源调试", systemImage: "ladybug")
            }

            // 只在确实有这样的源时出现：大多数用户的菜单保持原样。
            if !viewModel.enabledSearchFailingSources.isEmpty {
                Button {
                    isDisableSearchFailingConfirmPresented = true
                } label: {
                    Label(
                        "禁用失效站点（\(viewModel.enabledSearchFailingSources.count)）",
                        systemImage: "exclamationmark.triangle"
                    )
                }
            }

            if !viewModel.redundantMirrorSources.isEmpty {
                Button {
                    isDisableRedundantMirrorsConfirmPresented = true
                } label: {
                    Label(
                        "整理重复站点（\(viewModel.redundantMirrorGroupCount) 组）",
                        systemImage: "square.on.square"
                    )
                }
            }
        }

        Group {
            Button {
                setEnabledForCurrentTargets(true)
            } label: {
                Label(
                    isEditingList ? "启用已选（\(enableTargets.count)）" : "启用（\(enableTargets.count)）",
                    systemImage: "checkmark"
                )
            }
            .disabled(enableTargets.isEmpty)

            Button {
                setEnabledForCurrentTargets(false)
            } label: {
                Label(
                    isEditingList ? "禁用已选（\(disableTargets.count)）" : "禁用（\(disableTargets.count)）",
                    systemImage: "nosign"
                )
            }
            .disabled(disableTargets.isEmpty)

            Button {
                invertEnabledForTargets()
            } label: {
                Label(
                    "反转可用性（\(availabilityTargets.count)）",
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            .disabled(availabilityTargets.isEmpty)

            if !isEditingList {
                Button {
                    withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
                        isEditingList = true
                    }
                } label: {
                    Label(String(localized: "批量选择"), systemImage: "checkmark.circle")
                }
            }
        }

        Divider()

        Group {
            Button(role: .destructive) {
                requestDeleteSelectedSources()
            } label: {
                Label(
                    isEditingList ? "删除已选（\(visibleSelected.count)）" : "删除被选中站点",
                    systemImage: "trash"
                )
            }
            .disabled(!isEditingList || visibleSelected.isEmpty)

            Button(role: .destructive) {
                requestDeleteDisabledSources()
            } label: {
                Label("删除被禁用站点", systemImage: "trash.slash")
            }

            Button(role: .destructive) {
                deleteConfirmation = SiteDeleteConfirmation(
                    title: "删除全部书源",
                    message: "将删除全部 \(viewModel.sources.count) 个书源并清除对应置顶状态。书架、阅读进度和已下载内容会保留；联网阅读需重新导入书源。此操作无法撤销。",
                    sourceIDs: Set(viewModel.sources.map(\.id))
                )
            } label: {
                Label("删除全部书源", systemImage: "trash")
            }
            .disabled(viewModel.sources.isEmpty)
        }
    }

    private func siteBatchAvailabilityBar(visibleSelected: [SourceSummary]) -> some View {
        let enableCount = visibleSelected.reduce(0) { $0 + ($1.isEnabled ? 0 : 1) }
        let disableCount = visibleSelected.count - enableCount
        let invertCount = visibleSelected.count

        return HStack(spacing: AppSpacing.small) {
            batchAvailabilityButton(
                title: "启用（\(enableCount)）",
                enabled: enableCount > 0,
                action: { setEnabledForCurrentTargets(true) }
            )
            batchAvailabilityButton(
                title: "禁用（\(disableCount)）",
                enabled: disableCount > 0,
                action: { setEnabledForCurrentTargets(false) }
            )
            batchAvailabilityButton(
                title: "反转可用性（\(invertCount)）",
                enabled: invertCount > 0,
                action: { invertEnabledForTargets() }
            )
        }
        .padding(.horizontal, AppSpacing.compact)
        .padding(.vertical, 8)
        .background(InkPaper.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(InkPaper.separator, lineWidth: 0.5)
        }
        .appFloatingShadow()
    }

    private func batchAvailabilityButton(
        title: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let enabledTextColor: Color = AppSkinLayout.active.siteManager.isInk ? InkPaper.ink : .white
        return Button(action: action) {
            Text(title)
                .appFont(size: 12, weight: .semibold)
                .foregroundStyle(enabled ? enabledTextColor : InkPaper.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(
                    RoundedRectangle(
                        cornerRadius: AppSkinLayout.active.siteManager.isInk ? 10 : 8,
                        style: .continuous
                    )
                    .fill(enabled ? Color.skin(.siteBatchNeutral) : Color.skin(.tertiaryFill))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var emptySourceState: some View {
        AppPageStateView(
            kind: .empty,
            title: viewModel.sources.isEmpty ? "还没有站点" : "没有匹配的站点",
            message: viewModel.sources.isEmpty
                ? "请从本地文件或 URL 导入站点，导入后会显示在这里。"
                : "请调整搜索条件或启用状态筛选。",
            systemImage: "books.vertical",
            actionTitle: viewModel.sources.isEmpty ? "导入站点" : nil,
            action: viewModel.sources.isEmpty ? { isImportMenuPresented = true } : nil
        )
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    private func toggleToTop(for source: SourceSummary) {
        if pinnedTopIDs.contains(source.id) {
            pinnedTopIDs.remove(source.id)
            showToast("已取消置顶")
        } else {
            pinnedTopIDs.insert(source.id)
            showToast("已置顶站点")
        }
        UserDefaults.standard.set(Array(pinnedTopIDs), forKey: "site_manager_pinned_top_ids")
    }

    private func exitEditingMode() {
        withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
            isEditingList = false
            selectedSourceIDs.removeAll()
        }
    }

    private func visibleSelectedSources(in filtered: SiteManagerSourceCollection) -> [SourceSummary] {
        filtered.filter { selectedSourceIDs.contains($0.id) }
    }

    private var currentAvailabilityTargets: [SourceSummary] {
        isEditingList ? selectedRealSources : filteredSources
    }

    private func setEnabledForCurrentTargets(_ enabled: Bool) {
        let targets = currentAvailabilityTargets.filter { $0.isEnabled != enabled }
        guard !targets.isEmpty else {
            showToast(isEditingList ? "请先选中可操作的书源" : "当前筛选下没有可操作的书源")
            return
        }
        Task {
            await viewModel.setSourcesEnabled(targets, enabled: enabled)
            showToast(enabled ? "已启用 \(targets.count) 个书源" : "已禁用 \(targets.count) 个书源")
        }
    }

    private func invertEnabledForTargets() {
        let targets = currentAvailabilityTargets
        guard !targets.isEmpty else {
            showToast(isEditingList ? "请先选中书源" : "当前没有可操作的书源")
            return
        }
        let toEnable = targets.filter { !$0.isEnabled }
        let toDisable = targets.filter(\.isEnabled)
        Task {
            if !toEnable.isEmpty {
                await viewModel.setSourcesEnabled(toEnable, enabled: true)
            }
            if !toDisable.isEmpty {
                await viewModel.setSourcesEnabled(toDisable, enabled: false)
            }
            showToast("已反转 \(targets.count) 个书源的可用性")
        }
    }

    private func toggleSelection(for source: SourceSummary) {
        toggleSelection(for: source.id)
    }

    private func toggleSelection(for id: String) {
        withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
            if selectedSourceIDs.contains(id) {
                selectedSourceIDs.remove(id)
            } else {
                selectedSourceIDs.insert(id)
            }
        }
    }

    private var selectedRealSources: [SourceSummary] {
        visibleSelectedSources(in: listSnapshot.filteredSources)
    }

    private var currentExportTargets: [SourceSummary] {
        isEditingList ? selectedRealSources : filteredSources
    }

    /// Single bottom container for check UI. Exactly one card renders from
    /// the coordinator display state: parallel progress/toast/resume props
    /// only feed content, never compete.
    @ViewBuilder
    private var checkDisplayCard: some View {
        switch viewModel.checkDisplay {
        case .idle:
            EmptyView()
        case .running, .paused, .cancelling:
            if let checkProgress = viewModel.sourceCheckProgress {
                VStack(spacing: AppSpacing.small) {
                    Spacer()
                    SiteCheckProgressBanner(progress: checkProgress)
                        .padding(.horizontal, 14)
                        .allowsHitTesting(false)
                    HStack(spacing: AppSpacing.small) {
                        if viewModel.isCheckPaused {
                            Button("继续") { viewModel.resumeCheck() }
                                .buttonStyle(SiteCheckControlButtonStyle())
                            Button("取消", role: .cancel) { viewModel.cancelCheck() }
                                .buttonStyle(SiteCheckControlButtonStyle())
                        } else if !checkProgress.isFinished {
                            Button("暂停") { viewModel.pauseCheck() }
                                .buttonStyle(SiteCheckControlButtonStyle())
                            Button("取消", role: .cancel) { viewModel.cancelCheck() }
                                .buttonStyle(SiteCheckControlButtonStyle())
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 28)
                }
            }
        case .completed(_, let passed, let failed, let timeout, let skipped, let cancelled, let disabled):
            let total = passed + failed + timeout + skipped + cancelled
            checkResultCard(
                title: checkCompletionTitle(
                    total: total, passed: passed, failed: failed,
                    timeout: timeout, skipped: skipped, cancelled: cancelled,
                    disabled: disabled
                ),
                primaryTitle: nil,
                primaryAction: nil,
                dismissTitle: "关闭"
            )
        case .cancelled(_, let done, let total):
            checkResultCard(
                title: "已取消检测（\(done)/\(total)）",
                primaryTitle: "继续剩余",
                primaryAction: {
                    Task { await viewModel.resumePendingCheck() }
                },
                dismissTitle: "关闭"
            )
        case .resumable(_, let remaining):
            checkResultCard(
                title: viewModel.resumableCheckLine ?? "上次检测未完成（剩余 \(remaining) 个）",
                primaryTitle: "继续",
                primaryAction: {
                    Task { await viewModel.resumePendingCheck() }
                },
                dismissTitle: "关闭"
            )
        }
    }

    private func checkCompletionTitle(
        total: Int, passed: Int, failed: Int,
        timeout: Int, skipped: Int, cancelled: Int, disabled: Int
    ) -> String {
        var segments = ["检测完成 \(total) 个", "通过 \(passed)", "失败 \(failed)"]
        if timeout > 0 {
            segments.append("超时 \(timeout)")
        }
        if skipped > 0 {
            segments.append("跳过 \(skipped)")
        }
        if cancelled > 0 {
            segments.append("取消 \(cancelled)")
        }
        var text = segments.joined(separator: "，")
        if disabled > 0 {
            text += "，已自动禁用 \(disabled) 个"
        }
        return text
    }

    private func checkResultCard(
        title: String,
        primaryTitle: String?,
        primaryAction: (() -> Void)?,
        dismissTitle: String
    ) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 6) {
                Text(title)
                    .appFont(size: 12, weight: .semibold)
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
                Spacer(minLength: 8)
                if let primaryTitle, let primaryAction {
                    Button(primaryTitle, action: primaryAction)
                        .appFont(size: 12, weight: .semibold)
                        .foregroundStyle(Color.teal)
                }
                Button(dismissTitle) { viewModel.dismissCheckDisplay() }
                    .appFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(AppPalette.hairline, lineWidth: 0.5)
            }
            .appFloatingShadow()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 28)
    }

    private var currentCheckTargets: [SourceSummary] {
        // Explicit selection (editing) and the disabled tab always run as
        // shown, so banned sources can be re-verified on purpose. Everywhere
        // else already-disabled sources are skipped: re-checking them each
        // batch wastes the budget the auto-disable just saved.
        if isEditingList {
            return selectedRealSources
        }
        if filterState == .disabled {
            return filteredSources
        }
        return filteredSources.filter(\.isEnabled)
    }

    private func selectAllFilteredSources() {
        let visibleIDs = filteredSources.map(\.id)
        guard !visibleIDs.isEmpty else {
            showToast("当前筛选下没有可选择书源")
            return
        }
        withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
            selectedSourceIDs.formUnion(visibleIDs)
        }
    }

    private func clearSelectedSources() {
        let visibleIDs = Set(filteredSources.map(\.id))
        guard !visibleIDs.isEmpty else { return }
        withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
            selectedSourceIDs.subtract(visibleIDs)
        }
    }

    private func invertFilteredSourceSelection() {
        let visibleIDs = Set(filteredSources.map(\.id))
        guard !visibleIDs.isEmpty else {
            showToast("当前筛选下没有可反选书源")
            return
        }

        withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
            let selectedVisibleIDs = selectedSourceIDs.intersection(visibleIDs)
            selectedSourceIDs.subtract(visibleIDs)
            selectedSourceIDs.formUnion(visibleIDs.subtracting(selectedVisibleIDs))
        }
    }

    private func exportActionTargets() {
        exportSources(currentExportTargets)
    }

    private func exportSources(_ sources: [SourceSummary]) {
        guard !sources.isEmpty else {
            showToast(isEditingList ? "请先长按并选中书源" : "没有可导出的书源")
            return
        }

        if sources.contains(where: { $0.format == .xiangse }) {
            xiangseExportCandidates = sources
        } else {
            startExport(sources, xiangseFormat: .xbs)
        }
    }

    private var xiangseExportTitle: String { "导出香色书源" }

    private var xiangseExportMessage: String {
        let sources = xiangseExportCandidates ?? []
        let xiangse = sources.filter { $0.format == .xiangse }.count
        let legado = sources.count - xiangse
        return legado > 0
            ? "选中了香色书源 \(xiangse) 个、阅读书源 \(legado) 个，会分别导出两个文件（阅读书源为 JSON）。"
            : "选中了香色书源 \(xiangse) 个。"
    }

    /// 每种书源一个文件，逐个弹出保存。
    private func startExport(_ sources: [SourceSummary], xiangseFormat: SourceExportBuilder.XiangseFormat) {
        Task {
            do {
                let loaded = try await viewModel.loadSourcesForAction(sources)
                exportQueue = try SourceExportBuilder.files(for: loaded, xiangseFormat: xiangseFormat)
                presentNextExport()
            } catch {
                exportQueue.removeAll()
                showToast("导出失败：\(error.localizedDescription)")
            }
        }
    }

    private func presentNextExport() {
        guard !exportQueue.isEmpty else { return }
        exportDocument = SourceExportDocument(file: exportQueue.removeFirst())
        isSourceExporterPresented = true
    }

    private func checkActionTargets() {
        let targets = currentCheckTargets
        guard !targets.isEmpty else {
            showToast(isEditingList ? "请先选中书源" : "当前筛选下没有可检测书源")
            return
        }

        showToast("开始检测 \(targets.count) 个书源")
        Task {
            await viewModel.checkSources(targets, autoDisableInvalid: false)
        }
    }

    private func requestDeleteSelectedSources() {
        guard isEditingList else {
            showToast("请先长按并选中书源")
            return
        }
        let targets = selectedRealSources
        guard !targets.isEmpty else {
            showToast("请先选中书源")
            return
        }
        requestDelete(sources: targets, title: "删除被选中书源")
    }

    private func requestDeleteDisabledSources() {
        let targets = filteredSources.filter { !$0.isEnabled }
        guard !targets.isEmpty else {
            showToast("当前筛选下没有禁用书源")
            return
        }
        requestDelete(sources: targets, title: "删除被禁用书源")
    }

    private func requestDelete(sources: [SourceSummary], title: String) {
        guard !sources.isEmpty else { return }
        let preview = sources.prefix(3).map(\.name).joined(separator: "、")
        let suffix = sources.count > 3 ? "等" : ""
        deleteConfirmation = SiteDeleteConfirmation(
            title: title,
            message: "将删除 \(sources.count) 个书源：\(preview)\(suffix)。此操作不可撤销。",
            sourceIDs: Set(sources.map(\.id))
        )
    }

    private func performDelete(ids: Set<String>) {
        let targets = viewModel.sources.filter { ids.contains($0.id) }
        guard !targets.isEmpty else {
            showToast("书源已不存在")
            return
        }

        Task {
            await viewModel.deleteSources(targets)
            let removedIDs = ids.subtracting(Set(viewModel.sources.map(\.id)))
            pinnedTopIDs.subtract(removedIDs)
            UserDefaults.standard.set(Array(pinnedTopIDs), forKey: "site_manager_pinned_top_ids")
            selectedSourceIDs.subtract(removedIDs)
            if selectedSourceIDs.isEmpty {
                withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
                    isEditingList = false
                }
            }
            showToast(viewModel.notice?.message ?? "删除完成")
        }
    }

    private func showToast(_ message: String) {
        if let currentNotice = viewModel.notice, currentNotice.message == message {
            suppressedNoticeID = currentNotice.id
        }
        toastTask?.cancel()
        withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
            toastMessage = message
        }

        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(AppMotion.overlay(reduceMotion: reduceMotion)) {
                    toastMessage = nil
                }
            }
        }
    }

    /// 仅探测剪贴板中是否包含 URL，不读取剪贴板正文，在 iOS 16+ 上不会触发系统粘贴权限弹窗。
    private func probeClipboardForURL() {
        #if canImport(UIKit)
        UIPasteboard.general.detectPatterns(for: [.probableWebURL]) { result in
            DispatchQueue.main.async {
                if case .success(let patterns) = result, patterns.contains(.probableWebURL) {
                    hasClipboardURLHint = true
                } else {
                    hasClipboardURLHint = false
                }
            }
        }
        #endif
    }

    private func importFromClipboard() {
        #if canImport(UIKit)
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            showToast("剪贴板为空")
            return
        }
        guard SourceImportLinkParser.parse(raw) != nil else {
            showToast("剪贴板未检测到有效的书源链接或 JSON")
            return
        }
        dismissedClipboardBanner = true
        Task {
            showToast("正在解析剪贴板书源…")
            guard let parsed = await viewModel.importFromURL(raw) else { return }
            if parsed {
                presentImportPreviewAfterModalDismissal()
                showToast("已解析，请确认导入")
            } else {
                showToast(viewModel.notice?.message ?? "剪贴板书源导入失败")
            }
        }
        #else
        showToast("当前平台不支持剪贴板导入")
        #endif
    }
}

private struct SiteDeleteConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let sourceIDs: Set<String>
}

private struct SourceExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, SourceExportBuilder.xbsType] }

    let data: Data
    let suggestedFilename: String
    let contentType: UTType

    init(file: SourceExportFile) {
        data = file.data
        suggestedFilename = file.filename
        contentType = file.contentType
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        suggestedFilename = configuration.file.filename ?? "book-sources.json"
        contentType = .json
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
