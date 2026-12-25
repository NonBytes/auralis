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
        !title.isEmpty
            && title != "YouTube Music"
            && title != "Auralis"
            && title != "Spotify"
            && title != "Apple Music"
            && title != "TIDAL"
            && title != "TIDAL Connected · DSP Active"
            && title != "Local Lossless"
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
    private(set) weak var localPlayer: LocalLosslessPlayerService?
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

    func attachLocalPlayer(_ player: LocalLosslessPlayerService) {
        self.localPlayer = player
        player.onStateChanged = { [weak self] in
            self?.refreshLiveTransportState()
        }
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
        switch liveControllingSource {
        case .youtubeMusic:
            return webViewController.estimatedWebPosition()
        case .localFiles:
            return localPlayer?.estimatedPosition() ?? 0
        case .spotify, .appleMusic, .tidal:
            return externalBridge.estimatedPosition(for: liveControllingSource)
        }
    }

    func refreshLiveTransportState() {
        let playingSrc: MusicSource?
        if webViewController.isWebPlaying {
            playingSrc = .youtubeMusic
        } else if localPlayer?.isPlaying == true {
            playingSrc = .localFiles
        } else if externalBridge.isSpotifyPlaying {
            playingSrc = .spotify
        } else if externalBridge.isAppleMusicPlaying {
            playingSrc = .appleMusic
        } else if externalBridge.isTidalPlaying {
            playingSrc = .tidal
        } else {
            playingSrc = nil
        }

        if let playing = playingSrc {
            lastPlayingSource = playing
        }

        let target = playingSrc ?? lastPlayingSource ?? settings.activeMusicSource
        let playing = (playingSrc != nil)
        let muted: Bool
        let track: LiveTrackMetadata
        let rawTitle: String
        switch target {
        case .youtubeMusic:
            muted = webViewController.isWebMuted
            track = webViewController.lastWebTrack
            rawTitle = webViewController.lastWebTitle
        case .localFiles:
            muted = localPlayer?.isMuted ?? false
            track = localPlayer?.currentTrackMetadata ?? .empty
            rawTitle = localPlayer?.currentTrackTitle ?? ""
        case .spotify, .appleMusic, .tidal:
            muted = externalBridge.isMuted(for: target)
            track = externalBridge.trackMetadata(for: target)
            rawTitle = externalBridge.trackTitle(for: target)
        }
        let title = track.isValid ? track.title : rawTitle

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
        switch target {
        case .youtubeMusic: webViewController.playPause()
        case .localFiles: localPlayer?.playPause()
        case .spotify, .appleMusic, .tidal: externalBridge.playPause(for: target)
        }
        refreshLiveTransportState()
    }

    func livePreviousTrack() {
        switch liveControllingSource {
        case .youtubeMusic: webViewController.previousTrack()
        case .localFiles: localPlayer?.previousTrack()
        case .spotify, .appleMusic, .tidal: externalBridge.previousTrack(for: liveControllingSource)
        }
    }

    func liveNextTrack() {
        switch liveControllingSource {
        case .youtubeMusic: webViewController.nextTrack()
        case .localFiles: localPlayer?.nextTrack()
        case .spotify, .appleMusic, .tidal: externalBridge.nextTrack(for: liveControllingSource)
        }
    }

    func liveSeek(to seconds: Double) {
        switch liveControllingSource {
        case .youtubeMusic: webViewController.seek(to: seconds)
        case .localFiles: localPlayer?.seek(to: seconds)
        case .spotify, .appleMusic, .tidal: externalBridge.seek(to: seconds, for: liveControllingSource)
        }
    }

    func liveToggleMute() {
        switch liveControllingSource {
        case .youtubeMusic: webViewController.toggleMute()
        case .localFiles: localPlayer?.toggleMute()
        case .spotify, .appleMusic, .tidal: externalBridge.toggleMute(for: liveControllingSource)
        }
        refreshLiveTransportState()
    }

    // MARK: - Active-Tab Commands

    func playPause() {
        if !playbackState.isPlaying {
            onBeforePlaySource?(activeSource)
        }
        switch activeSource {
        case .youtubeMusic: webViewController.playPause()
        case .localFiles: localPlayer?.playPause()
        case .spotify, .appleMusic, .tidal: externalBridge.playPause()
        }
    }

    func play() {
        onBeforePlaySource?(activeSource)
        switch activeSource {
        case .youtubeMusic: webViewController.play()
        case .localFiles: localPlayer?.play()
        case .spotify, .appleMusic, .tidal: externalBridge.play()
        }
    }

    func pause() {
        switch activeSource {
        case .youtubeMusic: webViewController.pause()
        case .localFiles: localPlayer?.pause()
        case .spotify, .appleMusic, .tidal: externalBridge.pause()
        }
    }

    func nextTrack() {
        switch activeSource {
        case .youtubeMusic: webViewController.nextTrack()
        case .localFiles: localPlayer?.nextTrack()
        case .spotify, .appleMusic, .tidal: externalBridge.nextTrack()
        }
    }

    func previousTrack() {
        switch activeSource {
        case .youtubeMusic: webViewController.previousTrack()
        case .localFiles: localPlayer?.previousTrack()
        case .spotify, .appleMusic, .tidal: externalBridge.previousTrack()
        }
    }

    func seek(to seconds: Double) {
        switch activeSource {
        case .youtubeMusic: webViewController.seek(to: seconds)
        case .localFiles: localPlayer?.seek(to: seconds)
        case .spotify, .appleMusic, .tidal: externalBridge.seek(to: seconds)
        }
    }

    func setVolume(_ percent: Double) {
        switch activeSource {
        case .youtubeMusic: webViewController.setVolume(percent)
        case .localFiles: localPlayer?.setVolume(percent)
        case .spotify, .appleMusic, .tidal: externalBridge.setVolume(percent)
        }
    }

    func adjustVolume(by delta: Double) {
        setVolume(playbackState.volume + delta)
    }

    func toggleMute() {
        switch activeSource {
        case .youtubeMusic: webViewController.toggleMute()
        case .localFiles: localPlayer?.toggleMute()
        case .spotify, .appleMusic, .tidal: externalBridge.toggleMute()
        }
    }

    func toggleLike() {
        if activeSource == .youtubeMusic { webViewController.toggleLike() }
    }

    func fadeOutAndPause(durationMs: Int = 4500) {
        switch activeSource {
        case .youtubeMusic: webViewController.fadeOutAndPause(durationMs: durationMs)
        case .localFiles: localPlayer?.pause()
        case .spotify, .appleMusic, .tidal: externalBridge.fadeOutAndPause(durationMs: durationMs)
        }
    }

    func forceSync() {
        switch activeSource {
        case .youtubeMusic: webViewController.forceSync()
        case .localFiles: localPlayer?.syncToPlaybackStateIfActive()
        case .spotify, .appleMusic, .tidal: externalBridge.refreshStateNow()
        }
    }

    func search(_ query: String) {
        switch activeSource {
        case .youtubeMusic: webViewController.searchInYouTubeMusic(query)
        case .localFiles: localPlayer?.searchQuery = query
        case .spotify, .appleMusic, .tidal: externalBridge.searchInTargetApp(query)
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

    /// Opens the currently playing song in another music source (auto-playing on YouTube Music, Apple Music Library, and Local Lossless when matched).
    func jumpCurrentTrack(to target: MusicSource) {
        let query = Self.crossAppSearchQuery(title: playbackState.title, artist: playbackState.artist)
        guard !query.isEmpty else { return }
        settings.activeMusicSource = target
        switch target {
        case .youtubeMusic:
            webViewController.searchAndAutoPlayInYouTubeMusic(query)
        case .localFiles:
            if localPlayer?.playMatchingTrack(title: playbackState.title, artist: playbackState.artist) != true {
                localPlayer?.searchQuery = playbackState.title
            }
        case .appleMusic:
            externalBridge.searchInTargetApp(query, for: .appleMusic, autoPlayTitle: playbackState.title)
        case .spotify, .tidal:
            externalBridge.searchInTargetApp(query, for: target)
        }
    }

    func cleanShareURL() -> String? {
        switch activeSource {
        case .youtubeMusic:
            guard !playbackState.videoId.isEmpty else { return nil }
            return "https://music.youtube.com/watch?v=\(playbackState.videoId)"
        case .localFiles:
            return nil
        case .spotify, .appleMusic, .tidal:
            let url = externalBridge.externalTrackURL
            return url.isEmpty ? nil : url
        }
    }
}
