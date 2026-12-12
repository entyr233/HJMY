import SwiftUI

struct SiteManagerFilterPanel: View {
    @Binding var filterState: SiteReplicaStateFilter
    @Binding var filterFormat: SiteReplicaFormatFilter
    /// 各格式的书源数；只有一种格式时不显示格式筛选。
    let formatCounts: [SourceFormat: Int]
    @Binding var searchText: String
    let isEditingList: Bool
    let selectedCount: Int

    var body: some View {
        VStack(spacing: AppSpacing.small) {
            AppSearchBar(
                text: $searchText,
                placeholder: "搜索名称与 host",
                style: .capsule,
                clearAccessibilityLabel: "清除搜索"
            )

            if AppSkinLayout.active.siteManager.isInk {
                // 新版用纸墨分段控件（胶囊轨道 + 浮起滑块），与首页「书架/发现」同一套。
                InkSegmentedControl(
                    options: SiteReplicaStateFilter.allCases.map { ($0, $0.rawValue) },
                    selection: $filterState,
                    accessibilityIdentifier: "site.filter.state"
                )
            } else {
                Picker("", selection: $filterState) {
                    ForEach(SiteReplicaStateFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .frame(height: 32)
            }

            if filterFormat != .all || formatCounts.filter({ $0.value > 0 }).count > 1 {
                formatPicker
            }

            if isEditingList {
                HStack(spacing: AppSpacing.compact) {
                    Text("点按书源可选择，批量操作仅应用于已选书源。")
                        .appFont(size: 12)
                        .foregroundStyle(InkPaper.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text("已选 \(selectedCount)")
                        .appFont(size: 12, weight: .semibold)
                        .foregroundStyle(XiangseStyle.readerAccent)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, AppSpacing.standard)
        .padding(.top, AppSpacing.small)
        .padding(.bottom, AppSpacing.small)
        .background(InkPaper.groupedCanvas)
    }

    /// 「全部格式 / 香色 753 / 阅读 86」：与上面的状态筛选同一套分段控件。
    @ViewBuilder
    private var formatPicker: some View {
        let options = SiteReplicaFormatFilter.allCases.filter { filter in
            filter == .all || filter == filterFormat || (filter.format.map { formatCounts[$0, default: 0] > 0 } ?? false)
        }
        let labeled = options.map { filter -> (SiteReplicaFormatFilter, String) in
            guard let format = filter.format else { return (filter, filter.rawValue) }
            return (filter, "\(format.title) \(formatCounts[format, default: 0])")
        }
        if AppSkinLayout.active.siteManager.isInk {
            InkSegmentedControl(options: labeled, selection: $filterFormat, accessibilityIdentifier: "site.filter.format")
        } else {
            Picker("书源格式", selection: $filterFormat) {
                ForEach(labeled, id: \.0) { option in
                    Text(option.1).tag(option.0)
                }
            }
            .pickerStyle(.segmented)
            .frame(height: 32)
        }
    }

}
