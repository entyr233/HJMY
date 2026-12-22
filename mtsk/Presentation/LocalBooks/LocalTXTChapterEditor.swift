import SwiftUI
import UniformTypeIdentifiers

/// Rebuilds from the retained original; a preview never modifies the library.
struct LocalTXTChapterEditor: View {
    let book: LocalBook
    @ObservedObject var library: LocalBookLibrary
    var onApplied: () -> Void = {}
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.dismiss) private var dismiss
    @State private var pattern: String
    @State private var replacement: String
    @State private var preview: [LocalBook.Chapter] = []
    @State private var previewedPattern: String?
    @State private var previewedReplacement: String?
    @State private var busy = false
    @State private var error: String?
    @State private var isImporting = false
    @State private var importedRules: LocalTXTChapterRuleImport?

    init(book: LocalBook, library: LocalBookLibrary, onApplied: @escaping () -> Void = {}) {
        self.book = book; self.library = library; self.onApplied = onApplied
        _pattern = State(initialValue: book.txtChapterPattern ?? LocalBookLibraryWorker.defaultTXTChapterPattern)
        _replacement = State(initialValue: book.txtChapterTitleReplacement ?? "")
    }

    var body: some View {
        CompatibleNavigationRoot {
            Form {
                Section("章节标题规则") {
                    Button("中文章节 / Chapter") {
                        selectRule(pattern: LocalBookLibraryWorker.defaultTXTChapterPattern)
                    }
                    Button("数字序号，如 1. 标题") {
                        selectRule(pattern: "^[\\t 　]*[0-9０-９一二三四五六七八九十百千万零〇两]+[.、． \\t].{0,50}$")
                    }
                    .accessibilityIdentifier("local.catalog.preset.numbered")
                    Button("带括号序号，如 【第一章】") {
                        selectRule(pattern: "^[\\t 　]*[【\\[]第.{1,16}[章节回卷部][】\\]].{0,50}$")
                    }
                    Button("从文件导入目录规则") { isImporting = true }
                        .accessibilityIdentifier("local.catalog.import")
                    Text("选择常用规则或导入规则文件，预览匹配结果后再应用。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("预览匹配结果") { Task { await loadPreview() } }
                        .accessibilityIdentifier("local.catalog.preview")
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                if previewedPattern == pattern, previewedReplacement == replacement {
                    Section("识别到 \(preview.count) 章（预览前 50 章）") {
                        ForEach(preview.prefix(50)) { chapter in Text(chapter.title) }
                    }
                }
                Section {
                    Button("应用新目录") { Task { await apply() } }
                        .accessibilityIdentifier("local.catalog.apply")
                        .disabled(previewedPattern != pattern || previewedReplacement != replacement || preview.isEmpty)
                    Text("保留原 TXT 文件并尽量按原文保留阅读位置。完成后重新打开本书；本书的旧听书章节进度将重置。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView("正在处理…").padding().appGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous)) } }
            .navigationTitle("重新识别目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
            .onChangeCompat(of: pattern) { _ in previewedPattern = nil; error = nil }
            .onChangeCompat(of: replacement) { _ in previewedPattern = nil; error = nil }
            .task { await loadPreview() }
            .interactiveDismissDisabled(busy)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json, .plainText]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= ReaderFilterURLImporter.maxPayloadBytes else {
                    throw LocalBookImportError.invalid("规则文件过大或无法读取。")
                }
                importedRules = try LocalTXTChapterRuleImport.decode(Data(contentsOf: url))
            } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $importedRules) { rules in
            CompatibleNavigationRoot {
                List {
                    if rules.skippedCount > 0 {
                        Text("已跳过 \(rules.skippedCount) 条停用或无效规则。").foregroundStyle(.secondary)
                    }
                    ForEach(rules.rules) { rule in
                        Button {
                            selectRule(pattern: rule.pattern, replacement: rule.replacement)
                            importedRules = nil
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rule.name)
                                Text(rule.pattern).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
                .navigationTitle("选择导入的目录规则")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { importedRules = nil }
                    }
                }
            }
        }
    }

    private func selectRule(pattern: String, replacement: String = "") {
        self.pattern = pattern
        self.replacement = replacement
    }

    private func loadPreview() async {
        guard !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        let requested = pattern
        let titleReplacement = replacement
        do {
            let result = try await library.previewTXTChapters(id: book.id, pattern: requested, replacement: titleReplacement)
            guard pattern == requested, replacement == titleReplacement else { return }
            preview = result; previewedPattern = requested
            previewedReplacement = titleReplacement
        } catch { self.error = error.localizedDescription; previewedPattern = nil }
    }

    private func apply() async {
        guard !busy, previewedPattern == pattern, previewedReplacement == replacement else { return }
        busy = true; error = nil
        defer { busy = false }
        let session = ReadAloudSessionStore.shared
        let id = LocalBookReadAloudSource.bookID(for: book)
        let wasPlaying = session.readAloudBookID == id && session.isPlaying
        if wasPlaying { session.pause() }
        do {
            try await library.rebuildTXTChapters(id: book.id, pattern: pattern, replacement: replacement)
        } catch {
            self.error = error.localizedDescription
            if wasPlaying, session.readAloudBookID == id { session.resume() }
            return
        }
        await session.abandonResume(for: id)
        do {
            try await container.readAloudProgressRepository.retire(bookID: id)
            try await container.readAloudProgressRepository.remove(bookID: id)
        } catch { library.errorMessage = "目录已更新，旧听书进度清理失败：\(error.localizedDescription)" }
        onApplied()
        dismiss()
    }
}
