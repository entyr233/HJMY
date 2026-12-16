//
//  ChapterListView.swift
//  mtsk
//
//  Created by Codex on 2026/3/19.
//

import SwiftUI

struct ChapterListView: View {
    private enum ActiveDestination {
        case text(ChapterItem)
        case comic(ComicLaunchContext)
        case video(VideoPlayerViewModel)
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var container: DependencyContainer
    @State private var cachedChapterIDs: Set<String> = []
    @ObservedObject var viewModel: ChapterListViewModel
    @ObservedObject private var audioBookSession = AudioBookSessionStore.shared
    @AppStorage("fanjianZi") private var globalFanjianMode = 0
    @State private var isReversed = false
    @State private var catalogSearchText = ""
    @State private var catalogSegmentSelection = 0
    @State private var activeDestination: ActiveDestination?
    @State private var isSourceSwitchPresented = false

    init(viewModel: ChapterListViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        CatalogPageView(
            bookTitle: viewModel.detail.displayTitle,
            chapters: viewModel.chapters,
            currentChapterID: currentChapter?.id,
            cachedChapterIDs: cachedChapterIDs,
            bookmarks: [],
            showsBookmarks: false,
            isLoading: viewModel.isLoading,
            errorMessage: viewModel.errorMessage,
            continuationTitle: viewModel.progress?.chapterTitle,
            isReversed: $isReversed,
            selectedSegment: $catalogSegmentSelection,
            searchText: $catalogSearchText,
            onClose: dismiss.callAsFunction,
            onSelectChapter: { chapter in
                switch viewModel.effectiveDestinationKind {
                case .audio:
                    // 有声书统一由根视图全屏呈现，不推进目录所在的导航栈。
                    audioBookSession.presentFullPlayer(
                        with: viewModel.makeAudioPlayerViewModel(for: chapter),
                        switchingToSelectedChapter: true
                    )
                case .comic:
                    activeDestination = .comic(viewModel.makeComicLaunchContext(for: chapter))
                case .video:
                    Task {
                        let source = try? await container.sourceRepository.resolveBookSource(
                            alias: viewModel.detail.sourceID
                        )
                        let route = VideoReaderRoute(
                            title: viewModel.detail.displayTitle,
                            sourceURL: viewModel.detail.url ?? ReadingDataHealth.detailURL(from: viewModel.bookID),
                            baseURL: source?.normalized.sourceUrl,
                            coverURL: viewModel.detail.cover,
                            sourceKey: source?.cookiePartitionKey
                        )
                        activeDestination = .video(
                            viewModel.makeVideoPlayerViewModel(
                                for: chapter,
                                sourceRepository: container.sourceRepository,
                                webFallback: route
                            )
                        )
                    }
                case .text:
                    activeDestination = .text(chapter)
                }
            },
            onSelectBookmark: { _ in },
            onRefresh: {
                Task { await viewModel.load(forceRefresh: true) }
            },
            onSwitchSource: {
                isSourceSwitchPresented = true
            },
            catalogSnapshot: viewModel.catalogSnapshot,
            accent: XiangseStyle.accent,
            conversionMode: viewModel.bookExtra?.effectiveFanjianMode(global: globalFanjianMode) ?? globalFanjianMode
        )
        .task {
            await viewModel.loadIfNeeded()
        }
        .modifier(CatalogCacheMarks(
            snapshot: viewModel.catalogSnapshot, bookID: viewModel.bookID, sourceID: viewModel.detail.sourceID,
            bookURL: viewModel.catalogCacheBookURL, cachedIDs: $cachedChapterIDs
        ))
        .onAppear {
            Task { await viewModel.refreshProgress() }
        }
        .sheet(isPresented: $isSourceSwitchPresented) {
            CompatibleNavigationRoot {
                SourceSwitchPage(
                    sources: viewModel.availableSources,
                    unmatchedSources: viewModel.unmatchedAlternativeSources,
                    retryingSourceID: viewModel.retryingSourceID,
                    currentSourceID: viewModel.detail.sourceID,
                    currentSourceName: viewModel.detail.sourceName,
                    currentSourceType: viewModel.effectiveSourceType,
                    isLoading: viewModel.isLoadingSources,
                    progress: viewModel.sourceSearchProgress,
                    errorMessage: viewModel.sourceSearchErrorMessage ?? viewModel.errorMessage,
                    conflict: $viewModel.sourceSwitchConflict,
                    onOpenExisting: { conflict in
                        await viewModel.openExistingTargetBook(conflict)
                    },
                    onForceOverwrite: { conflict in
                        await viewModel.forceSwitchToSource(conflict)
                    },
                    onSelect: { source in
                        await viewModel.switchToSource(source)
                    },
                    onRetry: {
                        await viewModel.loadAvailableSources(forceRefresh: true)
                    },
                    onStop: { viewModel.cancelAlternativeSourceSearch() },
                    onDisable: { source in
                        (try? await viewModel.disableAlternativeSource(source)) != nil
                    },
                    onDisableUnmatched: { item in
                        (try? await viewModel.disableAlternativeSource(sourceID: item.sourceID)) != nil
                    },
                    onRate: { source, score in viewModel.rateAlternativeSource(source, score: score) },
                    onLoginSource: { sourceID, preferredURL in
                        SourceSwitchAuthLauncher.openLogin(
                            sourceID: sourceID,
                            preferredURL: preferredURL,
                            container: container,
                            onCompleted: {
                                if !viewModel.isLoadingSources,
                                   viewModel.unmatchedAlternativeSources.contains(where: { $0.sourceID == sourceID }) {
                                    await viewModel.retryUnmatchedAlternativeSource(sourceID: sourceID)
                                } else {
                                    await viewModel.loadAvailableSources(forceRefresh: true)
                                }
                            }
                        )
                    },
                    onOpenOriginWebPage: { sourceID, preferredURL in
                        SourceSwitchAuthLauncher.openOriginWebPage(
                            sourceID: sourceID,
                            preferredURL: preferredURL,
                            container: container,
                            onDisableSource: {
                                try await viewModel.disableAlternativeSource(sourceID: sourceID)
                            },
                            onCompleted: {
                                if !viewModel.isLoadingSources,
                                   viewModel.unmatchedAlternativeSources.contains(where: { $0.sourceID == sourceID }) {
                                    await viewModel.retryUnmatchedAlternativeSource(sourceID: sourceID)
                                } else {
                                    await viewModel.loadAvailableSources(forceRefresh: true)
                                }
                            }
                        )
                    },
                    onRetryUnmatchedSource: { item in
                        Task {
                            await viewModel.retryUnmatchedAlternativeSource(sourceID: item.sourceID)
                        }
                    },
                    closeStyle: .close
                )
                .task {
                    await viewModel.loadAvailableSources()
                }
            }
        }
        .compatibleNavigationDestination(item: $activeDestination) { destination in
            switch destination {
            case .text(let chapter):
                ReaderView(viewModel: viewModel.makeReaderViewModel(for: chapter))
            case .comic(let context):
                ComicReaderBootstrapView(
                    context: context,
                    container: container,
                    onDismiss: { activeDestination = nil }
                )
            case .video(let playerVM):
                VideoPlayerView(viewModel: playerVM)
            }
        }
        .hidesNavigationBarCompat()
        .hidesTabBarOnPush()
        .pageLifecycleLog("ChapterListView") {
            "chapters=\(viewModel.chapters.count) loading=\(viewModel.isLoading) reversed=\(isReversed)"
        }
    }

    private var currentChapter: ChapterItem? {
        Self.resolvedCurrentChapter(
            bookID: viewModel.bookID,
            supportsAudioPlayer: viewModel.supportsAudioPlayer,
            catalogSnapshot: viewModel.catalogSnapshot,
            progress: viewModel.progress,
            activeAudioSession: audioBookSession.activeViewModel
        )
    }

    static func resolvedCurrentChapter(
        bookID: String,
        supportsAudioPlayer: Bool,
        catalogSnapshot: ChapterCatalogSnapshot,
        progress: ReadingProgressEntry?,
        activeAudioSession: AudioBookPlayerViewModel?
    ) -> ChapterItem? {
        if supportsAudioPlayer,
           let activeAudio = activeAudioSession,
           !activeAudio.hasLeftSession,
           activeAudio.bookID == bookID {
            let playing = activeAudio.currentChapter
            if let matched = AudioBookPlayerViewModel.matchingChapter(for: playing, in: catalogSnapshot.chapters) {
                return matched
            }
            if let matched = catalogSnapshot.firstProgressMatch(url: playing.url, title: playing.title, includingEmptyURL: false) {
                return matched
            }
        }
        guard let progress else { return nil }
        if let chapterID = progress.locator?.chapterID,
           let offset = catalogSnapshot.firstOffsetByID[chapterID],
           catalogSnapshot.chapters.indices.contains(offset) {
            return catalogSnapshot.chapters[offset]
        }
        if let matched = catalogSnapshot.firstProgressMatch(url: progress.chapterURL, title: progress.chapterTitle, includingEmptyURL: false) {
            return matched
        }
        if supportsAudioPlayer, let locator = progress.locator {
            let synthetic = ChapterItem(
                sourceID: locator.sourceID,
                title: progress.chapterTitle,
                url: progress.chapterURL,
                index: locator.chapterIndex
            )
            return AudioBookPlayerViewModel.matchingChapter(for: synthetic, in: catalogSnapshot.chapters)
        }
        return nil
    }
}
