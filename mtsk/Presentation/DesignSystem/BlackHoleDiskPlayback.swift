import AVFoundation
import SwiftUI

/// A decorative, video-only loop. Scrolling pauses the current frame without
/// seeking and the render server presents frames independently of the shelf.
struct BlackHoleDiskPlayback: UIViewRepresentable {
    let url: URL
    let playing: Bool

    private static let day = Bundle.main.url(forResource: "BlackHoleDiskDay", withExtension: "mp4")
    private static let night = Bundle.main.url(forResource: "BlackHoleDiskNight", withExtension: "mp4")

    static func movieURL(dark: Bool) -> URL? { dark ? night : day }

    func makeUIView(context: Context) -> DiskView { DiskView(url: url) }

    func updateUIView(_ view: DiskView, context: Context) { view.setPlaying(playing) }

    static func dismantleUIView(_ view: DiskView, coordinator: ()) { view.stop() }

    final class DiskView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private let url: URL
        private var preparation: Task<Void, Never>?
        private var looper: AVPlayerLooper?
        private var wantsPlayback = false

        init(url: URL) {
            self.url = url
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isOpaque = false
            backgroundColor = .clear
            playerLayer.videoGravity = .resize
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updatePlayback()
        }

        func setPlaying(_ playing: Bool) {
            guard playing != wantsPlayback else { return }
            wantsPlayback = playing
            updatePlayback()
        }

        private var canPlay: Bool {
            guard wantsPlayback, window != nil else { return false }
            #if compiler(>=6.4) && !targetEnvironment(macCatalyst) && !XCROSS_IOS_SDK_UNDER_27
            if #available(iOS 27.0, *) { return true }
            #endif
            // Older players cannot opt out of the shared audio session.
            // The panorama remains visible while another app is playing.
            return !AVAudioSession.sharedInstance().isOtherAudioPlaying
        }

        private func updatePlayback() {
            guard canPlay else {
                playerLayer.player?.pause()
                return
            }
            if let player = playerLayer.player {
                player.play()
                return
            }
            guard preparation == nil else { return }
            let asset = AVURLAsset(url: url)
            preparation = Task { [weak self] in
                defer { self?.preparation = nil }
                guard let duration = try? await asset.load(.duration), duration.isNumeric, duration > .zero,
                      !Task.isCancelled, let self, canPlay else { return }
                let player = AVQueuePlayer()
                player.isMuted = true
                player.preventsDisplaySleepDuringVideoPlayback = false
                player.allowsExternalPlayback = false
                player.audiovisualBackgroundPlaybackPolicy = .pauses
                // Xcode 27 was the first toolchain to include this AVPlayer API.
                #if compiler(>=6.4) && !targetEnvironment(macCatalyst) && !XCROSS_IOS_SDK_UNDER_27
                if #available(iOS 27.0, *) {
                    await withCheckedContinuation { continuation in
                        player.setDisconnectedFromSystemAudio(true) { continuation.resume() }
                    }
                    guard player.disconnectedFromSystemAudio else { return }
                }
                #endif
                guard !Task.isCancelled, canPlay else { return }
                looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset),
                                        timeRange: CMTimeRange(start: .zero, duration: duration))
                playerLayer.player = player
                player.play()
            }
        }

        func stop() {
            wantsPlayback = false
            preparation?.cancel()
            playerLayer.player?.pause()
            looper?.disableLooping()
            playerLayer.player = nil
            looper = nil
        }
    }
}
