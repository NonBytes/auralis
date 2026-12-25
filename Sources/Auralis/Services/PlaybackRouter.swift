import Foundation
import Combine

struct LiveTrackMetadata: Equatable {
    let videoId: String
    let title: String
    let artist: String
    let album: String
    let artworkURL: String
    let duration: Double

    static let empty = LiveTrackMetadata(videoId: "", title: "", artist: "", album: "", artworkURL: "", duration: 0)
    var isValid: Bool {
        !title.isEmpty && title != "YouTube Music" && title != "Auralis" && title != "Spotify" && title != "Apple Music"
    }
}

/// Unified playback command router that transparently dispatches controls to
/// YouTube Music (WKWebView), Spotify.app, or Apple Music.app, and tracks whichever app
/// is actively playing so Toolbar transport controls & Listening Stats always follow the live music source.
@MainActor
final class PlaybackRouter: ObservableObject {
    @Published private(set) var liveControllingSource: MusicSource
    @Published private(set) var liveIsPlaying: Bool = false
    @Published private(set) var liveIsMuted: Bool = false
    @Published private(set) var liveTrackTitle: String = ""
    @Published private(set) var liveTrack: LiveTrackMetadata = .empty

    private let settings: AppSettings
    private let playbackState: PlaybackState
    let webViewController: WebViewController
    let externalBridge: ExternalPlayerBridge
    var onBeforePlaySource: ((MusicSource) -> Void)?

    private var lastPlayingSource: MusicSource?
    private var cancellables = Set<AnyCancellable>()

    init(
        settings: AppSettings,
        playbackState: PlaybackState,
        webViewController: WebViewController,
        externalBridge: ExternalPlayerBridge
    ) {
        self.settings = settings
        self.playbackState = playbackState
        self.webViewController = webViewController
        self.externalBridge = externalBridge
        self.liveControllingSource = settings.activeMusicSource

        webViewController.onWebPlaybackStateChanged = { [weak self] in
            self?.refreshLiveTransportState()
        }
        externalBridge.onAnySourceStateChanged = { [weak self] in
            self?.refreshLiveTransportState()
        }
        settings.$activeMusicSource
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshLiveTransportState()
            }
            .store(in: &cancellables)
    }

    var activeSource: MusicSource {
        settings.activeMusicSource
    }

    /// Returns the accurate playback position for whichever app is currently playing —
    /// even when the user is viewing a different tab in Auralis.
    func liveEstimatedPosition() -> Double {
        if liveControllingSource == activeSource {
            return playbackState.clock.currentTime
        }
        if liveControllingSource == .youtubeMusic {
            return webViewController.estimatedWebPosition()
        }
        return externalBridge.estimatedPosition(for: liveControllingSource)
    }

    func refreshLiveTransportState() {
        let playingSrc: MusicSource?
        if webViewController.isWebPlaying {
            playingSrc = .youtubeMusic
        } else if externalBridge.isSpotifyPlaying {
            playingSrc = .spotify
        } else if externalBridge.isAppleMusicPlaying {
            playingSrc = .appleMusic
        } else {
            playingSrc = nil
        }

        if let playing = playingSrc {
            lastPlayingSource = playing
        }

        let target = playingSrc ?? lastPlayingSource ?? settings.activeMusicSource
        let playing = (playingSrc != nil)
        let muted: Bool = (target == .youtubeMusic)
            ? webViewController.isWebMuted
            : externalBridge.isMuted(for: target)
        let track: LiveTrackMetadata = (target == .youtubeMusic)
            ? webViewController.lastWebTrack
            : externalBridge.trackMetadata(for: target)
        let title = track.isValid ? track.title : (
            (target == .youtubeMusic) ? webViewController.lastWebTitle : externalBridge.trackTitle(for: target)
        )

        if liveControllingSource != target { liveControllingSource = target }
        if liveIsPlaying != playing { liveIsPlaying = playing }
        if liveIsMuted != muted { liveIsMuted = muted }
        if liveTrackTitle != title { liveTrackTitle = title }
        if liveTrack != track { liveTrack = track }
    }

    // MARK: - Live-Playing Transport Controls (works across tabs!)

    func livePlayPause() {
        let target = liveControllingSource
        if !liveIsPlaying {
            onBeforePlaySource?(target)
        }
        if target == .youtubeMusic {
            webViewController.playPause()
        } else {
            externalBridge.playPause(for: target)
        }
        refreshLiveTransportState()
    }

    func livePreviousTrack() {
        let target = liveControllingSource
        if target == .youtubeMusic {
            webViewController.previousTrack()
        } else {
            externalBridge.previousTrack(for: target)
        }
    }

    func liveNextTrack() {
        let target = liveControllingSource
        if target == .youtubeMusic {
            webViewController.nextTrack()
        } else {
            externalBridge.nextTrack(for: target)
        }
    }

    func liveToggleMute() {
        let target = liveControllingSource
        if target == .youtubeMusic {
            webViewController.toggleMute()
        } else {
            externalBridge.toggleMute(for: target)
        }
        refreshLiveTransportState()
    }

    // MARK: - Active-Tab Commands

    func playPause() {
        if !playbackState.isPlaying {
            onBeforePlaySource?(activeSource)
        }
        if activeSource == .youtubeMusic { webViewController.playPause() } else { externalBridge.playPause() }
    }

    func play() {
        onBeforePlaySource?(activeSource)
        if activeSource == .youtubeMusic { webViewController.play() } else { externalBridge.play() }
    }

    func pause() {
        if activeSource == .youtubeMusic { webViewController.pause() } else { externalBridge.pause() }
    }

    func nextTrack() {
        if activeSource == .youtubeMusic { webViewController.nextTrack() } else { externalBridge.nextTrack() }
    }

    func previousTrack() {
        if activeSource == .youtubeMusic { webViewController.previousTrack() } else { externalBridge.previousTrack() }
    }

    func seek(to seconds: Double) {
        if activeSource == .youtubeMusic { webViewController.seek(to: seconds) } else { externalBridge.seek(to: seconds) }
    }

    func setVolume(_ percent: Double) {
        if activeSource == .youtubeMusic { webViewController.setVolume(percent) } else { externalBridge.setVolume(percent) }
    }

    func adjustVolume(by delta: Double) {
        setVolume(playbackState.volume + delta)
    }

    func toggleMute() {
        if activeSource == .youtubeMusic { webViewController.toggleMute() } else { externalBridge.toggleMute() }
    }

    func toggleLike() {
        if activeSource == .youtubeMusic { webViewController.toggleLike() }
    }

    func fadeOutAndPause(durationMs: Int = 4500) {
        if activeSource == .youtubeMusic {
            webViewController.fadeOutAndPause(durationMs: durationMs)
        } else {
            externalBridge.fadeOutAndPause(durationMs: durationMs)
        }
    }

    func forceSync() {
        if activeSource == .youtubeMusic {
            webViewController.forceSync()
        } else {
            externalBridge.refreshStateNow()
        }
    }

    func search(_ query: String) {
        if activeSource == .youtubeMusic {
            webViewController.searchInYouTubeMusic(query)
        } else {
            externalBridge.searchInTargetApp(query)
        }
    }

    /// Builds a clean search query from the currently playing song for Cross-App Song Jumping.
    nonisolated static func crossAppSearchQuery(title: String, artist: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return a }
        if a.isEmpty { return t }
        return "\(a) \(t)"
    }

    /// Opens the currently playing song in another music app (YouTube Music, Spotify, or Apple Music).
    func jumpCurrentTrack(to target: MusicSource) {
        let query = Self.crossAppSearchQuery(title: playbackState.title, artist: playbackState.artist)
        guard !query.isEmpty else { return }
        settings.activeMusicSource = target
        switch target {
        case .youtubeMusic:
            webViewController.searchInYouTubeMusic(query)
        case .spotify, .appleMusic:
            externalBridge.searchInTargetApp(query, for: target)
        }
    }

    func cleanShareURL() -> String? {
        switch activeSource {
        case .youtubeMusic:
            guard !playbackState.videoId.isEmpty else { return nil }
            return "https://music.youtube.com/watch?v=\(playbackState.videoId)"
        case .spotify, .appleMusic:
            let url = externalBridge.externalTrackURL
            return url.isEmpty ? nil : url
        }
    }
}
