//
//  DrawerSidebar+BlackHole.swift
//  mtsk
//
//  黑洞主题的左侧抽屉。
//  PR-T6 自 DrawerSidebar.swift 原样搬出，外观不变；由 DrawerSidebar.body 按 DrawerSidebarAppearanceKind 选用。
//

import SwiftUI

extension DrawerSidebar {
    var blackHoleBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("我的书架").dengxiaSerif(size: 22, bold: true).foregroundStyle(InkPaper.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(defaultShelfCount + customShelfCounts.values.reduce(0, +)) 本藏书")
                        .appFont(size: 12).foregroundStyle(InkPaper.inkSecondary)
                }
                .padding(.horizontal, 12)
                blackHoleMenuGroup(String(localized: "书架分组"), items: shelfMenuItems)
                blackHoleMenuGroup(String(localized: "阅读工具"), items: toolMenuItems)
                Rectangle().fill(InkPaper.drawerHairline).frame(height: 0.5).padding(.horizontal, 12)
                blackHoleMenuGroup(nil, items: [.settings, .about])
            }
            .padding(.horizontal, 20).padding(.top, topSpacerHeight).padding(.bottom, 40)
        }
        .accessibilityIdentifier("drawer.menu.scroll")
        .background(InkPaper.drawerTop.ignoresSafeArea()).ignoresSafeArea()
    }

    private func blackHoleMenuGroup(_ heading: String?, items: [DrawerMenuItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let heading {
                Text(heading).appFont(size: 11, weight: .medium)
                    .foregroundStyle(InkPaper.inkTertiary).padding(.leading, 12).padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(items) { item in
                Button {
                    AppHaptics.light()
                    onTapItem(item)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: dengxiaSymbol(for: item)).font(.system(size: 16)).frame(width: 22)
                        Text(dengxiaTitle(for: item)).appFont(size: 15).lineLimit(1)
                        Spacer(minLength: 4)
                        if let count = dengxiaCount(for: item) { Text("\(count)").appFont(size: 12) }
                        if item == .announcement, lastReadAnnouncementID != AppAnnouncements.current.id {
                            Circle().fill(BlackHoleStyle.accent).frame(width: 5, height: 5)
                        }
                    }
                    .foregroundStyle(isChecked(item) ? BlackHoleStyle.accent : InkPaper.ink)
                    .padding(.horizontal, 12).frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(isChecked(item) ? BlackHoleStyle.accent.opacity(0.09) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(AppRowHighlightButtonStyle())
                .accessibilityIdentifier("drawer.\(item.id)")
                .accessibilityAddTraits(isChecked(item) ? .isSelected : [])
            }
        }
    }
}
