//
//  DrawerSidebar+Yelan.swift
//  mtsk
//
//

import SwiftUI

extension DrawerSidebar {
    var yelanBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("我的书架").dengxiaTitle(size: 22, bold: true).foregroundStyle(InkPaper.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(defaultShelfCount + customShelfCounts.values.reduce(0, +)) 本藏书")
                        .appFont(size: 12).foregroundStyle(InkPaper.inkSecondary)
                }
                .padding(.horizontal, 12)
                yelanMenuGroup(String(localized: "书架分组"), items: shelfMenuItems)
                yelanMenuGroup(String(localized: "阅读工具"), items: toolMenuItems)
                Rectangle().fill(InkPaper.drawerHairline).frame(height: 0.5).padding(.horizontal, 12)
                yelanMenuGroup(nil, items: infoMenuItems)
            }
            .padding(.horizontal, 20).padding(.top, topSpacerHeight).padding(.bottom, 40)
        }
        .accessibilityIdentifier("drawer.menu.scroll")
        // 抽屉透出液态玻璃质感。
        .drawerGlassBackground()
        .ignoresSafeArea()
    }

    private func yelanMenuGroup(_ heading: String?, items: [DrawerMenuItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let heading {
                Text(heading).appFont(size: 11, weight: .medium)
                    .foregroundStyle(InkPaper.inkTertiary).padding(.leading, 12).padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(items) { item in
                Button { selectItem(item) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: menuSymbol(for: item)).font(.system(size: 16)).frame(width: 22)
                        Text(menuTitle(for: item)).appFont(size: 15).lineLimit(1)
                        Spacer(minLength: 4)
                        if let count = menuCount(for: item) { Text("\(count)").appFont(size: 12) }
                        if item == .announcement, lastReadAnnouncementID != AppAnnouncements.current.id {
                            Circle().fill(InkPaper.accent).frame(width: 5, height: 5)
                        }
                    }
                    .foregroundStyle(isChecked(item) ? InkPaper.accent : InkPaper.ink)
                    .padding(.horizontal, 12).frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(isChecked(item) ? InkPaper.accent.opacity(0.09) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(AppRowHighlightButtonStyle())
                .accessibilityIdentifier("drawer.\(item.id)")
                .accessibilityAddTraits(isChecked(item) ? .isSelected : [])
            }
        }
    }
}
