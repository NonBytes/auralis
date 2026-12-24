import AppKit
import Foundation

/// Automatically pauses playback on Screen Lock / System Sleep and on Audio Output Device switches
/// (e.g., unplugging headphones or disconnecting AirPods), and triggers Per-Device Auto-PEQ switches.
@MainActor
final class AutoPauseService {
    private let playbackState: PlaybackState
    private let settings: AppSettings
    private let peqStore: PEQStore
    private weak var router: PlaybackRouter?
    private let onHUDNotice: (_ icon: String, _ title: String, _ subtitle: String) -> Void

    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    init(
        playbackState: PlaybackState,
        settings: AppSettings,
        peqStore: PEQStore,
        router: PlaybackRouter,
        onHUDNotice: @escaping (_ icon: String, _ title: String, _ subtitle: String) -> Void
    ) {
        self.playbackState = playbackState
        self.settings = settings
        self.peqStore = peqStore
        self.router = router
        self.onHUDNotice = onHUDNotice

        installScreenAndSleepObservers()
    }

    func stop() {
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        distributedObservers.removeAll()

        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    private func installScreenAndSleepObservers() {
        let lockObs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pauseIfPlayingForLock()
            }
        }
        distributedObservers.append(lockObs)

        let sleepObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pauseIfPlayingForLock()
            }
        }

        let displaySleepObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pauseIfPlayingForLock()
            }
        }

        workspaceObservers.append(contentsOf: [sleepObs, displaySleepObs])
    }

    private func pauseIfPlayingForLock() {
        guard settings.autoPauseOnLock, playbackState.isPlaying else { return }
        router?.pause()
    }

    func handleOutputDeviceChanged(oldUID: String, newUID: String, newName: String) {
        // Save previous device's volume before switching
        if settings.perDeviceVolumeEnabled && !oldUID.isEmpty && !playbackState.isMuted {
            settings.saveVolume(playbackState.volume, forDeviceUID: oldUID)
        }

        var didPause = false
        if settings.autoPauseOnDeviceChange && playbackState.isPlaying {
            router?.pause()
            didPause = true
        }

        // Restore saved volume for the new output device (prevents sudden ear-blasting on sensitive IEMs/headphones)
        var restoredVolText: String? = nil
        if settings.perDeviceVolumeEnabled, let savedVol = settings.savedVolume(forDeviceUID: newUID) {
            router?.setVolume(savedVol)
            restoredVolText = "Vol \(Int(round(savedVol)))%"
        }

        var switchedPEQName: String? = nil
        if settings.autoSwitchPEQByDevice {
            switchedPEQName = peqStore.applyBindingIfPresent(forDeviceUID: newUID)
        }

        var details: [String] = [newName]
        if let v = restoredVolText { details.append(v) }
        if didPause { details.append("Auto-Paused") }

        if let peqName = switchedPEQName {
            onHUDNotice("slider.horizontal.3", "PEQ → \(peqName)", details.joined(separator: " • "))
        } else if didPause {
            onHUDNotice("pause.circle.fill", "Auto-Paused", details.joined(separator: " • "))
        } else if let v = restoredVolText {
            onHUDNotice("speaker.wave.2.fill", "Audio → \(newName)", "Restored \(v)")
        }
    }
}
