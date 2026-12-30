import SwiftUI

struct ReaderDialogueHighlightControls: View {
    private enum Scope: Hashable {
        case global, book
    }

    @ObservedObject var preferences: ReaderPreferencesStore
    /// 传 nil 时仅编辑全局默认样式（用于「设置 → 文本阅读 → 对话高亮」）。
    let bookID: String?
    let theme: ReaderThemeOption
    /// 在系统设置页表单/弹窗内呈现时传 true，改用系统前景色与 `.surface` 分段样式，避免经典浅色主题下发白。
    var usesFormSurface: Bool = false
    @State private var scope: Scope

    init(
        preferences: ReaderPreferencesStore,
        bookID: String? = nil,
        theme: ReaderThemeOption,
        usesFormSurface: Bool = false
    ) {
        self.preferences = preferences
        self.bookID = bookID
        self.theme = theme
        self.usesFormSurface = usesFormSurface
        let initial: Scope = if let bookID, preferences.hasDialogueHighlightOverride(for: bookID) {
            .book
        } else {
            .global
        }
        _scope = State(initialValue: initial)
    }

    private var hasBookScope: Bool { bookID != nil }
    private var accentColor: Color { usesFormSurface ? AppPalette.interactiveAccent : ReaderSettingsStyle.accent }
    private var controlTint: Color? { usesFormSurface ? AppPalette.controlTint : ReaderSettingsStyle.accent }
    private var primaryTextColor: Color { usesFormSurface ? .primary : ReadingChromeStyle.onChrome(0.88) }
    private var secondaryTextColor: Color { usesFormSurface ? .secondary : ReadingChromeStyle.onChrome(0.65) }
    private var segmentedStyle: AppSegmentedStyle { usesFormSurface ? .surface : .readerChrome }

    var body: some View {
        let editingScope: Scope = hasBookScope ? scope : .global
        let settings = settings(in: editingScope)
        let hasOverride = bookID.map { preferences.hasDialogueHighlightOverride(for: $0) } ?? false
        let swatches = settings.mode == .solid ? settings.colors.prefix(1) : settings.colors[...]
        return VStack(spacing: 6) {
            if hasBookScope {
                AppSegmentedControl(
                    options: [
                        (Scope.global, String(localized: "全局默认", table: "DialogueHighlight")),
                        (Scope.book, String(localized: "本书", table: "DialogueHighlight"))
                    ],
                    selection: $scope,
                    style: segmentedStyle,
                    height: 34,
                    accessibilityIdentifier: "reader.dialogueHighlight.scope"
                )

                if editingScope == .global {
                    scopeHint(Text("未单独设置的书籍使用此设置", tableName: "DialogueHighlight"))
                } else if !hasOverride {
                    scopeHint(Text("跟随全局"))
                }
            } else {
                scopeHint(Text("未单独设置的书籍默认使用此对话高亮样式", tableName: "DialogueHighlight"))
            }

            Toggle(isOn: Binding(
                get: { settings.enabled },
                set: { enabled in update(in: editingScope) { $0.enabled = enabled } }
            )) {
                if editingScope == .global {
                    Text("开启全局对话高亮", tableName: "DialogueHighlight")
                } else {
                    Text("本书开启对话高亮")
                }
            }
            .toggleStyle(.switch)
            .tint(controlTint)
            .padding(.vertical, 6)
            .accessibilityIdentifier("reader.dialogueHighlight.enabled")

            if editingScope == .book, let bookID, hasOverride {
                Button {
                    preferences.clearDialogueHighlightOverride(for: bookID)
                } label: {
                    Text("本书跟随全局", tableName: "DialogueHighlight")
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("reader.dialogueHighlight.inherit")
            }

            if settings.enabled {
                Toggle("同时着色引号", isOn: Binding(
                    get: { settings.includesQuotationMarks },
                    set: { enabled in update(in: editingScope) { $0.includesQuotationMarks = enabled } }
                ))
                .toggleStyle(.switch)
                .tint(controlTint)
                .accessibilityIdentifier("reader.dialogueHighlight.includesQuotationMarks")

                AppSegmentedControl(
                    options: [
                        (ReaderDialogueHighlightSettings.Mode.solid, String(localized: "单色", table: "DialogueHighlight")),
                        (ReaderDialogueHighlightSettings.Mode.alternating, String(localized: "逐句换色", table: "DialogueHighlight")),
                        (ReaderDialogueHighlightSettings.Mode.mixed, String(localized: "混合色", table: "DialogueHighlight")),
                        (ReaderDialogueHighlightSettings.Mode.gradient, String(localized: "渐变色", table: "DialogueHighlight"))
                    ],
                    selection: Binding(
                        get: { settings.mode },
                        set: { mode in update(in: editingScope) { $0.mode = mode } }
                    ),
                    style: segmentedStyle,
                    height: 34,
                    accessibilityIdentifier: "reader.dialogueHighlight.mode"
                )

                preview(for: settings)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .background(theme.fallbackBackgroundColor, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                usesFormSurface ? Color.primary.opacity(0.10) : ReadingChromeStyle.onChrome(0.14),
                                lineWidth: 0.5
                            )
                    )
                ForEach(swatches.indices, id: \.self) { index in
                    colorRow(at: index, settings: settings, scope: editingScope)
                }
                if settings.mode != .solid {
                    Button {
                        update(in: editingScope) { $0.addColor() }
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle")
                            Text("添加颜色", tableName: "DialogueHighlight")
                        }
                    }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .accessibilityIdentifier("reader.dialogueHighlight.add")
                }
            }
        }
        .appChromeFont(size: 14)
        .foregroundStyle(primaryTextColor)
        .tint(controlTint)
        .onChangeCompat(of: bookID) { id in
            if let id, preferences.hasDialogueHighlightOverride(for: id) {
                scope = .book
            } else {
                scope = .global
            }
        }
    }

    private func scopeHint(_ text: Text) -> some View {
        text
            .appChromeFont(size: 12)
            .foregroundStyle(secondaryTextColor)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func preview(for settings: ReaderDialogueHighlightSettings) -> Text {
        let sample = NSMutableAttributedString(
            string: String(localized: "“山间有风。”“月亮出来了。”", table: "DialogueHighlight"),
            attributes: [.foregroundColor: UIColor(theme.textColor)]
        )
        ReaderDialogueHighlightRenderer.apply(to: sample, settings: settings)
        return Text(AttributedString(sample))
    }

    private func colorRow(at index: Int, settings: ReaderDialogueHighlightSettings, scope: Scope) -> some View {
        let label = settings.mode == .solid ? Text("高亮颜色") : Text("颜色 \(index + 1)", tableName: "DialogueHighlight")
        return HStack {
            label.accessibilityHidden(true)
            Spacer()
            ColorPicker(selection: colorSelection(at: index, scope: scope), supportsOpacity: false) { label }
                .labelsHidden()
                .frame(width: 44, height: 44)
                .accessibilityValue(Text(verbatim: "#\(settings.colors[index])"))
                .accessibilityIdentifier(index == 0 ? "reader.dialogueHighlight.color" : "reader.dialogueHighlight.color.\(index)")
            if settings.mode != .solid && settings.colors.count > 2 {
                Button {
                    update(in: scope) { $0.removeColor(at: index) }
                } label: {
                    Image(systemName: "minus.circle").frame(width: 40, height: 40)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("移除颜色 \(index + 1)", tableName: "DialogueHighlight"))
                .accessibilityIdentifier("reader.dialogueHighlight.remove.\(index)")
            }
        }
        .frame(minHeight: 40)
    }

    private func settings(in scope: Scope) -> ReaderDialogueHighlightSettings {
        guard scope == .book, let bookID else {
            return preferences.globalDialogueHighlight
        }
        return preferences.dialogueHighlight(for: bookID)
    }

    private func update(in scope: Scope, _ edit: (inout ReaderDialogueHighlightSettings) -> Void) {
        var value = settings(in: scope)
        edit(&value)
        if scope == .book, let bookID {
            preferences.setDialogueHighlight(value, for: bookID)
        } else {
            preferences.setGlobalDialogueHighlight(value)
        }
    }

    private func colorSelection(at index: Int, scope: Scope) -> Binding<CGColor> {
        Binding(
            get: {
                let colors = settings(in: scope).colors
                return ReaderAppearanceColor.uiColor(colors.indices.contains(index) ? colors[index] : colors[0]).cgColor
            },
            set: { selected in
                guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let color = selected.converted(to: colorSpace, intent: .defaultIntent, options: nil) else { return }
                let hex = ReaderAppearanceColor.hex(UIColor(cgColor: color))
                update(in: scope) { $0.setColor(hex, at: index) }
            }
        )
    }
}

/// 在线与本地阅读器共用的独立「对话高亮」底部抽屉内容，保留 Pro 权限检查与上方正文实时预览。
struct ReaderDialogueHighlightDrawerContent: View {
    @ObservedObject var preferences: ReaderPreferencesStore
    let bookID: String
    let theme: ReaderThemeOption
    let allowsDialogueHighlight: Bool

    @State private var paywallFeature: PremiumFeature?
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if allowsDialogueHighlight {
                ReaderDialogueHighlightControls(
                    preferences: preferences,
                    bookID: bookID,
                    theme: theme
                )
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("对话高亮可将小说中引号内的角色对白按单色、逐句换色、混合或渐变着重显示，便于快速辨识对话。")
                        .appChromeFont(size: 13)
                        .foregroundStyle(ReadingChromeStyle.onChrome(0.70))
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        Task {
                            do { try await PremiumGate.current?.requireResolved(.dialogueHighlight) }
                            catch is CancellationError {}
                            catch let required as PremiumRequiredError { paywallFeature = required.feature }
                            catch { errorMessage = error.localizedDescription }
                        }
                    } label: {
                        HStack {
                            Text("解锁对话高亮")
                                .appChromeFont(size: 15, weight: .semibold)
                            Spacer()
                            PremiumFeatureBadge()
                        }
                        .foregroundStyle(ReadingChromeStyle.onChrome(0.92))
                        .padding(.horizontal, 14)
                        .frame(minHeight: AppControlMetrics.minimumTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppSkinLayout.active.readerSettings.isInk ? InkReader.fill : ReadingChromeStyle.onChrome(0.08))
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("reader.dialogueHighlight.pro")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .premiumPaywallSheet(feature: $paywallFeature)
        .alert("对话高亮", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

/// 紧凑的对话高亮状态与色点摘要，供右上角「更多」列表与设置页行尾复用。
struct ReaderDialogueHighlightStatusBadge: View {
    let settings: ReaderDialogueHighlightSettings
    var isLocked: Bool = false
    var usesFormSurface: Bool = false

    private var previewHexes: [String] {
        guard settings.enabled else { return [] }
        if settings.mode == .solid {
            return Array(settings.colors.prefix(1))
        }
        return Array(settings.colors.prefix(3))
    }

    var body: some View {
        if isLocked {
            PremiumFeatureBadge()
        } else {
            HStack(spacing: 5) {
                if !previewHexes.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(Array(previewHexes.enumerated()), id: \.offset) { _, hex in
                            Circle()
                                .fill(Color(uiColor: ReaderAppearanceColor.uiColor(hex)))
                                .frame(width: 8, height: 8)
                        }
                    }
                    .accessibilityHidden(true)
                }
                Text(settings.enabled ? "已开启" : "关闭")
                    .appChromeFont(size: 12.5, weight: .regular)
                    .foregroundStyle(
                        settings.enabled
                            ? (usesFormSurface ? XiangseStyle.accent : InkReader.accent)
                            : (usesFormSurface ? Color.secondary : InkReader.tertiary)
                    )
                    .lineLimit(1)
            }
        }
    }
}
