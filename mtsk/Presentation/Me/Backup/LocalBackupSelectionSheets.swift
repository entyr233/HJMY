//
//  LocalBackupSelectionSheets.swift
//  mtsk
//
//  「导出备份 → 备份内容」与「从文件恢复 → 恢复内容 → 确认恢复」两张共享原生 Sheet。
//  - 每一项均为原生 Toggle，支持任意组合、一键全选与取消全选；
//  - 顶部固定统计与全选栏，底部固定大小/影响摘要栏；
//  - 严格使用 AppSkinPalette / XiangseStyle 取色，适配经典、纸墨、灯下、夜阑与导入主题。
//

import SwiftUI

// MARK: - 导出选择弹窗

struct LocalBackupExportSheet: View {
    let coordinator: LocalBackupCoordinator
    let onExportCompleted: (String) -> Void
    let onCancel: () -> Void

    @State private var inventory: LocalBackupExportInventory?
    @State private var selectedItems: Set<LocalBackupItemID> = []
    @State private var isLoading = true
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var paywallFeature: PremiumFeature?
    @State private var exportedFile: ExportedArchiveFile?
    @State private var pendingExportStagingDirectory: URL?

    private struct ExportedArchiveFile: Identifiable {
        let url: URL
        let stagingDirectory: URL
        var id: String { url.path }
    }

    private var selectableIDs: Set<LocalBackupItemID> {
        inventory?.selectableIDs ?? []
    }

    private var effectiveSelectedIDs: Set<LocalBackupItemID> {
        selectedItems.intersection(selectableIDs)
    }

    private var estimatedBytes: Int64 {
        guard let inventory else { return 0 }
        return effectiveSelectedIDs.reduce(Int64(0)) { sum, id in
            sum + inventory.descriptor(for: id).estimatedBytes
        }
    }

    private var footerText: String {
        if effectiveSelectedIDs.isEmpty {
            return String(localized: "请至少选择一项")
        }
        let exactItems = effectiveSelectedIDs.filter { inventory?.descriptor(for: $0).hasExactByteSize == true }
        let structuredCount = effectiveSelectedIDs.count - exactItems.count
        let includesOriginals = effectiveSelectedIDs.contains(.localBookOriginals)
        let originSuffix = includesOriginals
            ? String(localized: " · 包含本地书原件")
            : String(localized: " · 不含本地书原件")

        if exactItems.isEmpty {
            return String(localized: "已选 \(structuredCount) 项结构化数据\(originSuffix)（导出时生成实际大小）")
        }
        let sizeText = LocalBackupCoordinator.formatBytes(estimatedBytes)
        if structuredCount == 0 {
            let largeNote = estimatedBytes > 100 * 1024 * 1024
                ? String(localized: "（体积较大，导出需稍候）")
                : ""
            return String(localized: "文件大小约 \(sizeText)\(originSuffix)\(largeNote)")
        }
        let largeNote = estimatedBytes > 100 * 1024 * 1024
            ? String(localized: "（体积较大，导出需稍候）")
            : ""
        return String(localized: "已知文件约 \(sizeText)，另含 \(structuredCount) 项结构化数据\(originSuffix)\(largeNote)")
    }

    var body: some View {
        CompatibleNavigationRoot {
            VStack(spacing: 0) {
                BackupSelectionUtilityBar(
                    selectedCount: effectiveSelectedIDs.count,
                    totalCount: selectableIDs.count,
                    isDisabled: isLoading || isExporting,
                    onToggleAll: toggleSelectAll
                )

                if isLoading {
                    VStack(spacing: AppSpacing.compact) {
                        ProgressView()
                        Text("正在统计可备份内容…")
                            .font(.footnote)
                            .foregroundStyle(Color.skin(.secondaryText))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.skin(.groupedCanvas))
                } else {
                    List {
                        if let inventory, inventory.hasLoadFailures {
                            Section {
                                VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                                    Text("部分数据读取失败，对应项已暂时禁用：")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(AppPalette.warning)
                                    Text(inventory.failedReasons.joined(separator: "\n"))
                                        .font(.caption)
                                        .foregroundStyle(Color.skin(.secondaryText))
                                    Button("重新加载") {
                                        Task { await loadInventory() }
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(XiangseStyle.accent)
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        ForEach(LocalBackupGroup.allCases) { group in
                            Section {
                                ForEach(group.items) { itemID in
                                    if let descriptor = inventory?.descriptor(for: itemID) {
                                        BackupSelectableItemRow(
                                            descriptor: descriptor,
                                            selectedItems: $selectedItems,
                                            isDisabled: isExporting,
                                            accessibilityPrefix: "backup.export.item"
                                        )
                                    }
                                }
                            } header: {
                                Text(group.title)
                            }
                        }

                        Section {
                            Text("不含系统字体、密码、登录状态、Cookie 或购买权益。导出文件可能包含账号标识（如 WebDAV 用户名）与阅读记录，请妥善保管。")
                                .font(.footnote)
                                .foregroundStyle(Color.skin(.secondaryText))
                        }
                    }
                    .appReadableListWidth()
                    .inkScrollBackground()
                }

                BackupSelectionBottomBar(text: footerText)
            }
            .tint(XiangseStyle.accent)
            .navigationTitle("备份内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        cleanupStagingDirectory(pendingExportStagingDirectory)
                        pendingExportStagingDirectory = nil
                        exportedFile = nil
                        onCancel()
                    }
                    .disabled(isExporting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    BackupPrimaryBarButton(
                        title: String(localized: "导出"),
                        isDisabled: isLoading || isExporting || effectiveSelectedIDs.isEmpty
                    ) {
                        Task { await startExport() }
                    }
                    .accessibilityIdentifier("backup.export.confirm")
                }
            }
            .task {
                await loadInventory()
            }
            .overlay {
                if isExporting {
                    ProgressView("正在生成备份文件…")
                        .padding(AppSpacing.standard)
                        .appBlurBackground(in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .sheet(item: $exportedFile, onDismiss: {
                cleanupStagingDirectory(pendingExportStagingDirectory)
                pendingExportStagingDirectory = nil
            }) { file in
                BackupDocumentExporter(url: file.url) { saved in
                    let count = effectiveSelectedIDs.count
                    let stagingToClean = file.stagingDirectory
                    exportedFile = nil
                    cleanupStagingDirectory(stagingToClean)
                    if pendingExportStagingDirectory == stagingToClean {
                        pendingExportStagingDirectory = nil
                    }
                    if saved {
                        onExportCompleted(String(localized: "备份已保存，共包含 \(count) 项内容。"))
                    }
                }
            }
            .premiumPaywallSheet(feature: $paywallFeature)
            .alert(
                "无法导出",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("知道了", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func toggleSelectAll() {
        BackupSelectionHelper.toggleSelectAll(selected: &selectedItems, available: selectableIDs)
    }

    private func loadInventory() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await coordinator.loadExportInventory()
            inventory = loaded
            selectedItems = LocalBackupItemID.defaultExportSelection.intersection(loaded.selectableIDs)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startExport() async {
        let items = effectiveSelectedIDs
        guard !items.isEmpty else { return }
        isExporting = true
        defer { isExporting = false }
        cleanupStagingDirectory(pendingExportStagingDirectory)
        pendingExportStagingDirectory = nil
        do {
            let archiveURL = try await coordinator.exportBackup(selectedItems: items)
            let stagingDir = archiveURL.deletingLastPathComponent()
            pendingExportStagingDirectory = stagingDir
            exportedFile = ExportedArchiveFile(url: archiveURL, stagingDirectory: stagingDir)
        } catch let required as PremiumRequiredError {
            paywallFeature = required.feature
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cleanupStagingDirectory(_ directory: URL?) {
        guard let directory, directory.lastPathComponent.hasPrefix("mtsk-export-") else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}

// MARK: - 恢复选择与确认弹窗

struct LocalBackupRestoreSheet: View {
    let coordinator: LocalBackupCoordinator
    let prepared: PreparedLocalBackupRestore
    let onRestoreCompleted: (LocalBackupRestoreReport) -> Void
    let onCancel: () -> Void

    @State private var selectedItems: Set<LocalBackupItemID>
    @State private var isReviewPresented = false
    @State private var isRestoring = false
    @State private var errorMessage: String?

    init(
        coordinator: LocalBackupCoordinator,
        prepared: PreparedLocalBackupRestore,
        onRestoreCompleted: @escaping (LocalBackupRestoreReport) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.prepared = prepared
        self.onRestoreCompleted = onRestoreCompleted
        self.onCancel = onCancel
        _selectedItems = State(initialValue: prepared.availableIDs)
    }

    private var availableIDs: Set<LocalBackupItemID> {
        prepared.availableIDs
    }

    private var effectiveSelectedIDs: Set<LocalBackupItemID> {
        selectedItems.intersection(availableIDs)
    }

    private var footerText: String {
        effectiveSelectedIDs.isEmpty
            ? String(localized: "请至少选择一项")
            : String(localized: "未选中的内容将保留本机现状")
    }

    var body: some View {
        CompatibleNavigationRoot {
            VStack(spacing: 0) {
                BackupSelectionUtilityBar(
                    selectedCount: effectiveSelectedIDs.count,
                    totalCount: availableIDs.count,
                    isDisabled: isRestoring,
                    onToggleAll: toggleSelectAll
                )

                List {
                    Section {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(prepared.fileName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.skin(.primaryText))
                            Text("\(prepared.sourceFormat.displayName) · \(prepared.exportedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(Color.skin(.secondaryText))
                            Text("仅显示这份文件中可恢复的内容。")
                                .font(.caption)
                                .foregroundStyle(Color.skin(.secondaryText))
                        }
                        .padding(.vertical, 2)
                    }

                    ForEach(LocalBackupGroup.allCases) { group in
                        let matching = group.items.compactMap { id in
                            prepared.descriptors.first(where: { $0.id == id })
                        }
                        if !matching.isEmpty {
                            Section {
                                ForEach(matching) { descriptor in
                                    BackupSelectableItemRow(
                                        descriptor: descriptor,
                                        selectedItems: $selectedItems,
                                        isDisabled: isRestoring,
                                        accessibilityPrefix: "backup.restore.item"
                                    )
                                }
                            } header: {
                                Text(group.title)
                            }
                        }
                    }

                    Section {
                        Text("不含系统字体、密码、登录状态或购买权益。")
                            .font(.footnote)
                            .foregroundStyle(Color.skin(.secondaryText))
                    }
                }
                .appReadableListWidth()
                .inkScrollBackground()

                BackupSelectionBottomBar(text: footerText)
            }
            .background(
                NavigationLink(
                    isActive: $isReviewPresented,
                    destination: {
                        LocalBackupRestoreReviewView(
                            preview: coordinator.makeImpactPreview(
                                for: prepared,
                                selectedItems: effectiveSelectedIDs
                            ),
                            isRestoring: isRestoring,
                            onConfirm: {
                                Task { await performRestore() }
                            }
                        )
                    },
                    label: { EmptyView() }
                )
                .hidden()
            )
            .tint(XiangseStyle.accent)
            .navigationTitle("恢复内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        prepared.cleanup()
                        onCancel()
                    }
                    .disabled(isRestoring)
                }
                ToolbarItem(placement: .confirmationAction) {
                    BackupPrimaryBarButton(
                        title: String(localized: "继续"),
                        isDisabled: isRestoring || effectiveSelectedIDs.isEmpty
                    ) {
                        isReviewPresented = true
                    }
                    .accessibilityIdentifier("backup.restore.continue")
                }
            }
            .overlay {
                if isRestoring {
                    ProgressView("正在恢复所选内容…")
                        .padding(AppSpacing.standard)
                        .appBlurBackground(in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .alert(
                "恢复失败",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("知道了", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .onChangeCompat(of: prepared.id) { _ in
            selectedItems = prepared.availableIDs
            isReviewPresented = false
        }
    }

    private func toggleSelectAll() {
        BackupSelectionHelper.toggleSelectAll(selected: &selectedItems, available: availableIDs)
    }

    private func performRestore() async {
        guard !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }
        do {
            let report = try await coordinator.executeRestore(
                prepared: prepared,
                selectedItems: effectiveSelectedIDs
            )
            prepared.cleanup()
            onRestoreCompleted(report)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct LocalBackupRestoreReviewView: View {
    let preview: LocalBackupRestoreImpactPreview
    let isRestoring: Bool
    let onConfirm: () -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(preview.selectedNames.joined(separator: "、"))
                        .font(.body)
                        .foregroundStyle(Color.skin(.primaryText))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("未选择的内容保持不变。")
                        .font(.footnote)
                        .foregroundStyle(Color.skin(.secondaryText))
                }
                .padding(.vertical, 2)
            } header: {
                Text("已选 \(preview.selectedNames.count) 项")
            }

            if !preview.impacts.isEmpty {
                Section {
                    ForEach(preview.impacts) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(item.isWarning ? AppPalette.warning : Color.skin(.primaryText))
                            Text(item.detail)
                                .font(.footnote)
                                .foregroundStyle(Color.skin(.secondaryText))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("恢复时的变化")
                } footer: {
                    Text("此处是预览，点击右上角「恢复」后才会写入本机数据。")
                }
            }
        }
        .appReadableListWidth()
        .inkScrollBackground()
        .tint(XiangseStyle.accent)
        .navigationTitle("确认恢复")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                BackupPrimaryBarButton(
                    title: String(localized: "恢复"),
                    isDisabled: isRestoring
                ) {
                    onConfirm()
                }
                .accessibilityIdentifier("backup.restore.confirm")
            }
        }
    }
}
