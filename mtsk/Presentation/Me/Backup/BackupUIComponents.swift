//
//  BackupUIComponents.swift
//  mtsk
//
//  备份与同步页面共用的主题自适应 UI 组件与系统文件选择器封装。
//  严格使用 AppSkinPalette / XiangseStyle 取色，不写死固定 RGB，不按主题名称分支。
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 备份与同步一级页统一图标徽标：28×28 pt，圆角 7 pt，共用当前主题强调色。
struct BackupHubIconBadge: View {
    let systemImage: String
    var size: CGFloat = 28
    var cornerRadius: CGFloat = 7

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.54, weight: .medium))
            .foregroundStyle(XiangseStyle.accent)
            .frame(width: size, height: size)
            .background(
                XiangseStyle.accent.opacity(0.12),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// 备份与同步一级页统一导航/动作行。
struct BackupHubNavigationRow: View {
    let systemImage: String
    let title: String
    var subtitle: String? = nil
    var showsProBadge: Bool = false
    var showsDisclosureIndicator: Bool = true
    var subtitleIsWarning: Bool = false

    private var hasSubtitle: Bool {
        guard let subtitle else { return false }
        return !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: AppSpacing.compact) {
            BackupHubIconBadge(systemImage: systemImage)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(Color.skin(.primaryText))
                        .fixedSize(horizontal: false, vertical: true)
                    if showsProBadge {
                        PremiumFeatureBadge()
                    }
                }
                if let subtitle, hasSubtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(subtitleIsWarning ? AppPalette.warning : Color.skin(.secondaryText))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: AppSpacing.small)

            if showsDisclosureIndicator {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.skin(.tertiaryText))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, hasSubtitle ? 2 : 0)
        .contentShape(Rectangle())
    }
}

/// 导出/恢复选择页顶部的固定统计与全选工具栏。
struct BackupSelectionUtilityBar: View {
    let selectedCount: Int
    let totalCount: Int
    let isDisabled: Bool
    let onToggleAll: () -> Void

    private var allSelected: Bool {
        totalCount > 0 && selectedCount == totalCount
    }

    var body: some View {
        HStack(spacing: AppSpacing.compact) {
            Text(String(localized: "已选 \(selectedCount) / \(totalCount) 项"))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.skin(.secondaryText))
                .accessibilityIdentifier("backup.selection.count")

            Spacer(minLength: AppSpacing.small)

            Button {
                onToggleAll()
            } label: {
                Text(allSelected ? String(localized: "取消全选") : String(localized: "全选"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(totalCount == 0 || isDisabled ? Color.skin(.tertiaryText) : XiangseStyle.accent)
                    .frame(minHeight: AppControlMetrics.minimumTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(totalCount == 0 || isDisabled)
            .accessibilityIdentifier("backup.selection.toggleAll")
        }
        .padding(.horizontal, AppSpacing.standard)
        .background(Color.skin(.groupedCanvas))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.skin(.separator))
                .frame(height: 0.5)
        }
    }
}

/// 导出/恢复选择页底部的固定摘要栏。
struct BackupSelectionBottomBar: View {
    let text: String

    var body: some View {
        HStack {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.skin(.secondaryText))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.standard)
        .padding(.vertical, 10)
        .frame(minHeight: 40)
        .background(Color.skin(.groupedCanvas))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.skin(.separator))
                .frame(height: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("backup.selection.footer")
    }
}

/// 导航栏右侧的主操作按钮：交由系统工具栏渲染材质与胶囊形状，避免在 iOS 26 玻璃栏中嵌套橙色背景遮罩。
struct BackupPrimaryBarButton: View {
    let title: String
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
        }
        .disabled(isDisabled)
    }
}

/// 导出/保存临时文件用的系统文档选择器，避免将大文件（字体、本地书原件）整份读入内存。
struct BackupDocumentExporter: UIViewControllerRepresentable {
    let url: URL
    let onCompletion: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCompletion: onCompletion)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onCompletion: (Bool) -> Void
        private var didReport = false

        init(onCompletion: @escaping (Bool) -> Void) {
            self.onCompletion = onCompletion
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !didReport else { return }
            didReport = true
            onCompletion(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !didReport else { return }
            didReport = true
            onCompletion(false)
        }
    }
}

/// 导入备份用的系统文档选择器：放开 `.item`，由解析器按真实内容校验，
/// 避免部分 iOS 版本将自定义扩展名（`.mtskarchive` / `.mtskbackup` / `.mtskconfig`）置灰。
struct BackupDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        private let onCancel: () -> Void
        private var didFinish = false

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !didFinish else { return }
            didFinish = true
            if let url = urls.first {
                onPick(url)
            } else {
                onCancel()
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !didFinish else { return }
            didFinish = true
            onCancel()
        }
    }
}

/// 导出与恢复选择弹窗共用的单条开关行。
struct BackupSelectableItemRow: View {
    let descriptor: LocalBackupItemDescriptor
    @Binding var selectedItems: Set<LocalBackupItemID>
    let isDisabled: Bool
    let accessibilityPrefix: String

    var body: some View {
        let isOn = Binding<Bool>(
            get: { descriptor.isSelectable && selectedItems.contains(descriptor.id) },
            set: { newValue in
                guard descriptor.isSelectable else { return }
                if newValue {
                    selectedItems.insert(descriptor.id)
                } else {
                    selectedItems.remove(descriptor.id)
                }
            }
        )

        Toggle(isOn: isOn) {
            HStack(spacing: AppSpacing.small) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.id.title)
                        .font(.body)
                        .foregroundStyle(descriptor.isSelectable ? Color.skin(.primaryText) : Color.skin(.tertiaryText))
                    Text(descriptor.effectiveDetail)
                        .font(.caption)
                        .foregroundStyle(Color.skin(.secondaryText))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if let countText = descriptor.countText {
                    Text(countText)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Color.skin(.secondaryText))
                }
            }
            .padding(.vertical, 2)
        }
        .disabled(!descriptor.isSelectable || isDisabled)
        .accessibilityIdentifier("\(accessibilityPrefix).\(descriptor.id.rawValue)")
    }
}

enum BackupSelectionHelper {
    static func toggleSelectAll(
        selected: inout Set<LocalBackupItemID>,
        available: Set<LocalBackupItemID>
    ) {
        guard !available.isEmpty else { return }
        if selected.intersection(available).count == available.count {
            selected.removeAll()
        } else {
            selected = available
        }
    }
}

extension DependencyContainer {
    @MainActor
    func makeLocalBackupCoordinator(localLibrary: LocalBookLibrary?) -> LocalBackupCoordinator {
        LocalBackupCoordinator(
            sourceRepository: sourceRepository,
            progressRepository: progressRepository,
            bookDataStore: backupBookDataStore,
            fetchSearchHistoryUseCase: fetchSearchHistoryUseCase,
            saveSearchHistoryUseCase: saveSearchHistoryUseCase,
            localLibrary: localLibrary,
            userDefaults: .standard,
            appearanceLibrary: .shared,
            premiumGate: premiumGate,
            appLogger: logger
        )
    }
}
