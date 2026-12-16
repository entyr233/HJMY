//
//  ReadAloudMiniPillBar.swift
//  mtsk
//
//  Created by Antigravity on 2026/9/18.
//

import SwiftUI

/// 朗读会话的悬浮胶囊：外观、拖动和位置存档都在 `ListeningMiniPill`（与有声书共用），这里只提供内容。
struct ReadAloudMiniPillBar: View {
    @ObservedObject var sessionStore: ReadAloudSessionStore = .shared

    /// 宿主经 GeometryReader 传入（RootView 全局悬浮层）。
    var containerSize: CGSize = .zero
    var safeAreaInsets: EdgeInsets = EdgeInsets()

    var body: some View {
        ListeningMiniPill(
            content: ListeningMiniPillContent(
                bookTitle: sessionStore.bookTitle,
                chapterOrdinal: sessionStore.displayChapterOrdinal,
                sourceID: sessionStore.foregroundSourceID ?? "",
                coverURL: sessionStore.coverURL,
                coverLocalPath: sessionStore.coverLocalPath,
                coverImage: sessionStore.coverImage,
                coverSourceType: nil,
                isPlaying: sessionStore.isPlaying,
                isLoading: sessionStore.isMiniPillActivelyPlaying && !sessionStore.isPlaying,
                chapterProgress: sessionStore.chapterProgress,
                onTogglePlayback: { sessionStore.togglePlayPause() },
                onOpenPlayer: { sessionStore.isFullPlayerPresented = true },
                onClose: {
                    withAnimation(AppMotion.standard) {
                        ListeningMiniPillDismissal.shared.dismissReadAloud(sessionStore)
                    }
                }
            ),
            containerSize: containerSize,
            safeAreaInsets: safeAreaInsets
        )
    }
}
