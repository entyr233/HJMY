import SwiftUI

/// 「悬浮导航栏」按键管理：增删按键、拖动排序、停靠位置与显示方式。
/// 只读写本机偏好（`HomeDockLayout` 的几个键），标题、图标、动作仍由共享层提供。
struct HomeDockSettingsView: View {
    @AppStorage(HomeDockLayout.orderKey) private var orderRaw = HomeDockLayout.defaultOrderRaw
    @AppStorage(HomeDockLayout.displayModeKey) private var displayModeRaw = HomeDockDisplayMode.iconAndText.rawValue
    @AppStorage(HomeDockLayout.positionKey) private var positionRaw = HomeDockPosition.center.rawValue
    @AppStorage(HomeDockLayout.autoShrinkKey) private var autoShrink = true
    /// 预览里的选中页：可点按/滑动试手感，不影响主页。
    @State private var previewMode: HomeMode = .bookshelf

    /// 预览停靠位置跟随设置（居左 / 居中 / 居右）。
    private var previewAlignment: Alignment {
        switch HomeDockPosition(rawValue: positionRaw) ?? .center {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    private var items: [HomeDockItemID] { HomeDockLayout.decode(orderRaw) }
    private var hiddenItems: [HomeDockItemID] {
        HomeDockItemID.allCases.filter { !items.contains($0) }
    }

    private func save(_ newItems: [HomeDockItemID]) {
        orderRaw = HomeDockLayout.encode(HomeDockLayout.decode(HomeDockLayout.encode(newItems)))
    }

    private func remove(_ item: HomeDockItemID) {
        guard !item.isRequired else { return }
        save(items.filter { $0 != item })
    }

    private func add(_ item: HomeDockItemID) {
        guard !items.contains(item) else { return }
        save(items + [item])
    }

    private func move(from source: IndexSet, to destination: Int) {
        var copy = items
        copy.move(fromOffsets: source, toOffset: destination)
        save(copy)
    }

    var body: some View {
        List {
            Section {
                HomeDockView(
                    mode: $previewMode,
                    showsStats: true,
                    onSearch: {},
                    importActions: HomeImportActions(
                        onScanSource: {},
                        onImportDocument: {},
                        onWiFiTransfer: {},
                        onManageSources: {}
                    ),
                    shrunk: .constant(false),
                    availableWidth: 320
                )
                .frame(maxWidth: .infinity, alignment: previewAlignment)
                .listRowInsets(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
                .listRowBackground(Color.clear)
            } header: {
                Text("预览")
            }

            Section {
                Picker("停靠位置", selection: $positionRaw) {
                    ForEach(HomeDockPosition.allCases) { position in
                        Text(position.title).tag(position.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                Picker("显示方式", selection: $displayModeRaw) {
                    ForEach(HomeDockDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("滚动时自动收缩", isOn: $autoShrink)
            } header: {
                Text("样式")
            } footer: {
                Text("图标 + 文字为图标在上、文字在下；仅图标时每项收成 44pt 圆形热区。选中态是与导航栏同圆角的椭圆胶囊，图标与配色跟随当前主题；上滑页面时收起为当前页图标，下滑展开。")
            }

            Section {
                ForEach(items) { item in
                    row(item, isShown: true)
                }
                .onMove(perform: move)
            } header: {
                Text("已显示 · \(items.count) 项")
            } footer: {
                Text("点「编辑」后长按右侧 ≡ 拖动调整顺序；点 − 移除。书架、发现是页面入口，固定保留。")
            }

            Section {
                if hiddenItems.isEmpty {
                    Text("全部按键都已在悬浮导航栏中")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(hiddenItems) { item in
                        row(item, isShown: false)
                    }
                }
            } header: {
                Text("可添加")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("悬浮导航栏")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !hiddenItems.isEmpty || items.contains(where: { !$0.isRequired }) {
                EditButton()
            }
        }
        .accessibilityIdentifier("settings.homeDock.manage")
    }

    @ViewBuilder
    private func row(_ item: HomeDockItemID, isShown: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: HomeDockThemeIcons.symbol(for: item))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isShown ? InkPaper.accent : InkPaper.inkSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((isShown ? InkPaper.accent : InkPaper.inkSecondary).opacity(0.12))
                )
            Text(item.title)
            Spacer(minLength: 8)
            if isShown {
                if item.isRequired {
                    Text("必需")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        remove(item)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除\(item.title)")
                }
            } else {
                Button {
                    add(item)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(InkPaper.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加\(item.title)")
            }
        }
    }
}
