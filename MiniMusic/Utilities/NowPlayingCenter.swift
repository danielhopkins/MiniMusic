import AppKit
import MediaPlayer
import MusicKit

/// Publishes the current track to the system Now Playing panel and routes the
/// media keys back into the app.
///
/// MusicKit's `ApplicationMusicPlayer` plays in-process on macOS but never
/// registers with Now Playing — during confirmed playback `nowPlayingInfo` stays
/// nil — so the media keys land on whatever else claims them (a browser tab,
/// Spotify) or nowhere at all. Publishing the info is what makes macOS treat
/// MiniMusic as the now-playing app, and being the now-playing app is the
/// precondition for the remote commands firing. It also lights up Control Center
/// and Bluetooth remotes for free, and works whether or not the panel is open.
final class NowPlayingCenter {

    /// What the media keys should do. The closures are `@MainActor` because the
    /// remote-command handlers are delivered nonisolated and have to hop back to
    /// the actor that owns playback.
    struct Handlers: Sendable {
        let toggle: @MainActor @Sendable () -> Void
        let play: @MainActor @Sendable () -> Void
        let pause: @MainActor @Sendable () -> Void
        let next: @MainActor @Sendable () -> Void
        let previous: @MainActor @Sendable () -> Void
        let seek: @MainActor @Sendable (TimeInterval) -> Void
    }

    /// A snapshot of what the panel should show.
    struct Track {
        var title: String
        var artist: String
        var albumTitle: String
        var composer: String
        var duration: TimeInterval
        var elapsed: TimeInterval
        var isPlaying: Bool
        var isLive: Bool
        var artwork: Artwork?
    }

    private let info = MPNowPlayingInfoCenter.default()

    /// The cover currently published, kept so a metadata refresh can carry it
    /// over instead of blanking the panel while the next one loads.
    private var currentArtwork: MPMediaItemArtwork?
    /// URL of the cover that's loaded or loading, so each track is fetched once.
    private var artworkURL: URL?
    private var artworkTask: Task<Void, Never>?

    // MARK: - Remote Commands

    /// Wires the media keys to `handlers`. Called once at startup; the targets
    /// live as long as the app does, so they're never removed.
    func registerCommands(_ handlers: Handlers) {
        let center = MPRemoteCommandCenter.shared()

        center.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in handlers.toggle() }
            return .success
        }
        center.playCommand.addTarget { _ in
            Task { @MainActor in handlers.play() }
            return .success
        }
        center.pauseCommand.addTarget { _ in
            Task { @MainActor in handlers.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { _ in
            Task { @MainActor in handlers.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { _ in
            Task { @MainActor in handlers.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let time = event.positionTime
            Task { @MainActor in handlers.seek(time) }
            return .success
        }
    }

    // MARK: - Now Playing Info

    /// Publishes `track`, or clears the panel when it's `nil`.
    func update(_ track: Track?) {
        guard let track else {
            artworkTask?.cancel()
            artworkURL = nil
            currentArtwork = nil
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return
        }

        var payload: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyPlaybackRate: track.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyIsLiveStream: track.isLive,
        ]
        if !track.albumTitle.isEmpty {
            payload[MPMediaItemPropertyAlbumTitle] = track.albumTitle
        }
        if !track.composer.isEmpty {
            payload[MPMediaItemPropertyComposer] = track.composer
        }
        // A live broadcast has no length and no seekable position, so publishing
        // either would draw a scrubber the stream can't honor.
        if !track.isLive, track.duration > 0 {
            payload[MPMediaItemPropertyPlaybackDuration] = track.duration
            payload[MPNowPlayingInfoPropertyElapsedPlaybackTime] = track.elapsed
        }
        if let currentArtwork {
            payload[MPMediaItemPropertyArtwork] = currentArtwork
        }

        info.nowPlayingInfo = payload
        info.playbackState = track.isPlaying ? .playing : .paused

        loadArtworkIfNeeded(track.artwork)
    }

    /// Fetches the cover for the panel. MusicKit's `Artwork` is a URL template
    /// rather than image data, and `ArtworkImage` only renders in SwiftUI, so the
    /// bitmap has to be pulled down by hand for `MPMediaItemArtwork`.
    private func loadArtworkIfNeeded(_ artwork: Artwork?) {
        let url = artwork?.url(width: 512, height: 512)
        guard url != artworkURL else { return }

        artworkTask?.cancel()
        artworkURL = url
        currentArtwork = nil
        guard let url else { return }

        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled,
                  let image = NSImage(data: data),
                  let self,
                  // Discard if the track changed while the image was in flight.
                  self.artworkURL == url
            else { return }

            let item = Self.makeArtwork(image)
            self.currentArtwork = item
            // Republish so the cover appears now rather than at the next change.
            guard var payload = self.info.nowPlayingInfo else { return }
            payload[MPMediaItemPropertyArtwork] = item
            self.info.nowPlayingInfo = payload
        }
    }

    /// Wraps `image` for the Now Playing panel.
    ///
    /// Deliberately `nonisolated`: the request handler must not inherit this
    /// target's default main-actor isolation, because MediaPlayer calls it on its
    /// own private queue while serializing the info dictionary. Built inline, the
    /// closure picks up `@MainActor` and Swift 6's executor check traps the
    /// process the first time a cover is published.
    private nonisolated static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
