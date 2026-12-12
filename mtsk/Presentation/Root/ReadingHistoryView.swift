//
//  ReadingHistoryView.swift
//  mtsk
//
//  阅读足迹页面：按最近阅读时间分组展示读过的每一本书及看到的位置，
//  点击即可继续阅读，并支持按在架状态筛选、搜索、加入书架与安全清理未入书架足迹。
//

import SwiftUI

struct ReadingHistoryView: View {
    @StateObject var viewModel: ReadingHistoryViewModel
    let onOpenBook: (ReadingHistoryItem) -> Void
    let onOpenDetail: (ReadingHistoryItem) -> Void
    var onOpenStats: (() -> Void)? = nil
    var refreshRevision: Int = 0
    @State private var showsClearConfirmation = false
    @State private var hasAppearedOnce = false

    var body: some View {
        Group {
            if viewModel.isLoading && viewModel.items.isEmpty {
                VStack(spacing: AppSpacing.compact) {
                    ProgressView()
                    Text("正在整理阅读足迹…")
                        .appFont(size: 14)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.items.isEmpty {
                emptyState(
                    symbol: "clock.arrow.circlepath",
                    title: String(localized: "还没有阅读足迹"),
                    subtitle: String(localized: "开始阅读任意在线或本地书籍后，这里会记录你看过的每一本书和看到的章节进度。"),
                    actionTitle: onOpenStats != nil ? String(localized: "查看阅读统计") : nil,
                    actionSymbol: "chart.bar",
                    actionIdentifier: "readingHistory.statsButton",
                    action: onOpenStats
                )
            } else {
                List {
                    if let onOpenStats {
                        Section {
                            Button {
                                AppHaptics.light()
                                onOpenStats()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "chart.bar")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("阅读统计")
                                            .appFont(size: 15, weight: .medium)
                                            .foregroundStyle(.primary)
                                        Text("查看今日与本周阅读时长、连续天数和常读书籍")
                                            .appFont(size: 12)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(AppRowHighlightButtonStyle())
                            .accessibilityIdentifier("readingHistory.statsButton")
                        }
                    }

                    Section {
                        Picker("足迹筛选", selection: $viewModel.filter) {
                            ForEach(ReadingHistoryFilter.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("readingHistory.filter")
                    }

                    if viewModel.sections.isEmpty {
                        Section {
                            emptyState(
                                symbol: "magnifyingglass",
                                title: String(localized: "没有匹配的阅读足迹"),
                                subtitle: String(localized: "可以切换筛选条件，或更换关键词重新查找。")
                            )
                            .frame(minHeight: 240)
                            .listRowBackground(Color.clear)
                        }
                    } else {
                        ForEach(viewModel.sections) { section in
                            Section {
                                ForEach(section.items) { item in
                                    row(for: item)
                                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                            if item.canAddToBookshelf {
                                                Button {
                                                    Task { await viewModel.addToBookshelf(item) }
                                                } label: {
                                                    Label("加入书架", systemImage: "plus.circle")
                                                }
                                                .tint(.accentColor)
                                            }
                                            if !item.isLocal {
                                                Button {
                                                    onOpenDetail(item)
                                                } label: {
                                                    Label("详情", systemImage: "info.circle")
                                                }
                                                .tint(.secondary)
                                            }
                                        }
                                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                            if item.canDeleteFootprint {
                                                Button(role: .destructive) {
                                                    Task { await viewModel.removeFootprint(item) }
                                                } label: {
                                                    Label("删除足迹", systemImage: "trash")
                                                }
                                            }
                                        }
                                        .contextMenu {
                                            Button {
                                                onOpenBook(item)
                                            } label: {
                                                Label("继续阅读", systemImage: "book")
                                            }
                                            if !item.isLocal {
                                                Button {
                                                    onOpenDetail(item)
                                                } label: {
                                                    Label("查看书籍详情", systemImage: "info.circle")
                                                }
                                            }
                                            if item.canAddToBookshelf {
                                                Button {
                                                    Task { await viewModel.addToBookshelf(item) }
                                                } label: {
                                                    Label("加入书架", systemImage: "plus.circle")
                                                }
                                            }
                                            if item.canDeleteFootprint {
                                                Divider()
                                                Button(role: .destructive) {
                                                    Task { await viewModel.removeFootprint(item) }
                                                } label: {
                                                    Label("删除这条足迹", systemImage: "trash")
                                                }
                                            }
                                        }
                                }
                            } header: {
                                HStack {
                                    Text(section.title)
                                        .appFont(size: 13, weight: .semibold)
                                    Spacer()
                                    Text("\(section.items.count) 本")
                                        .appFont(size: 12)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .appReadableListWidth()
                .refreshable {
                    await viewModel.load()
                }
            }
        }
        .inkScrollBackground()
        .navigationTitle("阅读足迹")
        .navigationBarTitleDisplayMode(.inline)
        .hidesNavigationBarCompat(false)
        .searchable(text: $viewModel.searchQuery, prompt: Text("搜索书名、作者或看到的章节"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if viewModel.removableFootprintCount > 0 {
                    Button("清空足迹") {
                        showsClearConfirmation = true
                    }
                    .accessibilityIdentifier("readingHistory.clearButton")
                }
            }
        }
        .confirmationDialog(
            "清空未入书架的阅读足迹？",
            isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("清空 \(viewModel.removableFootprintCount) 条未入书架足迹", role: .destructive) {
                Task { await viewModel.clearRemovableFootprints() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除尚未加入书架的试读足迹，已在书架上的书籍与进度不受影响。")
        }
        .alert("提示", isPresented: Binding(
            get: { viewModel.actionMessage != nil },
            set: { if !$0 { viewModel.actionMessage = nil } }
        )) {
            Button("知道了", role: .cancel) {
                viewModel.actionMessage = nil
            }
        } message: {
            Text(viewModel.actionMessage ?? "")
        }
        .task {
            await viewModel.load()
        }
        .onAppear {
            if hasAppearedOnce {
                Task { await viewModel.load() }
            } else {
                hasAppearedOnce = true
            }
        }
        .onChangeCompat(of: refreshRevision) { _ in
            Task { await viewModel.load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bookshelfDidChange)) { _ in
            Task { await viewModel.load() }
        }
        .pageLifecycleLog("ReadingHistoryView") {
            "items=\(viewModel.items.count) filter=\(viewModel.filter.rawValue)"
        }
    }

    private func row(for item: ReadingHistoryItem) -> some View {
        let sourceID: String = {
            if case .online(_, let id, _, _, _, _, _) = item.origin { return id }
            return "local"
        }()
        return Button {
            AppHaptics.light()
            onOpenBook(item)
        } label: {
            HStack(alignment: .top, spacing: AppSpacing.compact) {
                AppBookCoverView(
                    sourceID: sourceID,
                    coverURL: item.coverURL,
                    localPath: item.localCoverPath,
                    title: item.title,
                    sourceType: item.sourceType,
                    preset: .shelfRow
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.title)
                            .appFont(size: 16, weight: .semibold)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        statusBadge(for: item)
                    }

                    Text("\(item.author) · \(item.sourceLabel)")
                        .appFont(size: 12.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.accentColor)
                        Text(item.progressSummary)
                            .appFont(size: 13, weight: .medium)
                            .foregroundStyle(.primary.opacity(0.88))
                            .lineLimit(1)
                    }

                    HStack {
                        Text(ReadingHistoryViewModel.formattedReadTime(item.lastReadAt))
                            .appFont(size: 11.5)
                            .foregroundStyle(.tertiary)
                        Spacer()
                        if item.canAddToBookshelf {
                            Text("右滑可加入书架")
                                .appFont(size: 11)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(AppRowHighlightButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)，\(item.author)，\(item.progressSummary)，\(ReadingHistoryViewModel.formattedReadTime(item.lastReadAt))")
        .accessibilityIdentifier("readingHistory.row.\(item.id)")
    }

    private func statusBadge(for item: ReadingHistoryItem) -> some View {
        let text: String
        let foreground: Color
        let background: Color
        if item.isLocal {
            text = String(localized: "本地")
            foreground = .secondary
            background = Color.secondary.opacity(0.14)
        } else if item.isInBookshelf {
            text = String(localized: "在书架")
            foreground = Color.accentColor
            background = Color.accentColor.opacity(0.14)
        } else {
            text = String(localized: "未入书架")
            foreground = .orange
            background = Color.orange.opacity(0.14)
        }
        return Text(text)
            .appFont(size: 11, weight: .medium)
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(background))
    }

    private func emptyState(
        symbol: String,
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        actionSymbol: String? = nil,
        actionIdentifier: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .appFont(size: 16, weight: .semibold)
                .foregroundStyle(.primary)
            Text(subtitle)
                .appFont(size: 13.5)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            if let actionTitle, let action {
                Button {
                    AppHaptics.light()
                    action()
                } label: {
                    if let actionSymbol {
                        Label(actionTitle, systemImage: actionSymbol)
                            .appFont(size: 14.5, weight: .medium)
                    } else {
                        Text(actionTitle)
                            .appFont(size: 14.5, weight: .medium)
                    }
                }
                .buttonStyle(.bordered)
                .padding(.top, 6)
                .accessibilityIdentifier(actionIdentifier ?? "readingHistory.emptyAction")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 32)
    }
}
