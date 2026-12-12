//
//  UnifiedNavigation.swift
//  mtsk
//
//  统一导航样式 - 返回按钮、顶栏按钮、导航栏外观
//  解决问题: 书源管理(精简箭头) vs 详情页(玻璃圆形) 不一致
//

import SwiftUI

// MARK: - 统一返回按钮样式

/// 返回按钮样式配置
enum AppNavigationBackStyle {
    /// 标准样式: chevron.left + 文字 (默认)
    case standard
    /// 玻璃圆形: 半透明圆形背景 + chevron.left (用于详情页、阅读器覆盖层)
    case glassmorphic
    /// 纯图标: 只有 chevron.left，无文字无背景 (用于紧凑布局)
    case iconOnly
    
    var showsTitle: Bool {
        switch self {
        case .standard: return true
        case .glassmorphic, .iconOnly: return false
        }
    }
    
    var hasBackground: Bool {
        switch self {
        case .glassmorphic: return true
        case .standard, .iconOnly: return false
        }
    }
}

/// 统一返回按钮 - 替代所有自定义实现
struct UnifiedBackButton: View {
    let title: String?
    let style: AppNavigationBackStyle
    var tint: Color?
    let action: () -> Void
    
    init(
        title: String? = nil,
        style: AppNavigationBackStyle = .standard,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.style = style
        self.tint = tint
        self.action = action
    }
    
    private var resolvedTint: Color {
        if let tint { return tint }
        
        switch style {
        case .glassmorphic:
            // 详情页、阅读器用墨色或主题色
            return InkPaper.ink
        case .standard, .iconOnly:
            // 标准页面用导航主色
            return AppPalette.navigationTint
        }
    }
    
    private var accessibilityLabel: String {
        if let title, !title.isEmpty, title != "返回" {
            return "返回\(title)"
        }
        return "返回"
    }
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                // 统一图标: chevron.left
                Image(systemName: "chevron.left")
                    .font(.system(
                        size: style == .glassmorphic ? 18 : 19,
                        weight: style == .glassmorphic ? .semibold : .semibold
                    ))
                
                // 标准样式显示文字
                if style.showsTitle, let title, !title.isEmpty {
                    Text(title)
                        .appFont(size: 17, weight: .medium)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(resolvedTint)
            .frame(
                width: style == .glassmorphic ? 40 : nil,
                height: style == .glassmorphic ? 40 : nil,
                alignment: .center
            )
            .frame(
                minWidth: style == .iconOnly ? nil : AppControlMetrics.minimumTouchTarget,
                minHeight: AppControlMetrics.minimumTouchTarget
            )
            // 玻璃圆形背景
            .background {
                if style.hasBackground {
                    Circle()
                        .fill(InkPaper.surface.opacity(0.6))
                        .background {
                            Circle()
                                .fill(.ultraThinMaterial)
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AppPressableButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - 统一顶栏工具按钮

/// 顶栏工具按钮样式 (分享、编辑、更多等)
enum AppNavigationToolButtonStyle {
    /// 标准: 纯图标或文字
    case standard
    /// 玻璃圆形: 配合详情页、阅读器
    case glassmorphic
}

/// 统一顶栏工具按钮
struct UnifiedToolButton: View {
    let icon: String?
    let text: String?
    let style: AppNavigationToolButtonStyle
    var tint: Color?
    let action: () -> Void
    
    init(
        icon: String? = nil,
        text: String? = nil,
        style: AppNavigationToolButtonStyle = .standard,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.text = text
        self.style = style
        self.tint = tint
        self.action = action
    }
    
    private var resolvedTint: Color {
        tint ?? (style == .glassmorphic ? InkPaper.ink : AppPalette.navigationTint)
    }
    
    var body: some View {
        Button(action: action) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                } else if let text {
                    Text(text)
                        .appFont(size: 17, weight: .medium)
                }
            }
            .foregroundStyle(resolvedTint)
            .frame(
                width: style == .glassmorphic ? 40 : nil,
                height: style == .glassmorphic ? 40 : nil,
                alignment: .center
            )
            .frame(
                minWidth: AppControlMetrics.minimumTouchTarget,
                minHeight: AppControlMetrics.minimumTouchTarget
            )
            .background {
                if style == .glassmorphic {
                    Circle()
                        .fill(InkPaper.surface.opacity(0.6))
                        .background {
                            Circle()
                                .fill(.ultraThinMaterial)
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AppPressableButtonStyle())
    }
}

// MARK: - 统一导航栏配置

/// 页面导航栏配置
struct AppNavigationConfig {
    /// 返回按钮样式
    var backStyle: AppNavigationBackStyle = .standard
    /// 返回按钮标题
    var backTitle: String?
    /// 返回按钮色调
    var backTint: Color?
    /// 是否隐藏导航栏
    var hidesBar: Bool = false
    /// 标题显示模式
    var titleMode: NavigationBarItem.TitleDisplayMode = .inline
    /// 工具按钮样式
    var toolButtonStyle: AppNavigationToolButtonStyle = .standard
    
    /// 详情页配置 (玻璃圆形)
    static var detailPage: AppNavigationConfig {
        AppNavigationConfig(
            backStyle: .glassmorphic,
            hidesBar: true,
            toolButtonStyle: .glassmorphic
        )
    }
    
    /// 标准页面配置
    static var standardPage: AppNavigationConfig {
        AppNavigationConfig(
            backStyle: .standard,
            hidesBar: false,
            titleMode: .inline,
            toolButtonStyle: .standard
        )
    }
    
    /// 阅读器配置 (玻璃圆形 + 隐藏栏)
    static var readerOverlay: AppNavigationConfig {
        AppNavigationConfig(
            backStyle: .glassmorphic,
            hidesBar: true,
            toolButtonStyle: .glassmorphic
        )
    }
}

// MARK: - View Extension

extension View {
    /// 应用统一导航配置
    func unifiedNavigation(
        config: AppNavigationConfig,
        onBack: (() -> Void)? = nil
    ) -> some View {
        self.modifier(UnifiedNavigationModifier(config: config, onBack: onBack))
    }
}

private struct UnifiedNavigationModifier: ViewModifier {
    let config: AppNavigationConfig
    let onBack: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    
    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(config.titleMode)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let onBack {
                        UnifiedBackButton(
                            title: config.backTitle,
                            style: config.backStyle,
                            tint: config.backTint,
                            action: onBack
                        )
                    }
                }
            }
            .navigationBarBackButtonHidden(onBack != nil)
            .hidesNavigationBarCompat(config.hidesBar)
    }
}

// MARK: - 兼容性扩展

extension View {
    /// 隐藏导航栏 (兼容多版本)
    @ViewBuilder
    func hidesNavigationBarCompat(_ hidden: Bool) -> some View {
        if #available(iOS 16.0, *) {
            self.toolbar(hidden ? .hidden : .visible, for: .navigationBar)
        } else {
            self.navigationBarHidden(hidden)
        }
    }
}
