import Foundation

/// Prevents macOS App Nap from throttling WKWebView audio playback only while music is actively playing,
/// allowing macOS to save battery normally when playback is paused.
@MainActor
final class BackgroundActivityManager {
    private var activityToken: NSObjectProtocol?

    func setPlaybackActive(_ isPlaying: Bool) {
        if isPlaying {
            beginPreventingAppNap()
        } else {
            endPreventingAppNap()
        }
    }

    func beginPreventingAppNap() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Keep Auralis audio playing smoothly when window is hidden"
        )
    }

    func endPreventingAppNap() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }
}
