//
//  AppearanceManagerEntry.swift
//  mtsk
//
//  统一外观管理入口 - 替代3处重复的「导入与管理字体、背景」按钮
//

import SwiftUI

/// 外观管理统一入口配置
enum AppearanceEntryContext {
    case reader        // 阅读页快捷入口
    case localReader   // 本地书阅读
    case settings      // 设置页完整入口
    
    var presentationMode: PresentationMode {
        switch self {
        case .reader, .localReader:
            return .quickAccess  // 快捷模式，默认打开常用tab
        case .settings:
            return .full         // 完整模式，显示所有选项
        }
    }
    
    enum PresentationMode {
        case quickAccess
        case full
    }
}

/// 统一的外观管理按钮
struct AppearanceManagerButton: View {
    let context: AppearanceEntryContext
    @Binding var isPresented: Bool
    
    var body: some View {
        Button {
            AppHaptics.light()
            isPresented = true
        } label: {
            if context == .settings {
                HStack {
                    Text("字体与背景")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            } else {
                Label("外观", systemImage: "textformat.size")
            }
        }
    }
}

/// 外观管理Sheet统一Modifier
struct AppearanceManagerSheet: ViewModifier {
    let context: AppearanceEntryContext
    @Binding var isPresented: Bool
    var fontName: Binding<String>? = nil
    var themeIndex: Binding<Int>? = nil
    var bookPreferences: ReaderPreferencesStore? = nil
    @AppStorage("tr_fontName") private var defaultFontName = ""
    @AppStorage("reader.theme.index") private var defaultThemeIndex = 0
    
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) {
                ReaderAppearanceManager(
                    fontName: fontName ?? $defaultFontName,
                    themeIndex: themeIndex ?? $defaultThemeIndex,
                    mode: .fonts
                )
            }
    }
}

extension View {
    /// 添加统一的外观管理功能
    /// - Parameters:
    ///   - context: 调用场景（阅读/设置）
    ///   - isPresented: 显示状态绑定
    ///   - fontName: 可选字体绑定（默认读写全局阅读字体）
    ///   - themeIndex: 可选主题索引绑定（默认读写全局主题索引）
    ///   - bookPreferences: 可选单书阅读偏好
    func appearanceManager(
        context: AppearanceEntryContext,
        isPresented: Binding<Bool>,
        fontName: Binding<String>? = nil,
        themeIndex: Binding<Int>? = nil,
        bookPreferences: ReaderPreferencesStore? = nil
    ) -> some View {
        modifier(AppearanceManagerSheet(
            context: context,
            isPresented: isPresented,
            fontName: fontName,
            themeIndex: themeIndex,
            bookPreferences: bookPreferences
        ))
    }
}
