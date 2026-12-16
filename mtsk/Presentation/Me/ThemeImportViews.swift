import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 一次导入：要么读出了可安装的候选，要么是读取 / 校验失败。
struct ThemeImportRequest: Identifiable, @unchecked Sendable {
    let id = UUID()
    let fileName: String
    let result: Result<ThemePackage.Candidate, ThemePackage.ReadError>

    /// 同步读取并校验；可以在后台线程调用（`AppSkinStore.readImport` 就是这样用的）。
    static func read(_ url: URL) -> ThemeImportRequest {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        let result: Result<ThemePackage.Candidate, ThemePackage.ReadError>
        do {
            result = .success(try ThemePackage.read(from: url))
        } catch let error as ThemePackage.ReadError {
            result = .failure(error)
        } catch {
            result = .failure(.unreadable)
        }
        return ThemeImportRequest(fileName: url.lastPathComponent, result: result)
    }
}

// MARK: - 主题色卡

extension AppTheme {
    /// 色卡用的几种颜色。都是动态色：放在 `.environment(\.colorScheme, …)` 里就得到对应模式的样子。
    var swatchCanvas: Color { palette[.pageCanvas] }
    var swatchSurface: Color { layout.shelfList.isInk ? palette[.cardSurface] : palette[.pageCanvas] }
    var swatchText: Color { palette[.primaryText] }
    var swatchSecondaryText: Color { palette[.secondaryText] }
    /// 主按钮的颜色：纸墨按钮用 `inkAccent`，经典按钮用 token 里的阅读器强调色。
    var swatchAccent: Color { layout.button.isInk ? palette[.inkAccent] : tokens.readerAccent.color }
    var swatchSeparator: Color { palette[.separator] }
}

/// 列表行里的小色卡：画布 + 一张卡片（两行字）+ 强调色圆点。
struct ThemeSwatchView: View {
    let theme: AppTheme
    var size = CGSize(width: 46, height: 34)

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(theme.swatchCanvas)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(theme.swatchText).frame(width: size.width * 0.42, height: 3)
                    Capsule().fill(theme.swatchSecondaryText).frame(width: size.width * 0.3, height: 3)
                }
                .padding(6)
                .frame(width: size.width - 8, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(theme.swatchSurface))
                .padding(4)
            }
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(theme.swatchAccent).frame(width: 9, height: 9).padding(5)
            }
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}

/// 确认页顶部的大预览：同一个主题的浅色 / 深色两张小屏。
private struct ThemePreviewPair: View {
    let theme: AppTheme
    let radius: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            screen(.light, caption: "浅色")
            screen(.dark, caption: "深色")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("主题预览，浅色和深色")
    }

    private func screen(_ scheme: ColorScheme, caption: String) -> some View {
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Capsule().fill(theme.swatchText.opacity(0.85)).frame(width: 22, height: 4)
                    Spacer()
                    Capsule().fill(theme.swatchSecondaryText.opacity(0.5)).frame(width: 34, height: 12)
                }
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 0.42),
                                                          Color(red: 0.29, green: 0.2, blue: 0.25)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: 17, height: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(theme.swatchText).frame(width: index == 1 ? 46 : 58, height: 4)
                            Capsule().fill(theme.swatchSecondaryText).frame(width: 40, height: 3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: min(radius, 12), style: .continuous)
                        .fill(theme.swatchSurface))
                }
                Capsule().fill(theme.swatchAccent).frame(height: 16)
                    .overlay(Capsule().fill(Color.white.opacity(0.85)).frame(width: 26, height: 3))
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.swatchCanvas))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .environment(\.colorScheme, scheme)
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 导入确认页

/// 导入前的确认页：上方是浅色 / 深色预览，底部固定主按钮；校验失败时列出全部问题，可一键复制给 AI 修改。
struct ThemeImportPreviewView: View {
    @ObservedObject var store: AppSkinStore
    let request: ThemeImportRequest
    @Environment(\.dismiss) private var dismiss
    @State private var installError: String?
    @State private var didCopy = false
    @State private var didInstall = false
    @State private var isInstalling = false
    @State private var installTask: Task<Void, Never>?
    @State private var paywallFeature: PremiumFeature?
    /// 被付费拦下的「安装并启用」：解锁后直接再装一次。
    @State private var blockedInstall: (candidate: ThemePackage.Candidate, activate: Bool)?

    var body: some View {
        NavigationView {
            Group {
                switch request.result {
                case let .success(candidate):
                    candidateView(candidate)
                case let .failure(error):
                    failureView(error)
                }
            }
            .disabled(isInstalling)
            .overlay {
                if isInstalling { ProgressView("正在确认购买权益…") }
            }
            .navigationTitle("导入主题")
            .navigationBarTitleDisplayMode(.inline)
            .alert("安装失败", isPresented: Binding(get: { installError != nil }, set: { if !$0 { installError = nil } })) {
                Button("好", role: .cancel) { installError = nil }
            } message: {
                Text(installError ?? "")
            }
            .premiumPaywallSheet(feature: $paywallFeature) { _ in
                guard let blocked = blockedInstall else { return }
                blockedInstall = nil
                install(blocked.candidate, activate: blocked.activate)
            }
        }
        .navigationViewStyle(.stack)
        .accessibilityIdentifier("theme.import.preview")
        .onDisappear {
            installTask?.cancel()
            if !didInstall { store.noteImportDismissedWithoutInstall(request) }
        }
    }

    // MARK: 成功

    private func candidateView(_ candidate: ThemePackage.Candidate) -> some View {
        let summary = candidate.summary
        let replacing = store.isInstalled(id: summary.id)
        return List {
            Section {
                ThemePreviewPair(theme: candidate.theme, radius: candidate.theme.tokens.largeRadius)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                VStack(spacing: 6) {
                    Text(summary.name).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    if let text = summary.summary, !text.isEmpty {
                        Text(text).font(.footnote).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            Section {
                infoRow("基于", summary.base.title)
                if let version = summary.version { infoRow("版本", version) }
                if let author = summary.author { infoRow("作者", author) }
                infoRow("ID", summary.id, monospaced: true)
            } footer: {
                if replacing {
                    Label("已安装同 ID 的主题，安装会替换它。", systemImage: "arrow.triangle.2.circlepath")
                }
            }

            if !candidate.ignoredFiles.isEmpty {
                Section {
                    ForEach(candidate.ignoredFiles, id: \.self) {
                        Text($0).font(.footnote.monospaced()).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("不会使用的文件")
                } footer: {
                    Text("当前版本的主题只读取 theme.json，其余文件不会被安装。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    install(candidate, activate: true)
                } label: {
                    Text(replacing ? "替换并使用" : "安装并使用")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("theme.import.installAndApply")

                Button(replacing ? "仅替换，暂不使用" : "仅安装，暂不使用") {
                    install(candidate, activate: false)
                }
                .font(.subheadline)
                .accessibilityIdentifier("theme.import.install")
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(.bar)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
        }
    }

    private func infoRow(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .body.monospaced() : .body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    // MARK: 失败

    private func failureView(_ error: ThemePackage.ReadError) -> some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40, weight: .regular))
                        .symbolRenderingMode(.multicolor)
                        .accessibilityHidden(true)
                    Text("无法导入").font(.title3.weight(.semibold))
                    Text(error.issues.isEmpty
                         ? (error.errorDescription ?? "这个文件不是可用的主题。")
                         : "「\(request.fileName)」的 theme.json 有 \(error.issues.count) 处问题，主题没有安装。")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            if !error.issues.isEmpty {
                Section {
                    ForEach(Array(error.issues.enumerated()), id: \.offset) { _, issue in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(issue.path).font(.subheadline.monospaced())
                            Text(issue.message).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .textSelection(.enabled)
                    }
                } header: {
                    Text("问题")
                } footer: {
                    Text("主题是用 AI 生成的？复制问题清单发回给 AI，让它逐条修改 theme.json 后再导入。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) {
            if !error.issues.isEmpty {
                Button {
                    UIPasteboard.general.string = "导入主题时 theme.json 校验失败，请逐条修改：\n"
                        + error.issues.map { "- \($0.description)" }.joined(separator: "\n")
                    AppHaptics.success()
                    withAnimation(.easeOut(duration: 0.2)) { didCopy = true }
                } label: {
                    Label(didCopy ? "已复制" : "复制问题清单", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.bar)
                .accessibilityIdentifier("theme.import.copyIssues")
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { dismiss() }
            }
        }
        .onAppear { AppHaptics.warning() }
    }

    private func install(_ candidate: ThemePackage.Candidate, activate: Bool) {
        guard !isInstalling else { return }
        isInstalling = true
        installTask = Task {
            defer { isInstalling = false }
            do {
                try await store.installResolved(candidate, activate: activate)
                didInstall = true
                AppHaptics.success()
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                if let feature = error.premiumRequiredFeature {
                    blockedInstall = (candidate, activate)
                    paywallFeature = feature
                } else {
                    installError = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - 主题管理

/// 「界面主题」页：内置和导入的主题都在这里，带色卡；点一下切换，左滑删除导入的，右上角 ＋ 导入。
struct ThemeManagerView: View {
    @Environment(\.readerSystemColorScheme) private var readerSystemColorScheme
    @ObservedObject var store: AppSkinStore
    @State private var isSwitching = false
    @State private var switchTask: Task<Void, Never>?
    @State private var pendingDeletion: ThemeLibrary.Entry?
    @State private var brokenDetail: ThemeLibrary.Entry?
    @State private var errorMessage: String?
    @State private var showsImporter = false
    @State private var paywallFeature: PremiumFeature?
    /// 被付费拦下的主题：在付费页解锁后直接切过去。
    @State private var blockedThemeID: String?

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
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(AppTheme.builtins, id: \.id) { theme in
                    themeRow(theme: theme, subtitle: Self.builtinSubtitle(theme))
                }
            } header: {
                Text("内置")
            }

            Section {
                ForEach(store.installed) { entry in
                    if entry.isUsable, let theme = store.installedTheme(id: entry.id) {
                        themeRow(theme: theme, subtitle: subtitle(entry))
                            .swipeActions { deleteButton(entry) }
                            .contextMenu { deleteButton(entry) }
                    } else {
                        brokenRow(entry)
                            .swipeActions { deleteButton(entry) }
                            .contextMenu { deleteButton(entry) }
                    }
                }
            } header: {
                Text("已导入")
            } footer: {
                Text(store.installed.isEmpty
                     ? "点右上角 ＋ 导入 .mtsktheme 主题包或 theme.json 文件。主题可以用 AI 按规则生成。"
                     : "左滑可删除。点右上角 ＋ 导入更多主题。")
            }
        }
        .listStyle(.insetGrouped)
        .disabled(isSwitching)
        .overlay {
            if isSwitching { ProgressView("正在确认购买权益…") }
        }
        .navigationTitle("界面主题")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if store.isReadingImport {
                    ProgressView()
                } else {
                    Button { showsImporter = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("导入主题")
                        .accessibilityIdentifier("theme.manager.import")
                }
            }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.mtskTheme, .zip, .json]) { result in
            guard case let .success(url) = result else { return }
            store.beginImport(from: url)
        }
        .task { await store.reloadInstalledInBackground() }
        .onDisappear { switchTask?.cancel() }
        .premiumPaywallSheet(feature: $paywallFeature) { _ in
            guard let themeID = blockedThemeID else { return }
            blockedThemeID = nil
            switchTheme(to: themeID)
        }
        .confirmationDialog(
            "删除主题「\(pendingDeletion?.title ?? "")」？",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                guard let entry = pendingDeletion else { return }
                pendingDeletion = nil
                do { try store.remove(id: entry.id) } catch { errorMessage = error.localizedDescription }
            }
        } message: {
            if pendingDeletion?.id == store.theme.id {
                Text("这是正在使用的主题，删除后会切回\(store.theme.base.title)。")
            }
        }
        .alert("「\(brokenDetail?.title ?? "")」无法使用", isPresented: Binding(
            get: { brokenDetail != nil }, set: { if !$0 { brokenDetail = nil } }
        )) {
            Button("好", role: .cancel) { brokenDetail = nil }
        } message: {
            Text((brokenDetail?.issues ?? []).prefix(6).map(\.description).joined(separator: "\n"))
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func themeRow(theme: AppTheme, subtitle: String) -> some View {
        let isCurrent = theme.id == store.theme.id
        return Button {
            guard !isCurrent else { return }
            AppHaptics.selection()
            switchTheme(to: theme.id)
        } label: {
            HStack(spacing: 12) {
                ThemeSwatchView(theme: theme)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(theme.title).foregroundStyle(.primary)
                        if theme.requiredFeature != nil {
                            Text("Pro").font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.skin(.appTint))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(Capsule().stroke(Color.skin(.appTint).opacity(0.5), lineWidth: 0.5))
                                .accessibilityLabel("需要 Pro")
                        }
                    }
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if isCurrent {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("theme.row.\(theme.id)")
    }

    static func builtinSubtitle(_ theme: AppTheme) -> String {
        switch theme.id {
        case AppTheme.classic.id: return "香色风格"
        case AppTheme.dengxiaID: return "书房 · 杂志式发现 · 灯下夜读"
        default: return "纸墨"
        }
    }

    private func brokenRow(_ entry: ThemeLibrary.Entry) -> some View {
        Button {
            brokenDetail = entry
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(width: 46, height: 34)
                    .overlay(Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).foregroundStyle(.secondary)
                    Text("无法使用，点按查看原因").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func deleteButton(_ entry: ThemeLibrary.Entry) -> some View {
        Button(role: .destructive) { pendingDeletion = entry } label: { Label("删除", systemImage: "trash") }
    }

    private func subtitle(_ entry: ThemeLibrary.Entry) -> String {
        guard let summary = entry.summary else { return "" }
        return [summary.author, summary.version.map { "v\($0)" }, "基于\(summary.base.title)"]
            .compactMap { $0 }.joined(separator: " · ")
    }

}
