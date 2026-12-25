import Foundation
import AppKit
import MediaPlayer
import Combine

/// Integrates with macOS Now Playing (Control Center / Lock Screen) and hardware Media Keys / headphones.
/// Caches MPMediaItemArtwork and avoids spamming MPNowPlayingInfoCenter on normal playback ticks
/// (macOS automatically extrapolates elapsed time from playbackRate).
@MainActor
final class MediaKeyService {
    private let playbackState: PlaybackState
    private weak var router: PlaybackRouter?
    private var cancellables = Set<AnyCancellable>()

    private var cachedArtworkURL: String = ""
    private var cachedMPArtwork: MPMediaItemArtwork? = nil
    private var lastReportedElapsed: Double = 0
    private var lastReportDate: Date = .distantPast
    private var lastReportedPlaying: Bool = false

    init(playbackState: PlaybackState, router: PlaybackRouter) {
        self.playbackState = playbackState
        self.router = router
        setupRemoteCommands()
        observePlaybackState()
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.router?.play() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.router?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.router?.playPause() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.router?.nextTrack() }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.router?.previousTrack() }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = positionEvent.positionTime
            Task { @MainActor in self?.router?.seek(to: targetTime) }
            return .success
        }

        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
    }

    private func observePlaybackState() {
        // Metadata, artwork, play state, and duration changes always push immediately
        Publishers.CombineLatest4(
            playbackState.$title,
            playbackState.$artist,
            playbackState.$isPlaying,
            playbackState.$artworkImage
        )
        .combineLatest(
            Publishers.CombineLatest(playbackState.clock.$duration, playbackState.$hasTrack)
        )
        .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.updateNowPlayingInfo()
        }
        .store(in: &cancellables)

        // Only push on currentTime if user seeked (drift > 2.5s from OS-extrapolated playback position)
        playbackState.clock.$currentTime
            .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
            .sink { [weak self] currentTime in
                guard let self = self, self.playbackState.hasTrack else { return }
                let expected: Double
                if self.lastReportedPlaying {
                    expected = self.lastReportedElapsed + Date().timeIntervalSince(self.lastReportDate)
                } else {
                    expected = self.lastReportedElapsed
                }
                if abs(currentTime - expected) > 2.5 {
                    self.updateNowPlayingInfo()
                }
            }
            .store(in: &cancellables)
    }

    private func updateNowPlayingInfo() {
        let infoCenter = MPNowPlayingInfoCenter.default()

        // External desktop apps (Spotify, Apple Music, TIDAL) publish their own native
        // Now Playing info to macOS Control Center / MediaRemote. Publishing from Auralis
        // while an external app is active hijacks MediaRemote's active client to Auralis
        // and breaks `media-control` targeting and hardware media keys.
        if let router = router, router.activeSource.isExternalApp {
            if infoCenter.nowPlayingInfo != nil || infoCenter.playbackState != .stopped {
                infoCenter.playbackState = .stopped
                infoCenter.nowPlayingInfo = nil
            }
            return
        }

        guard playbackState.hasTrack else {
            infoCenter.playbackState = .stopped
            infoCenter.nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: playbackState.title,
            MPMediaItemPropertyArtist: playbackState.artist,
            MPMediaItemPropertyMediaType: MPMediaType.music.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playbackState.currentTime,
            MPMediaItemPropertyPlaybackDuration: playbackState.duration,
            MPNowPlayingInfoPropertyPlaybackRate: playbackState.isPlaying ? 1.0 : 0.0
        ]

        if !playbackState.album.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = playbackState.album
        }

        if let artworkImage = playbackState.artworkImage {
            if cachedArtworkURL != playbackState.artworkURL || cachedMPArtwork == nil {
                cachedArtworkURL = playbackState.artworkURL
                let size = artworkImage.size
                cachedMPArtwork = MPMediaItemArtwork(boundsSize: size) { _ in artworkImage }
            }
            if let mpArtwork = cachedMPArtwork {
                info[MPMediaItemPropertyArtwork] = mpArtwork
            }
        }

        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = playbackState.isPlaying ? .playing : .paused
        lastReportedElapsed = playbackState.currentTime
        lastReportDate = Date()
        lastReportedPlaying = playbackState.isPlaying
    }
}
