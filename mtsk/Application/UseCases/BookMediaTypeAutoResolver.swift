//
//  BookMediaTypeAutoResolver.swift
//  mtsk
//
//  打开阅读器前的阅读类型自动识别：把「书源脚本按书声明 book.type」的探测从详情页抽出来，详情页与书架共用。
//

import Foundation

/// 自动识别链路：用户手动指定 > 已确认的正文类型 > 书源脚本动态声明 > 书源默认类型 > 文本兜底；缓存没有时，
/// 为目录脚本里写 `book.type` 的聚合源补跑一次目录开头，把类型记到 `BookRuntimeKindStore`。
@MainActor
struct BookMediaTypeAutoResolver {
    let sourceRepository: SourceRepositoryProtocol
    let fetchChapterListUseCase: FetchChapterListUseCase
    var runtimeKindStore: BookRuntimeKindStore? = nil

    private var kinds: BookRuntimeKindStore { runtimeKindStore ?? .shared }

    /// 书源目录规则里是否写了 `book.type`（聚合源按书声明类型的条件）；普通书源不额外发请求。
    func sourceDeclaresBookType(sourceID: String) async -> Bool {
        guard let stored = try? await sourceRepository.fetchSource(alias: sourceID) else { return false }
        return stored.normalized.legadoSource?.ruleToc?.chapterList?.contains("book.type") == true
    }

    /// 仅当尚无类型、未检查过、且目录规则里写了 `book.type` 时，跑一次目录开头并等脚本把类型记下（类型在目录第 1 页
    /// 解析时就已记下，不另发请求；只有目录命中缓存才补跑一次 `openingHead`；脚本跑过却没设类型记为已检查，失败不记）。
    func detectScriptDeclaredTypeIfNeeded(
        sourceID: String, bookID: String?, urls: [String?], chapterListURL: String, bookContext: [String: String]
    ) async {
        let store = kinds, tocURL = chapterListURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tocURL.isEmpty, store.sourceType(sourceID: sourceID, bookID: bookID, urls: urls) == nil,
              !store.wasChecked(sourceID: sourceID, urls: urls),
              await sourceDeclaresBookType(sourceID: sourceID) else { return }
        let useCase = fetchChapterListUseCase
        let join = Task {
            try? await useCase.readerOpeningCatalogResult(sourceID: sourceID, chapterListURL: tocURL, bookContext: bookContext).1
        }
        let recorded = await withTaskCancellationHandler {
            await store.waitForRecord(sourceID: sourceID, urls: urls, orCompletionOf: join)
        } onCancel: { join.cancel() }
        if !recorded, !Task.isCancelled, let report = await join.value {
            var checked = report.runtimeEngine != "cache"
            if !checked {
                checked = (try? await useCase.openingHead(sourceID: sourceID, chapterListURL: tocURL, bookContext: bookContext, limit: 1)) != nil
            }
            if checked { store.markChecked(sourceID: sourceID, urls: urls) }
        }
        // 脚本记录的键可能是目录/重定向后的详情地址，补挂到调用方查询地址上，书架下次打开才查得到。
        if let resolved = store.sourceType(sourceID: sourceID, bookID: bookID, urls: urls) {
            store.record(sourceType: resolved, sourceID: sourceID, urls: urls)
        }
    }
}
