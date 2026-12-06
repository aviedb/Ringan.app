import SwiftUI
import AVKit

// MARK: - What macOS can play

/// What the system player found in a file: whether it can play it, and the picture's displayed size.
private struct PlayableMedia {
    let player: AVPlayer
    /// The picture's size as displayed (rotation applied), or nil for audio only.
    let displaySize: CGSize?
}

private enum PlayerLoadState {
    case loading
    case ready(PlayableMedia)
    case unplayable
}

/// Opens `url` with AVFoundation. Returns nil when macOS can't play it (MKV, WebM, AVI and some codecs),
/// so the caller can fall back to an ffmpeg still frame.
@MainActor
private func loadPlayable(_ url: URL) async -> PlayableMedia? {
    let asset = AVURLAsset(url: url)
    guard (try? await asset.load(.isPlayable)) == true else { return nil }

    var displaySize: CGSize?
    if let track = try? await asset.loadTracks(withMediaType: .video).first,
       let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) {
        let rotated = natural.applying(transform)
        let size = CGSize(width: abs(rotated.width), height: abs(rotated.height))
        if size.width > 0, size.height > 0 { displaySize = size }
    }
    let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
    player.actionAtItemEnd = .pause
    return PlayableMedia(player: player, displaySize: displaySize)
}

// MARK: - The player

/// Plays a video (or audio) file right in the canvas with the system's inline controls. When macOS can't play
/// the format, it shows `fallback` instead, with a short note saying why.
struct MediaPlayerView<Fallback: View>: View {
    let url: URL
    @ViewBuilder var fallback: () -> Fallback

    @State private var state: PlayerLoadState = .loading

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let media):
                if let size = media.displaySize {
                    PlayerSurface(player: media.player)
                        .aspectRatio(size, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Audio only: just the controls.
                    VStack(spacing: 14) {
                        Image(systemName: "waveform")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.secondary)
                        PlayerSurface(player: media.player)
                            .frame(maxWidth: 520)
                            .frame(height: 56)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .unplayable:
                VStack(spacing: 8) {
                    fallback()
                    Label("macOS can't play \(formatName) files here, so this is a still frame. Quick Look (⌘Y) may play it.",
                          systemImage: "play.slash")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .task(id: url) {
            if case .ready(let old) = state { old.player.pause() }
            state = .loading
            let media = await loadPlayable(url)
            if Task.isCancelled { return }
            state = media.map { .ready($0) } ?? .unplayable
        }
        .onDisappear {
            if case .ready(let media) = state { media.player.pause() }
        }
    }

    private var formatName: String {
        let ext = url.pathExtension.uppercased()
        return ext.isEmpty ? "these" : ext
    }
}

/// AppKit's player view, with the compact controls that sit on the picture.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = false
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player?.pause()
            view.player = player
        }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
