//
//  DrawerSidebar+Dengxia.swift
//  mtsk
//
//  灯下主题的左侧抽屉。
//  PR-T6 自 DrawerSidebar.swift 原样搬出，外观不变；由 DrawerSidebar.body 按 DrawerSidebarAppearanceKind 选用。
//

import SwiftUI

extension DrawerSidebar {
    /// 灯下抽屉：宋体刊头，三组纯文字菜单，组间发丝线；当前书架陶土色字，不铺底。
    var dengxiaBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("红笺墨语").dengxiaSerif(size: 26, bold: true)
                        .foregroundStyle(InkPaper.ink)
                    Text("留一处，安放心中山海").dengxiaSerif(size: 13)
                        .foregroundStyle(InkPaper.inkSecondary)
                }
                .padding(.leading, 12)
                .padding(.bottom, 4)
                dengxiaMenuGroup(String(localized: "藏书"), items: shelfMenuItems)
                dengxiaMenuGroup(String(localized: "工具"), items: toolMenuItems)
                dengxiaMenuGroup(String(localized: "更多"), items: [.settings, .about])
            }
            .padding(.horizontal, 12)
            .padding(.top, topSpacerHeight)
            .padding(.bottom, 40)
        }
        .accessibilityIdentifier("drawer.menu.scroll")
        .background(InkPaper.drawerTop.ignoresSafeArea())
        .ignoresSafeArea()
    }

    private func dengxiaMenuGroup(_ heading: String, items: [DrawerMenuItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).kerning(1.2).appFont(size: 11, weight: .medium)
                .foregroundStyle(InkPaper.inkTertiary)
                .padding(.leading, 12).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { item in
                Button {
                    AppHaptics.light()
                    onTapItem(item)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: dengxiaSymbol(for: item))
                            .font(.system(size: 16, weight: .light)).frame(width: 22)
                        Text(dengxiaTitle(for: item))
                            .appFont(size: 15, weight: isChecked(item) ? .medium : .regular)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let count = dengxiaCount(for: item) {
                            Text("\(count)").appFont(size: 12)
                        } else if isChecked(item) {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                        } else if item == .announcement, lastReadAnnouncementID != AppAnnouncements.current.id {
                            Circle().fill(InkPaper.accent).frame(width: 5, height: 5)
                        }
                    }
                    .foregroundStyle(isChecked(item) ? InkPaper.accent : InkPaper.ink)
                    .padding(.horizontal, 12).frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AppRowHighlightButtonStyle())
                .accessibilityIdentifier("drawer.\(item.id)")
                .accessibilityAddTraits(isChecked(item) ? .isSelected : [])
            }
        }
    }
}
