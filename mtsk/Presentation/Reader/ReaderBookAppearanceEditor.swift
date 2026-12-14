import SwiftUI

struct ReaderBookAppearanceEditor: View {
    @ObservedObject var appearance: ReaderAppearanceLibrary
    let preferences: ReaderPreferencesStore

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ReaderBookAppearanceDraft
    @State private var scopeTab: ReaderBookAppearanceDraft.ScopeTab
    @State private var previewIsDark: Bool
    @State private var saveTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var paywallFeature: PremiumFeature?
    @StateObject private var inputCoordinator = ReaderNumericInputCoordinator()

    init(draft: ReaderBookAppearanceDraft, preferences: ReaderPreferencesStore, appearance: ReaderAppearanceLibrary) {
        self.preferences = preferences
        self.appearance = appearance
        _draft = State(initialValue: draft)
        _scopeTab = State(initialValue: draft.initialTab)
        let activeProfile = draft.initialTab == .book ? draft.bookProfile : draft.globalProfile
        _previewIsDark = State(initialValue: activeProfile.mode.isDark(systemIsDark: draft.systemIsDark))
    }

    private var activeProfileBinding: Binding<ReaderBookAppearanceProfile> {
        Binding(
            get: { scopeTab == .book ? draft.bookProfile : draft.globalProfile },
            set: { newValue in
                if scopeTab == .book {
                    draft.bookProfile = newValue
                } else {
                    draft.globalProfile = newValue
                }
            }
        )
    }

    private var activeProfile: ReaderBookAppearanceProfile {
        scopeTab == .book ? draft.bookProfile : draft.globalProfile
    }

    var body: some View {
        CompatibleNavigationRoot {
            VStack(spacing: 0) {
                AppChromeBar(title: draft.bookID == nil ? "全局阅读方案" : "阅读方案", leading: {
                    Button("取消") { dismiss() }
                        .frame(minHeight: AppControlMetrics.minimumTouchTarget)
                }, trailing: {
                    Button("保存", action: save)
                        .frame(minHeight: AppControlMetrics.minimumTouchTarget)
                        .disabled(saveTask != nil)
                        .accessibilityIdentifier("reader.bookAppearance.save")
                })
                Form {
                    if draft.bookID != nil {
                        Section {
                            AppSegmentedControl(
                                options: ReaderBookAppearanceDraft.ScopeTab.allCases.map { ($0, $0.title) },
                                selection: $scopeTab,
                                style: .surface,
                                height: 34,
                                accessibilityIdentifier: "reader.bookAppearance.scope"
                            )
                        }
                    }

                    Section {
                        Toggle(
                            scopeTab == .global ? "启用全局昼夜方案" : "仅本书使用独立方案",
                            isOn: activeProfileBinding.enabled
                        )
                        .accessibilityIdentifier("reader.bookAppearance.enabled")

                        if activeProfile.enabled {
                            Picker("阅读时", selection: activeProfileBinding.mode) {
                                ForEach(ReaderBookAppearanceProfile.Mode.allCases, id: \.self) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("reader.bookAppearance.mode")
                        }
                    } footer: {
                        if scopeTab == .global {
                            Text("一次配好白天与夜间两套背景、字体和排版，对全部书籍生效；关闭时恢复默认阅读设置。")
                        } else {
                            Text("开启后仅影响当前书籍，外层修改字号或背景也只保存到本书；关闭则恢复全局方案或默认设置。")
                        }
                    }

                    if activeProfile.enabled {
                        Section {
                            AppSegmentedControl(
                                options: [
                                    (false, String(localized: "白天")),
                                    (true, String(localized: "夜间"))
                                ],
                                selection: $previewIsDark,
                                style: .surface,
                                height: 34,
                                accessibilityIdentifier: "reader.bookAppearance.previewMode"
                            )
                            preview
                            variantControls
                        }

                        if scopeTab == .book {
                            Section {
                                Button("将本书方案应用到全部书籍") {
                                    applyBookProfileToGlobal()
                                }
                                .accessibilityIdentifier("reader.bookAppearance.applyToAll")
                            } footer: {
                                Text("会把当前书的白天/夜间方案设为全部书籍通用，并关闭本书独立覆盖。")
                            }
                        }
                    }
                }
                .disabled(saveTask != nil)
                .onChangeCompat(of: scopeTab) { newTab in
                    let profile = newTab == .book ? draft.bookProfile : draft.globalProfile
                    previewIsDark = profile.mode.isDark(systemIsDark: draft.systemIsDark)
                }
            }
            .tint(XiangseStyle.accent)
            .hidesNavigationBarCompat(isNavigationRoot: true)
        }
        .alert("阅读方案", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .premiumPaywallSheet(feature: $paywallFeature)
        .onDisappear { saveTask?.cancel() }
    }

    private var variant: ReaderBookAppearanceProfile.Variant { activeProfile[previewIsDark] }

    private var previewTheme: ReaderThemeOption {
        appearance.bookAppearanceTheme(for: variant.themeIndex, isDark: previewIsDark)
    }

    private var preview: some View {
        let font = ReaderFontOption.normalizedFontName(variant.layout.fontName)
        let size = variant.layout.fontSize
        return Text("翻过这一页，故事继续。\n窗外是另一番光景。")
            .font(font.isEmpty ? .system(size: size) : .custom(font, size: size))
            .foregroundStyle(previewTheme.textColor)
            .lineSpacing(variant.layout.lineSpacing)
            .padding(AppSpacing.standard)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    previewTheme.fallbackBackgroundColor
                    ReaderThemeTextureView(theme: previewTheme)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("reader.bookAppearance.preview")
    }

    private var variantControls: some View {
        let fontOptions = appearance.fontOptions
        let themeOptions = appearance.themeOptions.filter { $0.isDark == previewIsDark }
        let themeSelection = Binding(
            get: { previewTheme.storageIndex },
            set: { newIndex in
                activeProfileBinding.wrappedValue[previewIsDark].themeIndex = newIndex
                activeProfileBinding.wrappedValue[previewIsDark].customThemeID = appearance.customThemeID(for: newIndex)
            }
        )
        let fontSelection = Binding(
            get: { fontOptions.contains(where: { $0.fontName == variant.layout.fontName }) ? variant.layout.fontName : "" },
            set: { activeProfileBinding.wrappedValue[previewIsDark].layout.fontName = $0 }
        )
        return Group {
            Picker("背景", selection: themeSelection) {
                ForEach(themeOptions) { theme in Text(theme.title).tag(theme.storageIndex) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("reader.bookAppearance.background")
            Picker("字体", selection: fontSelection) {
                ForEach(fontOptions) { option in Text(option.title).tag(option.fontName) }
            }
            .pickerStyle(.menu)
            ReaderTypographyStepperRow(
                title: "字号",
                value: variant.layout.fontSize,
                range: ReaderTypographyLimits.fontSize,
                step: 1,
                onCommit: { activeProfileBinding.wrappedValue[previewIsDark].layout.fontSize = $0 },
                onEditingChanged: { _ in },
                inputCoordinator: inputCoordinator,
                fieldID: "bookAppearance.fontSize.\(previewIsDark)",
                useSystemFormStyle: true
            )
            .accessibilityIdentifier("reader.bookAppearance.fontSize")
            ReaderTypographyStepperRow(
                title: "行距",
                value: variant.layout.lineSpacing,
                range: ReaderTypographyLimits.lineSpacing,
                step: 1,
                onCommit: { activeProfileBinding.wrappedValue[previewIsDark].layout.lineSpacing = $0 },
                onEditingChanged: { _ in },
                inputCoordinator: inputCoordinator,
                fieldID: "bookAppearance.lineSpacing.\(previewIsDark)",
                useSystemFormStyle: true
            )
            .accessibilityIdentifier("reader.bookAppearance.lineSpacing")
        }
    }

    private func applyBookProfileToGlobal() {
        var promoted = draft.bookProfile
        promoted.enabled = true
        draft.globalProfile = promoted
        draft.bookProfile.enabled = false
        scopeTab = .global
    }

    private func save() {
        guard saveTask == nil else { return }
        guard inputCoordinator.commitActiveField() else { return }
        saveTask = Task {
            defer { saveTask = nil }
            do {
                try await preferences.saveBookAppearance(draft, using: appearance)
                dismiss()
            } catch is CancellationError {
            } catch let required as PremiumRequiredError {
                paywallFeature = required.feature
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
