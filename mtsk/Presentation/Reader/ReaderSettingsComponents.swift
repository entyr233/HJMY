// Shared by online and local publication readers.
import SwiftUI
import UIKit

struct ReaderQuickThemeChoice: Identifiable, Equatable {
    let title: String
    let theme: ReaderThemeOption
    var opensThemePanel = false

    static func shortcuts(current: ReaderThemeOption) -> [Self] {
        [3, 0, 1, 9, 8].map { index in
            let option = ReaderThemeOption.option(forStorageIndex: index)
            return Self(title: option.title, theme: option)
        } + [Self(title: "更多", theme: current, opensThemePanel: true)]
    }

    var id: String {
        "\(theme.id)-\(title)"
    }
}

struct ReaderDrawerHeader: View {
    let title: String
    let onBack: () -> Void
    var trailingAccessory: AnyView? = nil

    var body: some View {
        HStack {
            Button(action: onBack) {
                HStack(spacing: AppSpacing.xSmall) {
                    Image(systemName: "chevron.left")
                        .appChromeFont(size: 15, weight: .semibold)
                    Text("设置")
                        .appChromeFont(size: 15)
                }
                .foregroundStyle(ReaderSettingsStyle.accent)
                .frame(minWidth: 60, alignment: .leading)
            }
            .buttonStyle(.plain)

            Spacer()

            Text(title)
                .appChromeFont(size: 16, weight: .medium)
                .foregroundStyle(ReadingChromeStyle.onChrome(0.88))

            Spacer()

            if let trailingAccessory {
                trailingAccessory
                    .frame(minWidth: 60, alignment: .trailing)
            } else {
                Color.clear
                    .frame(width: 60, height: 20)
            }
        }
        .padding(.horizontal, AppSpacing.standard)
        .frame(height: 44)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.black.opacity(0.40))
                .frame(height: 1)
        }
    }
}

/// 设置面板两边共用的理想高度。在线统一外壳与本地阅读器都从这里取值，避免再写两份 368。
enum ReaderSettingsPanelMetrics {
    static let settingsIdealHeight: CGFloat = 368
}

struct ReaderQuickSettingsPanel: View {
    @Binding var fontSize: Double
    @Binding var fontWeight: Double
    /// 新版面板的「边距」「行距」微调；不传时不显示。
    var horizontalPadding: Binding<Double>? = nil
    var lineSpacing: Binding<Double>? = nil
    let brightness: Double
    let followsSystemBrightness: Bool
    let selectedTheme: ReaderThemeOption
    let themeChoices: [ReaderQuickThemeChoice]
    let onThemeSelect: (ReaderQuickThemeChoice) -> Void
    let onOpenPageSettings: () -> Void
    let onOpenLayoutSettings: () -> Void
    let onOpenFontSettings: () -> Void
    let onOpenMoreSettings: () -> Void
    let onBrightnessChange: (Double) -> Void
    let onFollowsSystemBrightnessChange: (Bool) -> Void
    var isBookAppearanceEnabled: Bool = false
    var bookAppearanceStatus: String = "默认"
    var editingScopeNotice: String? = nil
    var onOpenBookAppearance: (() -> Void)? = nil

    @ViewBuilder
    var body: some View {
        if AppSkinLayout.active.readerSettings.isInk {
            inkBody
        } else {
            classicBody
        }
    }

    /// 字号与间距使用加减微调；亮度保留连续滑动。
    private var inkBody: some View {
        VStack(spacing: 18) {
            if let editingScopeNotice, !editingScopeNotice.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: isBookAppearanceEnabled ? "sparkles" : "slider.horizontal.3")
                        .appChromeFont(size: 11, weight: .medium)
                    Text(editingScopeNotice)
                        .appChromeFont(size: 11.5, weight: .medium)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(isBookAppearanceEnabled ? InkReader.accent : InkReader.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reader.quickSettings.scopeNotice")
            }

            ReaderTypographyStepperRow(title: "字号", value: fontSize,
                range: ReaderTypographyLimits.fontSize, step: 1,
                onCommit: { fontSize = $0 }, onEditingChanged: { _ in })

            if let horizontalPadding, let lineSpacing {
                ReaderTypographyStepperRow(title: "左右边距", value: horizontalPadding.wrappedValue,
                    range: ReaderTypographyLimits.horizontalPadding, step: 2,
                    onCommit: { horizontalPadding.wrappedValue = $0 }, onEditingChanged: { _ in })
                ReaderTypographyStepperRow(title: "行距", value: lineSpacing.wrappedValue,
                    range: 0...20, step: 1,
                    onCommit: { lineSpacing.wrappedValue = $0 }, onEditingChanged: { _ in })
            }

            ReaderSettingsThemeStrip(
                choices: themeChoices,
                selectedTheme: selectedTheme,
                onSelect: onThemeSelect
            )

            HStack(spacing: 8) {
                inkPill("翻页", action: onOpenPageSettings)
                inkPill("排版", action: onOpenLayoutSettings)
                inkPill("字体", action: onOpenFontSettings)
                inkPill("交互", action: onOpenMoreSettings)
            }

            ReaderSettingsBrightnessControl(
                brightness: brightness,
                followsSystemBrightness: followsSystemBrightness,
                onChange: onBrightnessChange,
                onFollowsSystemBrightnessChange: onFollowsSystemBrightnessChange
            )

            if let onOpenBookAppearance {
                Button {
                    AppHaptics.light()
                    onOpenBookAppearance()
                } label: {
                    HStack(spacing: 8) {
                        Text("阅读方案")
                            .appChromeFont(size: 14, weight: .medium)
                            .foregroundStyle(ReadingChromeStyle.onChrome(0.85))
                        Spacer()
                        if PremiumGate.current?.isEnforced == true {
                            PremiumFeatureBadge()
                        }
                        Text(bookAppearanceStatus)
                            .appChromeFont(size: 13, weight: isBookAppearanceEnabled ? .medium : .regular)
                            .foregroundStyle(isBookAppearanceEnabled ? InkReader.accent : InkReader.tertiary)
                        Image(systemName: "chevron.right")
                            .appChromeFont(size: 11, weight: .bold)
                            .foregroundStyle(InkReader.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(InkReader.fill))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(InkReaderPressStyle())
                .accessibilityIdentifier("reader.bookAppearance.open")
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private func inkPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            AppHaptics.light()
            action()
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .appChromeFont(size: 14, weight: .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .appChromeFont(size: 10, weight: .bold)
                    .foregroundStyle(InkReader.tertiary)
            }
            .foregroundStyle(ReadingChromeStyle.onChrome(0.85))
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(Capsule(style: .continuous).fill(InkReader.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(InkReaderPressStyle())
        .accessibilityLabel(title)
    }

    private var classicBody: some View {
        VStack(spacing: 0) {
            if let editingScopeNotice, !editingScopeNotice.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: isBookAppearanceEnabled ? "sparkles" : "slider.horizontal.3")
                        .appChromeFont(size: 11, weight: .medium)
                    Text(editingScopeNotice)
                        .appChromeFont(size: 11.5, weight: .medium)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(isBookAppearanceEnabled ? ReaderSettingsStyle.accent : ReadingChromeStyle.onChrome(0.62))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppSpacing.large)
                .padding(.top, 10)
                .accessibilityIdentifier("reader.quickSettings.scopeNotice")
            }

            // 字号与字重（加粗/变细）统一控制区
            VStack(spacing: 10) {
                ReaderTypographyStepperRow(title: "字号", value: fontSize,
                    range: ReaderTypographyLimits.fontSize, step: 1,
                    onCommit: { fontSize = $0 }, onEditingChanged: { _ in })
                ReaderTypographyStepperRow(title: "字重", value: fontWeight,
                    range: ReaderTypographyLimits.fontWeight, step: 1,
                    onCommit: { fontWeight = $0 }, onEditingChanged: { _ in })
            }
            .padding(.horizontal, AppSpacing.large)
            .padding(.top, AppSpacing.standard)
            .padding(.bottom, 14)

            ReaderSettingsDivider()

            ReaderSettingsThemeStrip(
                choices: themeChoices,
                selectedTheme: selectedTheme,
                onSelect: onThemeSelect
            )
            .padding(.vertical, 14)

            ReaderSettingsDivider()

            ReaderSettingsModeRow(
                onOpenPageSettings: onOpenPageSettings,
                onOpenLayoutSettings: onOpenLayoutSettings,
                onOpenFontSettings: onOpenFontSettings,
                onOpenMoreSettings: onOpenMoreSettings
            )
            .padding(.horizontal, AppSpacing.large)
            .padding(.vertical, 14)

            ReaderSettingsDivider()

            ReaderSettingsBrightnessControl(
                brightness: brightness,
                followsSystemBrightness: followsSystemBrightness,
                onChange: onBrightnessChange,
                onFollowsSystemBrightnessChange: onFollowsSystemBrightnessChange
            )
            .padding(.horizontal, AppSpacing.large)
            .padding(.vertical, 10)

            if let onOpenBookAppearance {
                ReaderSettingsDivider()
                Button {
                    AppHaptics.light()
                    onOpenBookAppearance()
                } label: {
                    HStack(spacing: 8) {
                        Text("阅读方案")
                            .appChromeFont(size: 15, weight: .medium)
                            .foregroundStyle(ReadingChromeStyle.iconTint)
                        Spacer()
                        if PremiumGate.current?.isEnforced == true {
                            PremiumFeatureBadge()
                        }
                        Text(bookAppearanceStatus)
                            .appChromeFont(size: 13)
                            .foregroundStyle(isBookAppearanceEnabled ? ReaderSettingsStyle.accent : .secondary)
                        Image(systemName: "chevron.right")
                            .appChromeFont(size: 11, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, AppSpacing.large)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reader.bookAppearance.open")
            }
        }
        // 宽屏（iPad/横屏）上控件保持手机比例居中，底色仍铺满。
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(ReaderSettingsStyle.panelBackground)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(ReadingChromeStyle.wellFill)
                .frame(height: 1)
        }
    }
}

struct ReaderSettingsFontWeightStepper: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var fontWeight: Double

    private var currentWeightInt: Int {
        Int(fontWeight.rounded())
    }

    private var descriptionText: String {
        ReaderFontWeightResolver.weightDescription(for: fontWeight)
    }

    @ViewBuilder
    var body: some View {
        if AppSkinLayout.active.readerSettings.isInk {
            inkBody
        } else {
            classicBody
        }
    }

    /// 新版：中间是一条 10 档的字重刻度，当前档位朱砂高亮；两端减/加，点中间恢复标准。
    private var inkBody: some View {
        let lower = Int(ReaderTypographyLimits.fontWeight.lowerBound)
        let upper = Int(ReaderTypographyLimits.fontWeight.upperBound)
        return HStack(spacing: 0) {
            inkWeightStep(icon: "minus", isEnabled: fontWeight > ReaderTypographyLimits.fontWeight.lowerBound,
                          label: "字体变细") {
                fontWeight = max(ReaderTypographyLimits.fontWeight.lowerBound, fontWeight - 1)
            }
            Button {
                if fontWeight != 0 {
                    AppHaptics.light()
                    withAnimation(reduceMotion ? nil : InkReader.selectSpring) { fontWeight = 0 }
                }
            } label: {
                VStack(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(lower...upper, id: \.self) { step in
                            Capsule(style: .continuous)
                                .fill(step == currentWeightInt ? InkReader.accent
                                      : (step == 0 ? InkReader.secondary : InkReader.fillStrong))
                                .frame(width: step == currentWeightInt ? 10 : 4,
                                       height: step == 0 || step == currentWeightInt ? 14 : 9)
                        }
                    }
                    .animation(reduceMotion ? nil : InkReader.selectSpring, value: currentWeightInt)
                    Text(currentWeightInt == 0 ? descriptionText
                         : "\(descriptionText) \(currentWeightInt > 0 ? "+\(currentWeightInt)" : "\(currentWeightInt)")")
                        .appChromeFont(size: 11.5, weight: .medium)
                        .foregroundStyle(currentWeightInt == 0 ? InkReader.secondary : InkReader.accent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("字重：\(descriptionText)，点击恢复标准")
            inkWeightStep(icon: "plus", isEnabled: fontWeight < ReaderTypographyLimits.fontWeight.upperBound,
                          label: "字体加粗") {
                fontWeight = min(ReaderTypographyLimits.fontWeight.upperBound, fontWeight + 1)
            }
        }
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(InkReader.fill))
    }

    private func inkWeightStep(icon: String, isEnabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            AppHaptics.light()
            withAnimation(reduceMotion ? nil : InkReader.selectSpring) { action() }
        } label: {
            Image(systemName: icon)
                .appChromeFont(size: 14, weight: .bold)
                .foregroundStyle(isEnabled ? InkReader.text : InkReader.tertiary)
                .frame(width: 64, height: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(InkReader.fillStrong))
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(InkReaderPressStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .accessibilityValue(descriptionText)
    }

    private var classicBody: some View {
        HStack(spacing: 0) {
            stepButton(
                title: "变细",
                icon: "minus",
                isEnabled: fontWeight > ReaderTypographyLimits.fontWeight.lowerBound,
                accessibilityLabel: "字体变细"
            ) {
                AppHaptics.light()
                fontWeight = max(ReaderTypographyLimits.fontWeight.lowerBound, fontWeight - 1)
            }

            ReaderSettingsVerticalDivider()

            Button {
                if fontWeight != 0 {
                    AppHaptics.light()
                    fontWeight = 0
                }
            } label: {
                HStack(spacing: 4) {
                    Text(descriptionText)
                        .appChromeFont(size: 16, weight: fontWeight == 0 ? .medium : .semibold)
                        .foregroundStyle(fontWeight == 0 ? ReadingChromeStyle.iconTint : ReaderSettingsStyle.accent)
                    if currentWeightInt != 0 {
                        Text(currentWeightInt > 0 ? "+\(currentWeightInt)" : "\(currentWeightInt)")
                            .appChromeFont(size: 12, weight: .regular)
                            .foregroundStyle(ReaderSettingsStyle.accent.opacity(0.85))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("字重：\(descriptionText)，点击恢复标准")

            ReaderSettingsVerticalDivider()

            stepButton(
                title: "加粗",
                icon: "plus",
                isEnabled: fontWeight < ReaderTypographyLimits.fontWeight.upperBound,
                accessibilityLabel: "字体加粗"
            ) {
                AppHaptics.light()
                fontWeight = min(ReaderTypographyLimits.fontWeight.upperBound, fontWeight + 1)
            }
        }
        .frame(height: 44)
        .background(ReaderSettingsStyle.controlChromeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.black.opacity(0.52), lineWidth: 1.2)
        )
    }

    private func stepButton(
        title: String,
        icon: String,
        isEnabled: Bool,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .appChromeFont(size: 12, weight: .semibold)
                Text(title)
                    .appChromeFont(size: 15, weight: .regular)
            }
            .foregroundStyle(ReadingChromeStyle.onChrome(isEnabled ? 0.72 : 0.22))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(AppPressableButtonStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(descriptionText)
    }
}

struct ReaderSettingsThemeStrip: View {
    let choices: [ReaderQuickThemeChoice]
    let selectedTheme: ReaderThemeOption
    let onSelect: (ReaderQuickThemeChoice) -> Void

    @ViewBuilder
    var body: some View {
        if AppSkinLayout.active.readerSettings.isInk {
            HStack(alignment: .top, spacing: 0) {
                ForEach(choices) { choice in
                    ReaderSettingsThemeSwatch(
                        choice: choice,
                        isSelected: selectedTheme.id == choice.theme.id && !choice.opensThemePanel,
                        onSelect: onSelect
                    )
                }
            }
        } else {
            classicBody
        }
    }

    private var classicBody: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(choices) { choice in
                ReaderSettingsThemeSwatch(
                    choice: choice,
                    isSelected: selectedTheme.id == choice.theme.id && !choice.opensThemePanel,
                    onSelect: onSelect
                )
            }
        }
        .padding(.horizontal, AppSpacing.compact)
    }
}

struct ReaderWallpaperBadge: View {
    var isRequired = true

    var body: some View {
        if isRequired, PremiumGate.current?.isEnforced == true {
            PremiumFeatureBadge()
        }
    }
}

struct ReaderSettingsThemeSwatch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let choice: ReaderQuickThemeChoice
    let isSelected: Bool
    let onSelect: (ReaderQuickThemeChoice) -> Void

    @ViewBuilder
    var body: some View {
        if AppSkinLayout.active.readerSettings.isInk {
            inkBody
        } else {
            classicBody
        }
    }

    /// 新版：一枚主题色圆点（带纹理），选中时外圈一道朱砂细环；名字在下方。
    private var inkBody: some View {
        Button {
            AppHaptics.selection()
            onSelect(choice)
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    ReaderThemeTextureView(theme: choice.theme, isThumbnail: true)
                        .background(choice.theme.fallbackBackgroundColor)
                    if choice.opensThemePanel {
                        Image(systemName: "ellipsis")
                            .appChromeFont(size: 13, weight: .bold)
                            .foregroundStyle(choice.theme.textColor.opacity(0.75))
                    }
                }
                .frame(width: 42, height: 42)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(ReadingChromeStyle.onChrome(0.1), lineWidth: 0.6))
                .padding(4)
                .overlay(
                    Circle()
                        .strokeBorder(InkReader.accent, lineWidth: 1.8)
                        .opacity(isSelected ? 1 : 0)
                )
                .animation(reduceMotion ? nil : InkReader.selectSpring, value: isSelected)
                .overlay(alignment: .topTrailing) {
                    ReaderWallpaperBadge(isRequired: !choice.opensThemePanel && choice.theme.requiresProWallpaper)
                }

                Text(choice.title)
                    .appChromeFont(size: 11.5, weight: isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? ReadingChromeStyle.onChrome(0.88) : InkReader.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(InkReaderPressStyle())
        .accessibilityLabel(choice.opensThemePanel ? "更多主题" : "\(choice.title)主题")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var classicBody: some View {
        Button {
            onSelect(choice)
        } label: {
            VStack(spacing: 7) {
                ReaderThemeTextureView(theme: choice.theme, isThumbnail: true)
                    .frame(width: 54, height: 54)
                    .background(choice.theme.fallbackBackgroundColor)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.black.opacity(0.35), lineWidth: 1)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if isSelected {
                            Circle()
                                .fill(ReaderSettingsStyle.accent)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Image(systemName: "checkmark")
                                        .appChromeFont(size: 12, weight: .bold)
                                        .foregroundStyle(.white)
                                )
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .offset(x: 7, y: 7)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .animation(AppMotion.spring, value: isSelected)
                    .overlay(alignment: .topTrailing) {
                        ReaderWallpaperBadge(isRequired: !choice.opensThemePanel && choice.theme.requiresProWallpaper)
                    }

                Text(choice.title)
                    .appChromeFont(size: 13)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.5))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.opensThemePanel ? "更多主题" : "\(choice.title)主题")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ReaderSettingsModeRow: View {
    let onOpenPageSettings: () -> Void
    let onOpenLayoutSettings: () -> Void
    let onOpenFontSettings: () -> Void
    let onOpenMoreSettings: () -> Void

    @ViewBuilder
    var body: some View {
        if AppSkinLayout.active.readerSettings.isInk {
            HStack(spacing: 8) {
                inkTile(title: "翻页", systemImage: "book.pages", action: onOpenPageSettings)
                inkTile(title: "排版", systemImage: "text.alignleft", action: onOpenLayoutSettings)
                inkTile(title: "字体", systemImage: "textformat", action: onOpenFontSettings)
                inkTile(title: "交互", systemImage: "hand.tap", action: onOpenMoreSettings)
            }
        } else {
            classicBody
        }
    }

    /// 新版四宫格入口：图标在上、文字在下的圆角小卡。
    private func inkTile(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            AppHaptics.light()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .appChromeFont(size: 17, weight: .medium)
                    .foregroundStyle(InkReader.text.opacity(0.9))
                Text(title)
                    .appChromeFont(size: 12, weight: .medium)
                    .foregroundStyle(InkReader.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(InkReader.fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(InkReaderPressStyle())
        .accessibilityLabel(title)
    }

    private var classicBody: some View {
        HStack(spacing: 0) {
            segmentButton(title: "翻页", accent: false, action: onOpenPageSettings)
            ReaderSettingsVerticalDivider()
            segmentButton(title: "排版", accent: false, action: onOpenLayoutSettings)
            ReaderSettingsVerticalDivider()
            segmentButton(title: "字体", accent: false, action: onOpenFontSettings)
            ReaderSettingsVerticalDivider()
            segmentButton(title: "交互", accent: false, action: onOpenMoreSettings)
        }
        .frame(height: 48)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ReaderSettingsStyle.controlBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.black.opacity(0.52), lineWidth: 1.2)
                )
                .shadow(color: ReadingChromeStyle.subtleFill, radius: 0, y: 1)
                .shadow(color: Color.black.opacity(0.48), radius: 0, y: -1)
        )
    }

    private func segmentButton(title: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .appChromeFont(size: 18, weight: .regular)
                .foregroundStyle(accent ? ReaderSettingsStyle.accent : ReadingChromeStyle.onChrome(0.58))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ReaderSettingsBrightnessControl: View {
    let brightness: Double
    let followsSystemBrightness: Bool
    let onChange: (Double) -> Void
    let onFollowsSystemBrightnessChange: (Bool) -> Void

    @ViewBuilder
    var body: some View {
        let isInk = AppSkinLayout.active.readerSettings.isInk
        VStack(spacing: 10) {
            followSystemToggle(isInk: isInk)

            if isInk {
                InkCapsuleSlider(
                    value: Binding(
                        get: { brightness * 100 },
                        set: { value in
                            guard !followsSystemBrightness else { return }
                            onChange(value / 100)
                        }
                    ),
                    range: 0...100,
                    leading: AnyView(Image(systemName: "sun.min").font(.system(size: 14, weight: .medium))),
                    trailing: AnyView(Image(systemName: "sun.max").font(.system(size: 17, weight: .medium))),
                    thumbTitle: "亮度",
                    commitsOnRelease: false,
                    accessibilityLabel: "亮度"
                )
                .disabled(followsSystemBrightness)
                .accessibilityIdentifier("reader.brightness.slider")
            } else {
                classicSliderRow
            }
        }
    }

    private func followSystemToggle(isInk: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { followsSystemBrightness },
            set: { newValue in
                guard newValue != followsSystemBrightness else { return }
                AppHaptics.light()
                onFollowsSystemBrightnessChange(newValue)
            }
        )) {
            Text("跟随系统亮度")
                .appChromeFont(size: isInk ? 14 : 15, weight: isInk ? .medium : .regular)
                .foregroundStyle(isInk ? ReadingChromeStyle.onChrome(0.85) : ReadingChromeStyle.iconTint)
        }
        .toggleStyle(.switch)
        .tint(isInk ? InkReader.accent : ReaderSettingsStyle.accent)
        .padding(.horizontal, isInk ? 4 : 0)
        .accessibilityIdentifier("reader.brightness.followSystem")
    }

    private var classicSliderRow: some View {
        HStack(spacing: 18) {
            Image(systemName: "sun.min")
                .appChromeFont(size: 27, weight: .regular)
                .foregroundStyle(ReadingChromeStyle.onChrome(followsSystemBrightness ? 0.16 : 0.28))
                .frame(width: 34)

            ReaderSettingsValueSlider(
                value: brightness,
                isEnabled: !followsSystemBrightness,
                onChange: { value in
                    guard !followsSystemBrightness else { return }
                    onChange(value)
                },
                accessibilityLabelText: "亮度",
                accessibilityValueText: "\(Int((min(max(brightness, 0), 1) * 100).rounded()))%"
            )
            .disabled(followsSystemBrightness)
            .frame(height: 42)
            .accessibilityIdentifier("reader.brightness.slider")

            Image(systemName: "sun.max")
                .appChromeFont(size: 31, weight: .regular)
                .foregroundStyle(ReadingChromeStyle.onChrome(followsSystemBrightness ? 0.16 : 0.30))
                .frame(width: 34)
        }
    }
}

struct ReaderSettingsValueSlider: View {
    let value: Double
    var isEnabled: Bool = true
    let onChange: (Double) -> Void
    let accessibilityLabelText: String
    let accessibilityValueText: String
    var previewInterval: TimeInterval = 0
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        ReaderSettingsNativeSlider(value: value, isEnabled: isEnabled, onChange: onChange,
            accessibilityLabelText: accessibilityLabelText, accessibilityValueText: accessibilityValueText,
            previewInterval: previewInterval, onEditingChanged: onEditingChanged)
    }
}

/// Numeric input validation errors for inline typography steppers.
enum ReaderNumericInputError: Error, Equatable, Sendable {
    case empty
    case incompleteNegative
    case invalidFormat
    case decimalNotAllowed
    case outOfRange(min: Double, max: Double, allowsDecimal: Bool)

    var message: String {
        switch self {
        case .empty, .incompleteNegative:
            return "请输入有效数值"
        case .invalidFormat:
            return "请输入数字"
        case .decimalNotAllowed:
            return "仅支持整数"
        case .outOfRange(let minValue, let maxValue, let allowsDecimal):
            let minText = ReaderNumericInputValidator.format(minValue, allowsDecimal: allowsDecimal)
            let maxText = ReaderNumericInputValidator.format(maxValue, allowsDecimal: allowsDecimal)
            return "范围 \(minText)~\(maxText)"
        }
    }
}

/// Pure, testable validation & stepping logic for inline direct-edit numeric controls.
struct ReaderNumericInputValidator {
    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ".")
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "＋", with: "+")
    }

    static func isPartialInput(_ raw: String, allowsNegative: Bool, allowsDecimal: Bool) -> Bool {
        let s = normalize(raw)
        if s.isEmpty { return true }
        if allowsNegative && s == "-" { return true }
        if allowsDecimal {
            if s == "." || (allowsNegative && s == "-.") { return true }
            if s.hasSuffix(".") {
                let prefix = String(s.dropLast())
                if !prefix.isEmpty, Double(prefix) != nil, !prefix.contains(".") {
                    return true
                }
            }
        }
        return false
    }

    static func parseAndValidate(
        _ raw: String,
        inputRange: ClosedRange<Double>,
        allowsDecimal: Bool
    ) -> Result<Double, ReaderNumericInputError> {
        let s = normalize(raw)
        if s.isEmpty {
            return .failure(.empty)
        }
        if s == "-" || s == "+" {
            return .failure(.incompleteNegative)
        }
        let allowedChars = CharacterSet(charactersIn: "0123456789+-.")
        if s.unicodeScalars.contains(where: { !allowedChars.contains($0) }) {
            return .failure(.invalidFormat)
        }
        let withoutSign: String
        if s.hasPrefix("-") || s.hasPrefix("+") {
            withoutSign = String(s.dropFirst())
        } else {
            withoutSign = s
        }
        if withoutSign.isEmpty || withoutSign.contains("-") || withoutSign.contains("+") {
            return .failure(.invalidFormat)
        }
        let parts = withoutSign.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count > 2 {
            return .failure(.invalidFormat)
        }
        if parts.count == 2 {
            if !allowsDecimal {
                return .failure(.decimalNotAllowed)
            }
            if parts[1].isEmpty {
                return .failure(.invalidFormat)
            }
        }
        guard let parsed = Double(s), parsed.isFinite else {
            return .failure(.invalidFormat)
        }
        let normalizedValue: Double
        if allowsDecimal {
            normalizedValue = ReaderTypographyLimits.roundedOneDecimal(parsed)
        } else {
            if abs(parsed.rounded() - parsed) > 1e-9 {
                return .failure(.decimalNotAllowed)
            }
            normalizedValue = parsed.rounded()
        }
        let epsilon = 1e-6
        if normalizedValue < inputRange.lowerBound - epsilon || normalizedValue > inputRange.upperBound + epsilon {
            return .failure(.outOfRange(
                min: inputRange.lowerBound,
                max: inputRange.upperBound,
                allowsDecimal: allowsDecimal
            ))
        }
        let finalValue = min(max(normalizedValue, inputRange.lowerBound), inputRange.upperBound)
        return .success(abs(finalValue) < 1e-6 ? 0 : finalValue)
    }

    static func stepValue(
        _ current: Double,
        delta: Double,
        stepRange: ClosedRange<Double>,
        inputRange: ClosedRange<Double>,
        step: Double,
        allowsDecimal: Bool
    ) -> Double {
        guard current.isFinite, delta.isFinite else { return stepRange.lowerBound }
        let effectiveLower = min(stepRange.lowerBound, inputRange.lowerBound)
        let effectiveUpper = max(stepRange.upperBound, inputRange.upperBound)
        if delta > 0 {
            if current >= stepRange.upperBound - 1e-6 {
                return current
            }
            let raw = max(effectiveLower, current + delta)
            let clamped = min(raw, stepRange.upperBound)
            let result = allowsDecimal ? ReaderTypographyLimits.roundedOneDecimal(clamped) : clamped.rounded()
            return abs(result) < 1e-6 ? 0 : result
        } else if delta < 0 {
            if current <= stepRange.lowerBound + 1e-6 {
                return current
            }
            let raw = min(effectiveUpper, current + delta)
            let clamped = max(raw, stepRange.lowerBound)
            let result = allowsDecimal ? ReaderTypographyLimits.roundedOneDecimal(clamped) : clamped.rounded()
            return abs(result) < 1e-6 ? 0 : result
        } else {
            return current
        }
    }

    static func format(_ value: Double, allowsDecimal: Bool) -> String {
        guard value.isFinite else { return "0" }
        let clean = abs(value) < 1e-6 ? 0 : value
        if allowsDecimal {
            let rounded = ReaderTypographyLimits.roundedOneDecimal(clean)
            return String(format: "%.1f", abs(rounded) < 1e-6 ? 0 : rounded)
        } else {
            return "\(Int(clean.rounded()))"
        }
    }
}

/// Visual guide kind shown transiently on the live preview while adjusting spacing/margins.
enum ReaderPreviewGuideKind: Equatable, Hashable, Sendable {
    case topMargin
    case bottomMargin
    case horizontalMargin
    case titleTopSpacing
    case titleBottomSpacing
    case headerMargins
    case footerMargins
}

/// Coordinates active inline numeric editing so top-bar "完成" or section switches
/// can commit/validate the currently focused field first.
@MainActor
final class ReaderNumericInputCoordinator: ObservableObject {
    @Published var activeFieldID: String?
    var activeCommitHandler: (() -> Bool)?
    private var activeCancelHandler: (() -> Void)?

    func register(id: String, commit: @escaping () -> Bool, cancel: (() -> Void)? = nil) {
        activeFieldID = id
        activeCommitHandler = commit
        activeCancelHandler = cancel
    }

    func unregister(id: String) {
        guard activeFieldID == id else { return }
        activeFieldID = nil
        activeCommitHandler = nil
        activeCancelHandler = nil
    }

    @discardableResult
    func commitActiveField() -> Bool {
        guard let handler = activeCommitHandler else {
            dismissKeyboard()
            return true
        }
        let succeeded = handler()
        if succeeded {
            dismissKeyboard()
        }
        return succeeded
    }

    func cancelActiveField() {
        activeCancelHandler?()
        activeFieldID = nil
        activeCommitHandler = nil
        activeCancelHandler = nil
        dismissKeyboard()
    }

    private func dismissKeyboard() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

/// Native UITextField with iOS 15-safe keyboard accessory toolbar (`±`, `.`, `取消`, `完成`),
/// immediate select-all on focus, and external-keyboard Return key handling.
private struct ReaderInlineNumericTextField: UIViewRepresentable {
    @Binding var text: String
    let allowsNegative: Bool
    let allowsDecimal: Bool
    let isDisabled: Bool
    let textColor: UIColor
    let tintColor: UIColor
    let accessibilityLabelText: String
    let accessibilityIdentifierText: String
    let onBeginEditing: () -> Void
    let onTextChange: (String) -> Void
    let onCommit: () -> Bool
    let onCancel: () -> Void
    let onEndEditingWithoutAction: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.borderStyle = .none
        field.textAlignment = .center
        field.font = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 11
        field.returnKeyType = .done
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.keyboardType = allowsDecimal ? .decimalPad : .numberPad
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        field.inputAccessoryView = makeToolbar(coordinator: context.coordinator)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.textField = field
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        field.isEnabled = !isDisabled
        field.textColor = textColor
        field.tintColor = tintColor
        let desiredKeyboard: UIKeyboardType = allowsDecimal ? .decimalPad : .numberPad
        if field.keyboardType != desiredKeyboard {
            field.keyboardType = desiredKeyboard
        }
        if context.coordinator.lastAllowsNegative != allowsNegative
            || context.coordinator.lastAllowsDecimal != allowsDecimal {
            context.coordinator.lastAllowsNegative = allowsNegative
            context.coordinator.lastAllowsDecimal = allowsDecimal
            field.inputAccessoryView = makeToolbar(coordinator: context.coordinator)
            field.reloadInputViews()
        }
        if !context.coordinator.isEditing && field.text != text {
            field.text = text
        } else if context.coordinator.isEditing && context.coordinator.forceSyncText && field.text != text {
            field.text = text
            context.coordinator.forceSyncText = false
        }
        field.accessibilityLabel = accessibilityLabelText
        field.accessibilityIdentifier = accessibilityIdentifierText
    }

    private func makeToolbar(coordinator: Coordinator) -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 44))
        toolbar.sizeToFit()
        var items: [UIBarButtonItem] = []
        if allowsNegative {
            let signButton = UIBarButtonItem(title: "±", style: .plain, target: coordinator, action: #selector(Coordinator.toggleSign))
            signButton.accessibilityLabel = "正负号"
            items.append(signButton)
        }
        if allowsDecimal {
            let dotButton = UIBarButtonItem(title: ".", style: .plain, target: coordinator, action: #selector(Coordinator.insertDecimalPoint))
            dotButton.accessibilityLabel = "小数点"
            items.append(dotButton)
        }
        let cancelButton = UIBarButtonItem(title: "取消", style: .plain, target: coordinator, action: #selector(Coordinator.cancelTapped))
        items.append(cancelButton)
        items.append(UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil))
        let doneButton = UIBarButtonItem(title: "完成", style: .done, target: coordinator, action: #selector(Coordinator.doneTapped))
        items.append(doneButton)
        toolbar.items = items
        return toolbar
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ReaderInlineNumericTextField
        weak var textField: UITextField?
        var isEditing = false
        var forceSyncText = false
        var lastAllowsNegative: Bool
        var lastAllowsDecimal: Bool
        private var endedViaExplicitAction = false

        init(_ parent: ReaderInlineNumericTextField) {
            self.parent = parent
            self.lastAllowsNegative = parent.allowsNegative
            self.lastAllowsDecimal = parent.allowsDecimal
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isEditing = true
            endedViaExplicitAction = false
            parent.onBeginEditing()
            DispatchQueue.main.async {
                textField.selectAll(nil)
            }
        }

        @objc func editingChanged(_ textField: UITextField) {
            let latest = textField.text ?? ""
            parent.text = latest
            parent.onTextChange(latest)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            attemptCommit(resignIfValid: true)
            return false
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            isEditing = false
            if !endedViaExplicitAction {
                parent.onEndEditingWithoutAction()
            }
            endedViaExplicitAction = false
        }

        @objc func toggleSign() {
            guard let field = textField else { return }
            let current = field.text ?? ""
            let updated: String
            if current.hasPrefix("-") {
                updated = String(current.dropFirst())
            } else {
                updated = "-" + current
            }
            field.text = updated
            parent.text = updated
            parent.onTextChange(updated)
        }

        @objc func insertDecimalPoint() {
            guard let field = textField else { return }
            let current = field.text ?? ""
            if current.contains(".") || current.contains(",") { return }
            let updated = current.isEmpty ? "0." : (current == "-" ? "-0." : current + ".")
            field.text = updated
            parent.text = updated
            parent.onTextChange(updated)
        }

        @objc func cancelTapped() {
            endedViaExplicitAction = true
            forceSyncText = true
            parent.onCancel()
            textField?.resignFirstResponder()
        }

        @objc func doneTapped() {
            attemptCommit(resignIfValid: true)
        }

        private func attemptCommit(resignIfValid: Bool) {
            let succeeded = parent.onCommit()
            if succeeded && resignIfValid {
                endedViaExplicitAction = true
                forceSyncText = true
                textField?.resignFirstResponder()
            }
        }
    }
}

/// UIKit-backed stepper button with single tap + long-press continuous repeat.
/// Properly cancels on ScrollView drag (`touchCancel`) so scrolling never triggers stray steps.
private struct ReaderStepperRepeatButton: UIViewRepresentable {
    let systemImage: String
    let isEnabled: Bool
    let tintColor: UIColor
    let disabledTintColor: UIColor
    let accessibilityLabelText: String
    let accessibilityValueText: String
    let onStep: () -> Void
    let onHoldStateChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        button.setImage(UIImage(systemName: systemImage, withConfiguration: config), for: .normal)
        button.addTarget(context.coordinator, action: #selector(Coordinator.touchDown), for: .touchDown)
        button.addTarget(context.coordinator, action: #selector(Coordinator.touchUpInside), for: .touchUpInside)
        button.addTarget(context.coordinator, action: #selector(Coordinator.touchCancelled), for: [.touchUpOutside, .touchCancel])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.parent = self
        button.isEnabled = isEnabled
        button.tintColor = isEnabled ? tintColor : disabledTintColor
        button.accessibilityLabel = accessibilityLabelText
        button.accessibilityValue = accessibilityValueText
        if !isEnabled {
            context.coordinator.stopRepeating(notifyEnd: false)
        }
    }

    static func dismantleUIView(_ button: UIButton, coordinator: Coordinator) {
        coordinator.stopRepeating(notifyEnd: true)
    }

    final class Coordinator: NSObject {
        var parent: ReaderStepperRepeatButton
        private var delayTimer: Timer?
        private var repeatTimer: Timer?
        private var didRepeat = false
        private var isHolding = false

        init(_ parent: ReaderStepperRepeatButton) {
            self.parent = parent
        }

        @objc func touchDown() {
            guard parent.isEnabled else { return }
            stopRepeating(notifyEnd: false)
            didRepeat = false
            isHolding = true
            parent.onHoldStateChanged(true)
            delayTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                guard let self, self.isHolding, self.parent.isEnabled else { return }
                self.didRepeat = true
                self.parent.onStep()
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                    guard let self, self.isHolding, self.parent.isEnabled else {
                        self?.stopRepeating(notifyEnd: true)
                        return
                    }
                    self.parent.onStep()
                }
            }
        }

        @objc func touchUpInside() {
            let shouldFireSingleTap = !didRepeat && parent.isEnabled
            stopRepeating(notifyEnd: false)
            if shouldFireSingleTap {
                parent.onStep()
            }
            parent.onHoldStateChanged(false)
        }

        @objc func touchCancelled() {
            stopRepeating(notifyEnd: true)
        }

        func stopRepeating(notifyEnd: Bool) {
            delayTimer?.invalidate()
            delayTimer = nil
            repeatTimer?.invalidate()
            repeatTimer = nil
            let wasHolding = isHolding
            isHolding = false
            if notifyEnd && wasHolding {
                parent.onHoldStateChanged(false)
            }
        }
    }
}

/// Unified inline direct-edit numeric stepper row:
/// `Parameter Name   [Editable Value]   [ − | ＋ ]`
/// Minimum 44×44 touch targets, monospaced digits, single-tap & long-press repeat,
/// inline numeric keyboard with validation hints (no second expanded panel).
struct ReaderTypographyStepperRow: View {
    let title: String
    let value: Double
    var displayValue: Double? = nil
    let range: ClosedRange<Double>
    let step: Double
    let onCommit: (Double) -> Void
    let onEditingChanged: (Bool) -> Void
    var accessibilityLabelText: String? = nil
    var customInputRange: ClosedRange<Double>? = nil
    var allowsDecimal: Bool = false
    var subtitle: String? = nil
    var inputCoordinator: ReaderNumericInputCoordinator? = nil
    var fieldID: String? = nil
    var onGuideChange: ((Bool) -> Void)? = nil
    var constraintHint: String? = nil
    var resetValue: Double? = nil
    var resetTitle: String = "归零"
    var resetAccessibilityIdentifier: String? = nil
    var isDisabled: Bool = false
    var useSystemFormStyle: Bool = false

    @State private var editText: String = ""
    @State private var isFieldFocused: Bool = false
    @State private var preEditValue: Double = 0
    @State private var validationMessage: String? = nil
    @State private var guideHideTask: Task<Void, Never>? = nil

    private var effectiveAllowsDecimal: Bool {
        allowsDecimal || step < 1.0
    }

    private var effectiveInputRange: ClosedRange<Double> {
        customInputRange ?? range
    }

    private var allowsNegative: Bool {
        effectiveInputRange.lowerBound < 0 || range.lowerBound < 0
    }

    private var resolvedFieldID: String {
        fieldID ?? "reader.typography.field.\(title)"
    }

    private var effectiveValue: Double {
        displayValue ?? value
    }

    private var canDecrease: Bool {
        !isDisabled && effectiveValue > range.lowerBound + 0.0001
    }

    private var canIncrease: Bool {
        !isDisabled && effectiveValue < range.upperBound - 0.0001
    }

    private var showsResetButton: Bool {
        guard !isDisabled, let resetValue else { return false }
        return abs(effectiveValue - resetValue) > 0.001
    }

    private var resetButtonTint: Color {
        if useSystemFormStyle { return .accentColor }
        if AppSkinLayout.active.readerSettings.isInk { return InkReader.accent }
        return ReaderSettingsStyle.accent
    }

    private var valueText: String {
        ReaderNumericInputValidator.format(effectiveValue, allowsDecimal: effectiveAllowsDecimal)
    }

    private var titleTint: Color {
        if useSystemFormStyle { return isDisabled ? .secondary : .primary }
        if AppSkinLayout.active.readerSettings.isInk {
            return isDisabled ? InkReader.tertiary : InkReader.text
        }
        return ReadingChromeStyle.onChrome(isDisabled ? 0.42 : 0.92)
    }

    private var subtitleTint: Color {
        if useSystemFormStyle { return .secondary }
        if AppSkinLayout.active.readerSettings.isInk {
            return InkReader.secondary
        }
        return ReadingChromeStyle.onChrome(0.54)
    }

    private var valueBoxBackground: Color {
        if useSystemFormStyle {
            return isFieldFocused ? Color.accentColor.opacity(0.14) : Color(.secondarySystemFill)
        }
        if AppSkinLayout.active.readerSettings.isInk {
            return isFieldFocused ? InkReader.accent.opacity(0.14) : InkReader.fill
        }
        return ReadingChromeStyle.onChrome(isFieldFocused ? 0.16 : 0.08)
    }

    private var valueBoxBorder: Color {
        if validationMessage != nil { return Color.red.opacity(0.85) }
        if isFieldFocused { return useSystemFormStyle ? Color.accentColor : ReaderSettingsStyle.accent }
        return Color.clear
    }

    private var valueTextUIColor: UIColor {
        if useSystemFormStyle {
            return isDisabled ? .secondaryLabel : .label
        }
        if AppSkinLayout.active.readerSettings.isInk {
            return UIColor(isDisabled ? InkReader.tertiary : InkReader.text)
        }
        return UIColor(ReadingChromeStyle.onChrome(isDisabled ? 0.40 : 0.90))
    }

    private var stepperBackground: Color {
        if useSystemFormStyle { return Color(.secondarySystemFill) }
        if AppSkinLayout.active.readerSettings.isInk {
            return InkReader.fillStrong
        }
        return Color.white.opacity(0.14)
    }

    private var stepperIconUIColor: UIColor {
        if useSystemFormStyle { return .label }
        if AppSkinLayout.active.readerSettings.isInk {
            return UIColor(InkReader.text)
        }
        return .white
    }

    private var stepperDisabledIconUIColor: UIColor {
        stepperIconUIColor.withAlphaComponent(0.25)
    }

    private var stepperDividerTint: Color {
        if useSystemFormStyle { return Color(.separator) }
        if AppSkinLayout.active.readerSettings.isInk {
            return InkReader.hairline
        }
        return Color.white.opacity(0.16)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .appChromeFont(size: 15, weight: .regular)
                        .foregroundStyle(titleTint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .appChromeFont(size: 11.5, weight: .regular)
                            .foregroundStyle(subtitleTint)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 6)

                if showsResetButton, let resetValue {
                    Button {
                        handleReset(to: resetValue)
                    } label: {
                        Text(resetTitle)
                            .appChromeFont(size: 12, weight: .medium)
                            .foregroundStyle(resetButtonTint)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 30)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(resetButtonTint.opacity(0.14))
                            )
                            .frame(minWidth: 40, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("恢复\(accessibilityLabelText ?? title)为\(ReaderNumericInputValidator.format(resetValue, allowsDecimal: effectiveAllowsDecimal))")
                    .accessibilityIdentifier(resetAccessibilityIdentifier ?? "reader.typography.reset.\(title)")
                }

                // Inline direct-edit value box (min 44pt touch height, 58pt width)
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(valueBoxBackground)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(valueBoxBorder, lineWidth: 1.2)
                    ReaderInlineNumericTextField(
                        text: $editText,
                        allowsNegative: allowsNegative,
                        allowsDecimal: effectiveAllowsDecimal,
                        isDisabled: isDisabled,
                        textColor: valueTextUIColor,
                        tintColor: UIColor(useSystemFormStyle ? Color.accentColor : ReaderSettingsStyle.accent),
                        accessibilityLabelText: "\(accessibilityLabelText ?? title)数值",
                        accessibilityIdentifierText: "reader.typography.value.\(title)",
                        onBeginEditing: handleBeginEditing,
                        onTextChange: handleTextChange,
                        onCommit: { handleCommitFromUser(keepFocusOnError: true) },
                        onCancel: handleCancel,
                        onEndEditingWithoutAction: handleBlurEndEditing
                    )
                    .padding(.horizontal, 6)
                }
                .frame(minWidth: 58, maxWidth: 68, minHeight: 44, maxHeight: 44)
                .opacity(isDisabled ? 0.65 : 1)

                // [ − | ＋ ] continuous-repeat stepper capsule
                HStack(spacing: 0) {
                    ReaderStepperRepeatButton(
                        systemImage: "minus",
                        isEnabled: canDecrease,
                        tintColor: stepperIconUIColor,
                        disabledTintColor: stepperDisabledIconUIColor,
                        accessibilityLabelText: "减少\(accessibilityLabelText ?? title)",
                        accessibilityValueText: valueText,
                        onStep: { adjust(by: -step) },
                        onHoldStateChanged: handleStepperHoldChanged
                    )
                    .frame(width: 44, height: 44)

                    Rectangle()
                        .fill(stepperDividerTint)
                        .frame(width: 0.5, height: 18)

                    ReaderStepperRepeatButton(
                        systemImage: "plus",
                        isEnabled: canIncrease,
                        tintColor: stepperIconUIColor,
                        disabledTintColor: stepperDisabledIconUIColor,
                        accessibilityLabelText: "增加\(accessibilityLabelText ?? title)",
                        accessibilityValueText: valueText,
                        onStep: { adjust(by: step) },
                        onHoldStateChanged: handleStepperHoldChanged
                    )
                    .frame(width: 44, height: 44)
                }
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(stepperBackground)
                )
                .opacity(isDisabled ? 0.55 : 1)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())

            if let validationMessage {
                Text(validationMessage)
                    .appChromeFont(size: 11.5, weight: .medium)
                    .foregroundStyle(Color.red.opacity(0.92))
                    .lineLimit(1)
                    .padding(.bottom, 4)
                    .accessibilityIdentifier("reader.typography.validationError.\(title)")
            } else if let constraintHint, !constraintHint.isEmpty {
                Text(constraintHint)
                    .appChromeFont(size: 11.5, weight: .regular)
                    .foregroundStyle(subtitleTint)
                    .lineLimit(1)
                    .padding(.bottom, 4)
                    .accessibilityIdentifier("reader.typography.constraintHint.\(title)")
            }
        }
        .onAppear {
            editText = valueText
        }
        .onChangeCompat(of: effectiveValue) { newValue in
            if !isFieldFocused {
                editText = ReaderNumericInputValidator.format(newValue, allowsDecimal: effectiveAllowsDecimal)
                validationMessage = nil
            }
        }
        .onDisappear {
            guideHideTask?.cancel()
            inputCoordinator?.unregister(id: resolvedFieldID)
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(valueText)
    }

    private func handleBeginEditing() {
        isFieldFocused = true
        preEditValue = value
        editText = valueText
        validationMessage = nil
        onEditingChanged(true)
        onGuideChange?(true)
        inputCoordinator?.register(
            id: resolvedFieldID,
            commit: { handleCommitFromUser(keepFocusOnError: true) },
            cancel: { handleCancel() }
        )
    }

    private func handleTextChange(_ raw: String) {
        if ReaderNumericInputValidator.isPartialInput(raw, allowsNegative: allowsNegative, allowsDecimal: effectiveAllowsDecimal) {
            validationMessage = nil
            return
        }
        switch ReaderNumericInputValidator.parseAndValidate(
            raw,
            inputRange: effectiveInputRange,
            allowsDecimal: effectiveAllowsDecimal
        ) {
        case .success(let valid):
            validationMessage = nil
            if abs(valid - effectiveValue) > 1e-6 {
                onCommit(valid)
            }
        case .failure(let error):
            validationMessage = error.message
        }
    }

    private func handleCommitFromUser(keepFocusOnError: Bool) -> Bool {
        switch ReaderNumericInputValidator.parseAndValidate(
            editText,
            inputRange: effectiveInputRange,
            allowsDecimal: effectiveAllowsDecimal
        ) {
        case .success(let valid):
            validationMessage = nil
            if abs(valid - effectiveValue) > 1e-6 {
                AppHaptics.light()
                onCommit(valid)
            }
            editText = ReaderNumericInputValidator.format(valid, allowsDecimal: effectiveAllowsDecimal)
            isFieldFocused = false
            inputCoordinator?.unregister(id: resolvedFieldID)
            onEditingChanged(false)
            scheduleGuideDismiss()
            return true
        case .failure(let error):
            validationMessage = error.message
            if !keepFocusOnError {
                revertToPreEdit()
            }
            return false
        }
    }

    private func handleCancel() {
        revertToPreEdit()
        isFieldFocused = false
        inputCoordinator?.unregister(id: resolvedFieldID)
        onEditingChanged(false)
        onGuideChange?(false)
    }

    private func handleBlurEndEditing() {
        guard isFieldFocused else { return }
        isFieldFocused = false
        inputCoordinator?.unregister(id: resolvedFieldID)
        switch ReaderNumericInputValidator.parseAndValidate(
            editText,
            inputRange: effectiveInputRange,
            allowsDecimal: effectiveAllowsDecimal
        ) {
        case .success(let valid):
            validationMessage = nil
            if abs(valid - effectiveValue) > 1e-6 {
                onCommit(valid)
            }
            editText = ReaderNumericInputValidator.format(valid, allowsDecimal: effectiveAllowsDecimal)
        case .failure:
            revertToPreEdit()
        }
        onEditingChanged(false)
        scheduleGuideDismiss()
    }

    private func revertToPreEdit() {
        validationMessage = nil
        if abs(preEditValue - value) > 1e-6 {
            onCommit(preEditValue)
        }
        let formattedSource = displayValue != nil ? max(preEditValue, range.lowerBound) : preEditValue
        editText = ReaderNumericInputValidator.format(formattedSource, allowsDecimal: effectiveAllowsDecimal)
    }

    private func handleStepperHoldChanged(_ holding: Bool) {
        if holding {
            guideHideTask?.cancel()
            onEditingChanged(true)
            onGuideChange?(true)
        } else {
            onEditingChanged(false)
            scheduleGuideDismiss()
        }
    }

    private func scheduleGuideDismiss() {
        guideHideTask?.cancel()
        guard let onGuideChange else { return }
        guideHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            onGuideChange(false)
        }
    }

    private func handleReset(to target: Double) {
        guard !isDisabled else { return }
        if isFieldFocused {
            isFieldFocused = false
            inputCoordinator?.unregister(id: resolvedFieldID)
            #if canImport(UIKit)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            #endif
            onEditingChanged(false)
        }
        let cleanTarget = abs(target) < 1e-6 ? 0 : target
        AppHaptics.light()
        validationMessage = nil
        onCommit(cleanTarget)
        editText = ReaderNumericInputValidator.format(cleanTarget, allowsDecimal: effectiveAllowsDecimal)
        guideHideTask?.cancel()
        onGuideChange?(true)
        scheduleGuideDismiss()
    }

    private func adjust(by delta: Double) {
        guard !isDisabled else { return }
        if isFieldFocused {
            // If user taps -/+ while editing, commit or clear focus cleanly
            _ = handleCommitFromUser(keepFocusOnError: false)
        }
        let next = ReaderNumericInputValidator.stepValue(
            effectiveValue,
            delta: delta,
            stepRange: range,
            inputRange: effectiveInputRange,
            step: step,
            allowsDecimal: effectiveAllowsDecimal
        )
        guard abs(next - effectiveValue) > 1e-6 else { return }
        AppHaptics.light()
        validationMessage = nil
        onCommit(next)
        editText = ReaderNumericInputValidator.format(next, allowsDecimal: effectiveAllowsDecimal)
        guideHideTask?.cancel()
        onGuideChange?(true)
        scheduleGuideDismiss()
    }
}

/// Native slider arbitration lets a vertical scroll cancel the control's touch.
/// Keep the thumb local to UIKit so expensive text previews cannot stall it.
private struct ReaderSettingsNativeSlider: UIViewRepresentable {
    let value: Double
    let isEnabled: Bool
    let onChange: (Double) -> Void
    let accessibilityLabelText: String
    let accessibilityValueText: String
    let previewInterval: TimeInterval
    let onEditingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// 新版圆钮：白色实心圆 + 柔和投影。
    private static let inkThumb: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 30)).image { context in
        let rect = CGRect(x: 4, y: 3, width: 22, height: 22)
        context.cgContext.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3,
                                    color: UIColor.black.withAlphaComponent(0.35).cgColor)
        UIColor.white.setFill()
        context.cgContext.fillEllipse(in: rect)
    }

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.minimumTrackTintColor = UIColor(ReadingChromeStyle.accent)
        slider.maximumTrackTintColor = AppSkinLayout.active.readerSettings.isInk
            ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.34)
        let thumb = AppSkinLayout.active.readerSettings.isInk ? Self.inkThumb : UIGraphicsImageRenderer(size: CGSize(width: 34, height: 34)).image { context in
            let rect = CGRect(x: 1, y: 1, width: 32, height: 32)
            UIColor(white: 0.33, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: rect)
            UIColor.white.withAlphaComponent(0.15).setStroke()
            context.cgContext.strokeEllipse(in: rect)
        }
        slider.setThumbImage(thumb, for: .normal)
        slider.setThumbImage(thumb, for: .highlighted)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.began(_:)), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.parent = self
        let enabled = context.environment.isEnabled && isEnabled
        slider.isEnabled = enabled
        slider.alpha = enabled ? 1.0 : 0.45
        if !enabled && context.coordinator.isEditing {
            context.coordinator.isEditing = false
            onEditingChanged(false)
        }
        if !context.coordinator.isEditing { slider.value = Float(min(max(value, 0), 1)) }
        slider.accessibilityLabel = accessibilityLabelText
        slider.accessibilityValue = accessibilityValueText
    }

    static func dismantleUIView(_ slider: UISlider, coordinator: Coordinator) {
        coordinator.ended(slider)
    }

    final class Coordinator: NSObject {
        var parent: ReaderSettingsNativeSlider
        var isEditing = false
        private var lastPreviewTime: TimeInterval = 0
        init(_ parent: ReaderSettingsNativeSlider) { self.parent = parent }

        @objc func began(_ slider: UISlider) {
            guard slider.isEnabled, !isEditing else { return }
            isEditing = true
            lastPreviewTime = 0
            parent.onEditingChanged(true)
        }

        @objc func changed(_ slider: UISlider) {
            guard slider.isEnabled else { return }
            // VoiceOver changes arrive without a touch and commit immediately.
            let now = ProcessInfo.processInfo.systemUptime
            if !isEditing || parent.previewInterval == 0 || now - lastPreviewTime >= parent.previewInterval {
                lastPreviewTime = now
                parent.onChange(Double(slider.value))
            }
        }

        @objc func ended(_ slider: UISlider) {
            guard isEditing else { return }
            isEditing = false
            if slider.isEnabled {
                parent.onChange(Double(slider.value))
            }
            parent.onEditingChanged(false)
        }
    }
}

struct ReaderSettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.46),
                        ReadingChromeStyle.onChrome(0.04),
                        Color.black.opacity(0.22)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(height: 1)
    }
}

struct ReaderSettingsVerticalDivider: View {
    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.52),
                        ReadingChromeStyle.subtleFill,
                        Color.black.opacity(0.34)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: 1)
    }
}

enum ReaderSettingsStyle {
    /// 计算属性：皮肤切换后要读到新值（存储属性会冻结在第一次读取时）。
    static var accent: Color { ReadingChromeStyle.accent }

    /// 新版面板本身是墨玻璃卡片，内容不再铺实色底。
    static var panelBackground: Color {
        Color.skin(.readerPanelBackground)
    }

    static var controlBackground: Color {
        Color.skin(.readerPanelControl)
    }

    static var controlChromeBackground: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.28, green: 0.28, blue: 0.28),
                Color(red: 0.19, green: 0.19, blue: 0.19)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var accentGradient: Color {
        accent
    }

    static var thumbGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.38, green: 0.38, blue: 0.38),
                Color(red: 0.24, green: 0.24, blue: 0.24)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

struct ReaderThemeTextureView: View {
    let theme: ReaderThemeOption
    var isThumbnail = false

    var body: some View {
        let library = ReaderAppearanceLibrary.shared
        if let image = isThumbnail ? library.thumbnailImage(for: theme) : library.image(for: theme) {
            ReaderBackgroundImage(image: Image(uiImage: image),
                                  style: theme.backgroundStyle ?? (theme.shouldTileImage ? .tile : .fill))
        }
    }
}

struct ReaderBackgroundImage: View {
    let image: Image
    let style: ReaderBackgroundStyle

    var body: some View {
        GeometryReader { proxy in
            switch style {
            case .tile:
                image
                    .resizable(resizingMode: .tile)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            case .fill:
                image
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            case .stretch:
                image.resizable().frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    @ViewBuilder
    func readerPersistentOverlaysHidden(_ hidden: Bool) -> some View {
        if #available(iOS 16.0, *) {
            persistentSystemOverlays(hidden ? .hidden : .visible)
        } else {
            self
        }
    }

}

struct ReaderToolbarActionButton: View {
    let title: String
    var assetName: String? = nil
    var systemImage: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if let assetName {
                        Image(assetName)
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 22, height: 22)
                    } else if let systemImage {
                        Image(systemName: systemImage)
                            .appChromeFont(size: 21, weight: .regular)
                            .frame(width: 24, height: 24)
                    }
                }
                .frame(width: 32, height: 32)

                Text(title)
                    .appChromeFont(size: 12, weight: .regular)
            }
            .foregroundStyle(ReadingChromeStyle.onChrome(0.85))
            .frame(maxWidth: .infinity, minHeight: 66)
        }
        .buttonStyle(ReaderToolbarButtonStyle())
    }
}

struct ReaderToolbarTextButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .appChromeFont(size: 15, weight: isSelected ? .medium : .regular)
                .foregroundStyle(isSelected ? ReaderSettingsStyle.accent : ReadingChromeStyle.onChrome(0.58))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(ReaderSettingsStyle.accent.opacity(isSelected ? 0.08 : 0))
        }.buttonStyle(ReaderToolbarButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 排版面板顶部分段：正文 / 标题 / 页眉 / 页脚。
enum ReaderTypographySection: String, CaseIterable, Identifiable {
    case body
    case title
    case header
    case footer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .body: return "正文"
        case .title: return "标题"
        case .header: return "页眉"
        case .footer: return "页脚"
        }
    }
}

struct ReaderTypographySectionPicker: View {
    @Binding var selection: ReaderTypographySection
    @Environment(\.colorScheme) private var inheritedScheme

    var body: some View {
        Picker("排版分区", selection: $selection) {
            ForEach(ReaderTypographySection.allCases) { section in
                Text(section.title).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("reader.typography.sectionPicker")
        .environment(\.colorScheme, AppSkinBehavior.active.readerFollowsThemeColorScheme ? inheritedScheme : .dark)
    }
}

/// iOS 15-compatible wrapping horizontal chip container for footer multi-select toggles.
private struct ReaderFlowChipItem: Identifiable {
    let id: String
    let title: String
    let isSelected: Bool
    let accessibilityID: String
    let onToggle: () -> Void
}

private struct ReaderFlowChipHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ReaderFlowChipContainer: View {
    let items: [ReaderFlowChipItem]
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    @State private var measuredHeight: CGFloat = 44

    var body: some View {
        GeometryReader { geometry in
            generateContent(in: geometry.size.width)
                .background(
                    GeometryReader { contentGeo in
                        Color.clear.preference(key: ReaderFlowChipHeightKey.self, value: contentGeo.size.height)
                    }
                )
        }
        .frame(height: max(measuredHeight, 44))
        .onPreferenceChange(ReaderFlowChipHeightKey.self) { height in
            if height > 0, abs(height - measuredHeight) > 0.5 {
                measuredHeight = height
            }
        }
    }

    private func generateContent(in availableWidth: CGFloat) -> some View {
        var width: CGFloat = 0
        var height: CGFloat = 0
        let maxWidth = max(availableWidth, 120)

        return ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                chipButton(item)
                    .padding(.trailing, horizontalSpacing)
                    .padding(.bottom, verticalSpacing)
                    .alignmentGuide(.leading) { dimension in
                        if abs(width - dimension.width) > maxWidth {
                            width = 0
                            height -= dimension.height
                        }
                        let result = width
                        if index == items.count - 1 {
                            width = 0
                        } else {
                            width -= dimension.width
                        }
                        return result
                    }
                    .alignmentGuide(.top) { _ in
                        let result = height
                        if index == items.count - 1 {
                            height = 0
                        }
                        return result
                    }
            }
        }
    }

    private func chipButton(_ item: ReaderFlowChipItem) -> some View {
        let accent = ReaderSettingsStyle.accent
        let isInk = AppSkinLayout.active.readerSettings.isInk
        let unselectedFill = isInk ? InkReader.fill : ReadingChromeStyle.wellFill
        let unselectedText = isInk ? InkReader.text.opacity(0.82) : ReadingChromeStyle.onChrome(0.78)
        return Button {
            AppHaptics.selection()
            item.onToggle()
        } label: {
            HStack(spacing: 5) {
                if item.isSelected {
                    Image(systemName: "checkmark")
                        .appChromeFont(size: 11, weight: .bold)
                }
                Text(item.title)
                    .appChromeFont(size: 13.5, weight: item.isSelected ? .semibold : .regular)
                    .lineLimit(1)
            }
            .foregroundStyle(item.isSelected ? accent : unselectedText)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(
                Capsule(style: .continuous)
                    .fill(item.isSelected ? accent.opacity(0.15) : unselectedFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(item.isSelected ? accent.opacity(0.65) : Color.clear, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .accessibilityIdentifier(item.accessibilityID)
    }
}

/// Unified 4-tab draft controls for the typography editor (`正文` / `标题` / `页眉` / `页脚`).
/// Edits `draft` exclusively — never mutates persisted preferences directly.
struct ReaderTypographyDraftControls: View {
    @Binding var draft: ReaderLayoutPreferences
    let section: ReaderTypographySection
    let theme: ReaderThemeOption
    let preferences: ReaderPreferencesStore
    var bookID: String? = nil
    var allowsDialogueHighlight: Bool = true
    var showDialogueHighlight: Bool = true
    var availableBodyHeight: CGFloat? = nil
    var referenceViewportSize: CGSize = CGSize(width: 390, height: 844)
    var referenceSafeAreaInsets: UIEdgeInsets = .zero
    var allowsDoubleColumn: Bool = false
    var isScrollMode: Bool = false
    @ObservedObject var inputCoordinator: ReaderNumericInputCoordinator
    var onAdjustingGuide: (ReaderPreviewGuideKind?) -> Void = { _ in }

    @Environment(\.colorScheme) private var inheritedScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var paywallFeature: PremiumFeature?
    @State private var premiumMessage: String?

    private var groupCardBackground: Color {
        if AppSkinLayout.active.readerSettings.isInk {
            return InkReader.fill
        }
        return ReadingChromeStyle.onChrome(0.05)
    }

    private var anyFooterItemEnabled: Bool {
        draft.showTime || draft.showBatteryView || draft.showBatteryLabel
            || draft.showChapterProgress || draft.showBookProgress
    }

    private var computedTitleFontSizePt: Int {
        let bodySize = CGFloat(draft.fontSize)
        let standard = MTSKChapterTitleStyle.standard
        let resolved = max(
            (bodySize * MTSKChapterTitleBlock.scale).rounded()
                + CGFloat(draft.titleFontSizeOffset - standard.sizeOffset) * MTSKChapterTitleStyle.pointsPerSizeStep,
            bodySize
        )
        return Int(resolved.rounded())
    }

    private var bodyMarginRanges: (top: ClosedRange<Double>, bottom: ClosedRange<Double>) {
        ReaderViewportLayout.effectiveBodyMarginRanges(
            for: draft,
            viewportSize: referenceViewportSize,
            safeAreaInsets: referenceSafeAreaInsets,
            allowsDoubleColumn: allowsDoubleColumn,
            isScroll: isScrollMode
        )
    }

    private var bodyTopMarginConstraintHint: String? {
        let lower = bodyMarginRanges.top.lowerBound
        if draft.topMargin < lower - 0.001 {
            return "已保留跨设备偏移，当前设备下限为 \(Int(lower.rounded()))（已贴边）"
        }
        return nil
    }

    private var bodyBottomMarginConstraintHint: String? {
        let lower = bodyMarginRanges.bottom.lowerBound
        if draft.bottomMargin < lower - 0.001 {
            return "已保留跨设备偏移，当前设备下限为 \(Int(lower.rounded()))（已贴边）"
        }
        return nil
    }

    private var headerTopRange: ClosedRange<Double> {
        ReaderViewportLayout.effectiveTitleTopRange(safeAreaTop: referenceSafeAreaInsets.top)
    }

    private var footerBottomRange: ClosedRange<Double> {
        ReaderViewportLayout.effectiveFooterBottomRange(safeAreaBottom: referenceSafeAreaInsets.bottom)
    }

    private var headerTopConstraintHint: String? {
        if draft.widgetTitleTop < headerTopRange.lowerBound - 0.001 {
            return "已保留跨设备偏移，当前设备下限为 \(Int(headerTopRange.lowerBound.rounded()))（已贴边）"
        }
        return nil
    }

    private var footerBottomConstraintHint: String? {
        if draft.widgetBottom < footerBottomRange.lowerBound - 0.001 {
            return "已保留跨设备偏移，当前设备下限为 \(Int(footerBottomRange.lowerBound.rounded()))（已贴边）"
        }
        return nil
    }

    private var referenceViewportLayout: ReaderViewportLayout {
        let resolvedSize = CGSize(
            width: referenceViewportSize.width.isFinite && referenceViewportSize.width > 0 ? referenceViewportSize.width : 390,
            height: referenceViewportSize.height.isFinite && referenceViewportSize.height > 0 ? referenceViewportSize.height : 844
        )
        return ReaderViewportLayout.make(
            for: draft,
            bounds: CGRect(origin: .zero, size: resolvedSize),
            safeAreaInsets: referenceSafeAreaInsets,
            allowsDoubleColumn: allowsDoubleColumn,
            isScroll: isScrollMode
        )
    }

    private var titleTopSpacingRanges: (step: ClosedRange<Double>, input: ClosedRange<Double>) {
        ReaderViewportLayout.effectiveTitleTopSpacingRanges(
            for: referenceViewportLayout,
            isScroll: isScrollMode
        )
    }

    private var titleSpacingConstraintHints: (top: String?, bottom: String?) {
        let referenceLayout = referenceViewportLayout
        let titleTopRanges = titleTopSpacingRanges
        let effectiveAvailableHeight: CGFloat
        if isScrollMode {
            effectiveAvailableHeight = (availableBodyHeight.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
                ?? referenceLayout.titleSpacingReferenceHeight
        } else {
            effectiveAvailableHeight = referenceLayout.titleSpacingReferenceHeight
        }
        let maxNegativeTop = isScrollMode ? 0 : referenceLayout.maxTitleUpwardShift
        let maxTotal = effectiveAvailableHeight > 0 ? Int(max(0, (effectiveAvailableHeight * 0.45).rounded(.down))) : 0
        let safeSpacings = ReaderTypographyLimits.safeTitleSpacings(
            top: draft.titleTopSpacing,
            bottom: draft.titleBottomSpacing,
            availableHeight: effectiveAvailableHeight > 0 ? effectiveAvailableHeight : nil,
            maxNegativeTopSpacing: maxNegativeTop
        )
        let topHint: String?
        if draft.titleTopSpacing < 0 {
            if isScrollMode {
                topHint = "连续滚动模式下负上间距不生效，当前实际生效 0（已保留原设置）"
            } else if draft.titleTopSpacing < titleTopRanges.step.lowerBound - 0.001 {
                topHint = "已保留跨设备设置 \(Int(draft.titleTopSpacing.rounded()))，当前页面下限为 \(Int(titleTopRanges.step.lowerBound.rounded()))（已贴顶）"
            } else {
                topHint = nil
            }
        } else if effectiveAvailableHeight > 0, Double(safeSpacings.top) < draft.titleTopSpacing - 0.5 {
            topHint = "当前页面实际生效约 \(Int(safeSpacings.top.rounded()))（正留白合计上限约 \(maxTotal)）"
        } else {
            topHint = nil
        }
        let bottomHint = effectiveAvailableHeight > 0 && Double(safeSpacings.bottom) < draft.titleBottomSpacing - 0.5
            ? "当前页面实际生效约 \(Int(safeSpacings.bottom.rounded()))（正留白合计上限约 \(maxTotal)）"
            : nil
        return (topHint, bottomHint)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch section {
            case .body:
                bodySection
            case .title:
                titleSection
            case .header:
                headerSection
            case .footer:
                footerSection
            }
        }
        .environment(\.colorScheme, AppSkinBehavior.active.readerFollowsThemeColorScheme ? inheritedScheme : .dark)
        .premiumPaywallSheet(feature: $paywallFeature)
        .alert("对话高亮", isPresented: Binding(get: { premiumMessage != nil }, set: { if !$0 { premiumMessage = nil } })) {
            Button("确定", role: .cancel) { premiumMessage = nil }
        } message: { Text(premiumMessage ?? "") }
    }

    // MARK: - Body Tab

    @ViewBuilder
    private var bodySection: some View {
        sectionHeader("排版算法")
        typesetStylePicker

        sectionHeader("正文对齐")
        Picker("正文对齐", selection: $draft.alignmentRaw) {
            Text("左对齐").tag(0)
            Text("居中").tag(1)
            Text("右对齐").tag(2)
            Text("两端对齐").tag(3)
        }
        .pickerStyle(.segmented)
        .padding(.bottom, 10)
        .accessibilityIdentifier("reader.typography.bodyAlignment")

        Group {
            draftRow("字号", value: draft.fontSize, range: ReaderTypographyLimits.fontSize, step: 1, id: "body.fontSize") {
                draft.fontSize = $0
            }
            draftRow(
                "字重",
                value: draft.fontWeight,
                range: ReaderTypographyLimits.fontWeight,
                step: 1,
                subtitle: ReaderFontWeightResolver.weightDescription(for: draft.fontWeight),
                id: "body.fontWeight"
            ) {
                draft.fontWeight = $0
            }
            draftRow("行距", value: draft.lineSpacing, range: ReaderTypographyLimits.lineSpacing, step: 1, id: "body.lineSpacing") {
                draft.lineSpacing = $0
            }
            draftRow("段距", value: draft.paragraphSpacing, range: ReaderTypographyLimits.paragraphSpacing, step: 1, id: "body.paragraphSpacing") {
                draft.paragraphSpacing = $0
            }
            draftRow(
                "字距",
                value: draft.wordSpacing,
                range: ReaderTypographyLimits.wordSpacing,
                step: 0.5,
                allowsDecimal: true,
                id: "body.wordSpacing"
            ) {
                draft.wordSpacing = $0
            }
            draftRow("首行缩进", value: draft.headIndentCharacters, range: ReaderTypographyLimits.headIndentCharacters, step: 1, id: "body.headIndent") {
                draft.headIndentCharacters = $0
            }
        }

        Group {
            draftRow(
                "左右边距",
                value: draft.horizontalPadding,
                range: ReaderTypographyLimits.horizontalPadding,
                step: 2,
                guide: .horizontalMargin,
                id: "body.horizontalPadding"
            ) {
                draft.horizontalPadding = $0
            }
            draftRow(
                "上边距",
                value: draft.topMargin,
                range: bodyMarginRanges.top,
                step: 1,
                customInputRange: bodyMarginRanges.top,
                constraintHint: bodyTopMarginConstraintHint,
                guide: .topMargin,
                resetValue: 0,
                resetAccessibilityIdentifier: "reader.body.topMargin.reset",
                id: "body.topMargin"
            ) {
                draft.topMargin = $0
                draft.verticalPadding = $0
            }
            draftRow(
                "下边距",
                value: draft.bottomMargin,
                range: bodyMarginRanges.bottom,
                step: 1,
                customInputRange: bodyMarginRanges.bottom,
                constraintHint: bodyBottomMarginConstraintHint,
                guide: .bottomMargin,
                resetValue: 0,
                resetAccessibilityIdentifier: "reader.body.bottomMargin.reset",
                id: "body.bottomMargin"
            ) {
                draft.bottomMargin = $0
            }
        }

        if showDialogueHighlight, let bookID {
            if allowsDialogueHighlight {
                sectionHeader("对话高亮")
                ReaderDialogueHighlightControls(preferences: preferences, bookID: bookID, theme: theme)
                Text("对话高亮修改后立即生效，不受「取消」影响")
                    .appChromeFont(size: 11.5)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.54))
                    .padding(.top, 6)
                    .accessibilityIdentifier("reader.dialogueHighlight.immediateNotice")
            } else {
                dialogueHighlightUpgrade
                    .padding(.top, 12)
            }
        }
    }

    // MARK: - Title Tab

    @ViewBuilder
    private var titleSection: some View {
        sectionHeader("标题对齐")
        Picker("标题对齐", selection: $draft.titleAlignmentRaw) {
            Text("靠左").tag(0)
            Text("居中").tag(1)
            Text("靠右").tag(2)
        }
        .pickerStyle(.segmented)
        .padding(.bottom, 10)
        .accessibilityIdentifier("reader.typography.titleAlignment")

        draftRow(
            "相对正文字号",
            value: draft.titleFontSizeOffset,
            range: ReaderTypographyLimits.titleFontSizeOffset,
            step: 1,
            subtitle: "当前实际 \(computedTitleFontSizePt) pt",
            id: "title.fontSizeOffset"
        ) {
            draft.titleFontSizeOffset = $0
        }
        draftRow(
            "标题字重",
            value: draft.titleFontWeight,
            range: ReaderTypographyLimits.titleFontWeight,
            step: 1,
            id: "title.fontWeight"
        ) {
            draft.titleFontWeight = $0
        }
        draftRow(
            "标题行距",
            value: draft.titleLineSpacing,
            range: ReaderTypographyLimits.titleLineSpacing,
            step: 1,
            id: "title.lineSpacing"
        ) {
            draft.titleLineSpacing = $0
        }
        let titleSpacingHints = titleSpacingConstraintHints
        let titleTopRanges = titleTopSpacingRanges
        draftRow(
            "标题上间距",
            value: draft.titleTopSpacing,
            displayValue: max(draft.titleTopSpacing, titleTopRanges.step.lowerBound),
            range: titleTopRanges.step,
            step: ReaderTypographyLimits.titleSpacingStep,
            customInputRange: titleTopRanges.input,
            constraintHint: titleSpacingHints.top,
            guide: .titleTopSpacing,
            id: "title.topSpacing"
        ) {
            draft.titleTopSpacing = $0
        }
        draftRow(
            "标题下间距",
            value: draft.titleBottomSpacing,
            range: ReaderTypographyLimits.titleSpacingSlider,
            step: ReaderTypographyLimits.titleSpacingStep,
            customInputRange: ReaderTypographyLimits.titleSpacingInput,
            constraintHint: titleSpacingHints.bottom,
            guide: .titleBottomSpacing,
            id: "title.bottomSpacing"
        ) {
            draft.titleBottomSpacing = $0
        }
        draftRow(
            "标题字距",
            value: draft.titleWordSpacing,
            range: ReaderTypographyLimits.wordSpacing,
            step: 0.5,
            allowsDecimal: true,
            id: "title.wordSpacing"
        ) {
            draft.titleWordSpacing = $0
        }
    }

    // MARK: - Header Tab

    @ViewBuilder
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle("显示章节标题", isOn: Binding(
                get: { draft.showChapterTitle },
                set: { newValue in
                    withAnimation(reduceMotion ? nil : AppMotion.fast) {
                        draft.showChapterTitle = newValue
                    }
                }
            ))
            .toggleStyle(.switch)
            .tint(ReaderSettingsStyle.accent)
            .appChromeFont(size: 15, weight: .medium)
            .foregroundStyle(ReadingChromeStyle.onChrome(0.92))
            .frame(minHeight: 48)
            .accessibilityIdentifier("reader.pageInfo.showChapterTitle")

            if draft.showChapterTitle {
                ReaderSettingsDivider()

                draftRow(
                    "字号",
                    value: draft.headerFontSize,
                    range: ReaderTypographyLimits.headerFontSize,
                    step: 1,
                    id: "header.fontSize"
                ) {
                    draft.headerFontSize = $0
                }
                draftRow(
                    "字重",
                    value: draft.headerFontWeight,
                    range: ReaderTypographyLimits.headerFontWeight,
                    step: 1,
                    subtitle: ReaderFontWeightResolver.weightDescription(for: draft.headerFontWeight),
                    id: "header.fontWeight"
                ) {
                    draft.headerFontWeight = $0
                }
                draftRow(
                    "上边距",
                    value: draft.widgetTitleTop,
                    range: headerTopRange,
                    step: 1,
                    customInputRange: headerTopRange,
                    subtitle: "相对安全基准（0 为默认）",
                    constraintHint: headerTopConstraintHint,
                    guide: .headerMargins,
                    resetValue: 0,
                    resetAccessibilityIdentifier: "reader.header.widgetTitleTop.reset",
                    id: "header.widgetTitleTop"
                ) {
                    draft.widgetTitleTop = $0
                }

                Toggle("左边距跟随正文", isOn: $draft.headerHorizontalFollowsBody)
                    .toggleStyle(.switch)
                    .tint(ReaderSettingsStyle.accent)
                    .appChromeFont(size: 14.5)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.88))
                    .frame(minHeight: 46)
                    .overlay(alignment: .bottom) { ReaderSettingsDivider() }
                    .accessibilityIdentifier("reader.header.horizontalFollowsBody")

                draftRow(
                    "左边距",
                    value: draft.headerHorizontalFollowsBody ? draft.horizontalPadding : draft.widgetTitleLeft,
                    range: ReaderTypographyLimits.widgetHorizontal,
                    step: 1,
                    subtitle: draft.headerHorizontalFollowsBody ? "跟随正文左右边距" : nil,
                    guide: .headerMargins,
                    isDisabled: draft.headerHorizontalFollowsBody,
                    showsDivider: false,
                    id: "header.widgetTitleLeft"
                ) {
                    draft.widgetTitleLeft = $0
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(groupCardBackground)
        )
        .padding(.top, 8)

        sectionHeader("系统状态栏")
        VStack(alignment: .leading, spacing: 6) {
            ReaderStatusBarSettings(segmentedStyle: .readerChrome)
            Text("全局系统设置，修改后立即生效，不受「取消」影响")
                .appChromeFont(size: 11.5)
                .foregroundStyle(ReadingChromeStyle.onChrome(0.54))
                .accessibilityIdentifier("reader.statusBar.immediateNotice")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(groupCardBackground)
        )
    }

    // MARK: - Footer Tab

    @ViewBuilder
    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("显示内容")
                .appChromeFont(size: 13, weight: .semibold)
                .foregroundStyle(ReadingChromeStyle.onChrome(0.75))

            VStack(alignment: .leading, spacing: 6) {
                Text("左侧")
                    .appChromeFont(size: 12, weight: .medium)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.55))
                ReaderFlowChipContainer(items: [
                    ReaderFlowChipItem(
                        id: "time",
                        title: "时间",
                        isSelected: draft.showTime,
                        accessibilityID: "reader.pageInfo.showTime"
                    ) {
                        withAnimation(reduceMotion ? nil : AppMotion.fast) {
                            draft.showTime.toggle()
                        }
                    },
                    ReaderFlowChipItem(
                        id: "batteryView",
                        title: "电池图标",
                        isSelected: draft.showBatteryView,
                        accessibilityID: "reader.pageInfo.showBatteryView"
                    ) {
                        withAnimation(reduceMotion ? nil : AppMotion.fast) {
                            draft.showBatteryView.toggle()
                        }
                    },
                    ReaderFlowChipItem(
                        id: "batteryLabel",
                        title: "电量",
                        isSelected: draft.showBatteryLabel,
                        accessibilityID: "reader.pageInfo.showBatteryLabel"
                    ) {
                        withAnimation(reduceMotion ? nil : AppMotion.fast) {
                            draft.showBatteryLabel.toggle()
                        }
                    }
                ])
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("右侧")
                    .appChromeFont(size: 12, weight: .medium)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.55))
                ReaderFlowChipContainer(items: [
                    ReaderFlowChipItem(
                        id: "chapterProgress",
                        title: "章节页码",
                        isSelected: draft.showChapterProgress,
                        accessibilityID: "reader.pageInfo.showChapterProgress"
                    ) {
                        withAnimation(reduceMotion ? nil : AppMotion.fast) {
                            draft.showChapterProgress.toggle()
                        }
                    },
                    ReaderFlowChipItem(
                        id: "bookProgress",
                        title: "全书进度",
                        isSelected: draft.showBookProgress,
                        accessibilityID: "reader.pageInfo.showBookProgress"
                    ) {
                        withAnimation(reduceMotion ? nil : AppMotion.fast) {
                            draft.showBookProgress.toggle()
                        }
                    }
                ])
            }

            if !anyFooterItemEnabled {
                Text("已关闭所有页脚项，页面底部留白已释放")
                    .appChromeFont(size: 12)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.56))
                    .padding(.top, 2)
                    .accessibilityIdentifier("reader.footer.allOffNotice")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(groupCardBackground)
        )
        .padding(.top, 8)

        if anyFooterItemEnabled {
            VStack(alignment: .leading, spacing: 0) {
                draftRow(
                    "字号",
                    value: draft.footerFontSize,
                    range: ReaderTypographyLimits.footerFontSize,
                    step: 1,
                    id: "footer.fontSize"
                ) {
                    draft.footerFontSize = $0
                }
                draftRow(
                    "字重",
                    value: draft.footerFontWeight,
                    range: ReaderTypographyLimits.footerFontWeight,
                    step: 1,
                    subtitle: ReaderFontWeightResolver.weightDescription(for: draft.footerFontWeight),
                    id: "footer.fontWeight"
                ) {
                    draft.footerFontWeight = $0
                }
                draftRow(
                    "下边距",
                    value: draft.widgetBottom,
                    range: footerBottomRange,
                    step: 1,
                    customInputRange: footerBottomRange,
                    subtitle: "相对安全基准（0 为默认）",
                    constraintHint: footerBottomConstraintHint,
                    guide: .footerMargins,
                    resetValue: 0,
                    resetAccessibilityIdentifier: "reader.footer.widgetBottom.reset",
                    id: "footer.widgetBottom"
                ) {
                    draft.widgetBottom = $0
                }

                Toggle("左右边距跟随正文", isOn: $draft.footerHorizontalFollowsBody)
                    .toggleStyle(.switch)
                    .tint(ReaderSettingsStyle.accent)
                    .appChromeFont(size: 14.5)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.88))
                    .frame(minHeight: 46)
                    .overlay(alignment: .bottom) { ReaderSettingsDivider() }
                    .accessibilityIdentifier("reader.footer.horizontalFollowsBody")

                draftRow(
                    "左边距",
                    value: draft.footerHorizontalFollowsBody ? draft.horizontalPadding : draft.widgetLeft,
                    range: ReaderTypographyLimits.widgetHorizontal,
                    step: 1,
                    subtitle: draft.footerHorizontalFollowsBody ? "跟随正文左右边距" : nil,
                    guide: .footerMargins,
                    isDisabled: draft.footerHorizontalFollowsBody,
                    id: "footer.widgetLeft"
                ) {
                    draft.widgetLeft = $0
                }
                draftRow(
                    "右边距",
                    value: draft.footerHorizontalFollowsBody ? draft.horizontalPadding : draft.widgetRight,
                    range: ReaderTypographyLimits.widgetHorizontal,
                    step: 1,
                    subtitle: draft.footerHorizontalFollowsBody ? "跟随正文左右边距" : nil,
                    guide: .footerMargins,
                    isDisabled: draft.footerHorizontalFollowsBody,
                    showsDivider: false,
                    id: "footer.widgetRight"
                ) {
                    draft.widgetRight = $0
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(groupCardBackground)
            )
            .padding(.top, 10)
        }
    }

    // MARK: - Helpers

    private var typesetStylePicker: some View {
        let current = draft.typesetStyle
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(ReaderTypesetStyle.allCases) { style in
                    let selected = current == style
                    Button {
                        guard !selected else { return }
                        AppHaptics.selection()
                        draft.typesetStyleRaw = style.rawValue
                    } label: {
                        Text(style.title)
                            .appChromeFont(size: 14, weight: selected ? .semibold : .regular)
                            .foregroundStyle(selected ? ReadingChromeStyle.accent : ReadingChromeStyle.onChrome(0.75))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 40)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? ReadingChromeStyle.accent.opacity(0.14) : ReadingChromeStyle.wellFill)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(selected ? ReadingChromeStyle.accent.opacity(0.6) : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .accessibilityIdentifier("reader.typesetStyle.\(style.rawValue)")
                }
            }
            Text(current.detail)
                .appChromeFont(size: 11.5)
                .foregroundStyle(ReadingChromeStyle.onChrome(0.5))
        }
        .padding(.bottom, 4)
        .animation(reduceMotion ? nil : AppMotion.fast, value: draft.typesetStyleRaw)
    }

    private var dialogueHighlightUpgrade: some View {
        Button {
            Task {
                do { try await PremiumGate.current?.requireResolved(.dialogueHighlight) }
                catch is CancellationError {}
                catch let required as PremiumRequiredError { paywallFeature = required.feature }
                catch { premiumMessage = error.localizedDescription }
            }
        } label: {
            HStack {
                Text("对话高亮")
                    .appChromeFont(size: 14, weight: .medium)
                    .foregroundStyle(ReadingChromeStyle.onChrome(0.88))
                Spacer()
                PremiumFeatureBadge()
            }
            .frame(minHeight: AppControlMetrics.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reader.dialogueHighlight.pro")
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .appChromeFont(size: 13, weight: .medium)
            .foregroundStyle(ReadingChromeStyle.onChrome(0.6))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 6)
    }

    private func draftRow(
        _ title: String,
        value: Double,
        displayValue: Double? = nil,
        range: ClosedRange<Double>,
        step: Double,
        customInputRange: ClosedRange<Double>? = nil,
        allowsDecimal: Bool = false,
        subtitle: String? = nil,
        constraintHint: String? = nil,
        guide: ReaderPreviewGuideKind? = nil,
        resetValue: Double? = nil,
        resetAccessibilityIdentifier: String? = nil,
        isDisabled: Bool = false,
        showsDivider: Bool = true,
        id: String,
        onCommit: @escaping (Double) -> Void
    ) -> some View {
        ReaderTypographyStepperRow(
            title: title,
            value: value,
            displayValue: displayValue,
            range: range,
            step: step,
            onCommit: onCommit,
            onEditingChanged: { _ in },
            customInputRange: customInputRange,
            allowsDecimal: allowsDecimal,
            subtitle: subtitle,
            inputCoordinator: inputCoordinator,
            fieldID: id,
            onGuideChange: guide.map { kind in
                { active in
                    onAdjustingGuide(active ? kind : nil)
                }
            },
            constraintHint: constraintHint,
            resetValue: resetValue,
            resetAccessibilityIdentifier: resetAccessibilityIdentifier,
            isDisabled: isDisabled
        )
        .overlay(alignment: .bottom) {
            if showsDivider {
                ReaderSettingsDivider()
            }
        }
    }
}

/// 小说页眉与漫画章节信息共用的可访问设置控件。
struct ReaderHeaderTypographyControls: View {
    @Binding var fontSize: Double
    @Binding var fontWeight: Double
    var title = "页眉章节标题"

    var body: some View {
        Stepper("\(title)字号：\(Int(ReaderPageHeaderStyle(fontSize: fontSize).fontSize))",
                value: $fontSize, in: ReaderPageHeaderStyle.fontSizeRange, step: 1)
            .accessibilityIdentifier("reader.header.fontSize")
        Picker("\(title)字重", selection: $fontWeight) {
            ForEach(-3...5, id: \.self) { weight in
                Text(ReaderFontWeightResolver.weightDescription(for: Double(weight))).tag(Double(weight))
            }
        }
        .accessibilityIdentifier("reader.header.fontWeight")
    }
}
