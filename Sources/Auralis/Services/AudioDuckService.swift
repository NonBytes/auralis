import Foundation
import Combine

/// Smooth one-tap Audio Ducking / Push-to-Duck service.
/// Gently drops playback volume to a quiet level (default 15%) for calls or quick conversations,
/// then restores the exact previous volume when toggled back.
@MainActor
final class AudioDuckService: ObservableObject {
    @Published private(set) var isDucked: Bool = false
    @Published var duckTargetPercent: Double = 15.0

    private var savedVolume: Double?
    private weak var playbackState: PlaybackState?
    private weak var router: PlaybackRouter?
    private var onHUDNotice: ((_ icon: String, _ title: String, _ subtitle: String) -> Void)?

    func attach(
        playbackState: PlaybackState,
        router: PlaybackRouter,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.playbackState = playbackState
        self.router = router
        self.onHUDNotice = onHUDNotice
    }

    func toggle() {
        if isDucked {
            unduck()
        } else {
            duck()
        }
    }

    func duck() {
        guard !isDucked, let playbackState, let router else { return }
        let current = playbackState.volume
        guard current > duckTargetPercent else {
            // Even if already quieter than target, mark ducked cleanly without raising volume
            savedVolume = current
            isDucked = true
            return
        }
        savedVolume = current
        isDucked = true
        router.setVolume(duckTargetPercent)
        onHUDNotice?("speaker.wave.1.fill", "Audio Ducked (\(Int(round(duckTargetPercent)))%)", "Press again to restore \(Int(round(current)))%")
    }

    func unduck() {
        guard isDucked, let router else { return }
        let restore = savedVolume ?? 65.0
        savedVolume = nil
        isDucked = false
        router.setVolume(restore)
        onHUDNotice?("speaker.wave.3.fill", "Volume Restored", "Back to \(Int(round(restore)))%")
    }
}
