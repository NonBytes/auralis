import Foundation
import AppKit
@preconcurrency import UserNotifications
import Combine

/// Posts macOS track-change banners with album artwork when the main window is hidden.
@MainActor
final class SongNotificationService: NSObject, UNUserNotificationCenterDelegate {
    private let playbackState: PlaybackState
    private let settings: AppSettings
    private let isMainWindowVisible: () -> Bool
    private let onActivateApp: () -> Void
    private var onPlayPauseAction: (() -> Void)?
    private var onNextTrackAction: (() -> Void)?
    private var onBookmarkAction: (() -> Void)?

    nonisolated private static let categoryID = "AURALIS_NOW_PLAYING"
    nonisolated private static let actionPlayPauseID = "ACTION_PLAY_PAUSE"
    nonisolated private static let actionNextID = "ACTION_NEXT"
    nonisolated private static let actionBookmarkID = "ACTION_BOOKMARK"

    private var lastNotifiedTrackKey: String = ""
    private var pendingNotificationTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private var isRunningInBundle: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    init(
        playbackState: PlaybackState,
        settings: AppSettings,
        isMainWindowVisible: @escaping () -> Bool,
        onActivateApp: @escaping () -> Void
    ) {
        self.playbackState = playbackState
        self.settings = settings
        self.isMainWindowVisible = isMainWindowVisible
        self.onActivateApp = onActivateApp
        super.init()

        guard isRunningInBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let playPauseAction = UNNotificationAction(identifier: Self.actionPlayPauseID, title: "Play / Pause", options: [])
        let nextAction = UNNotificationAction(identifier: Self.actionNextID, title: "Next Track", options: [])
        let bookmarkAction = UNNotificationAction(identifier: Self.actionBookmarkID, title: "Bookmark", options: [])
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [playPauseAction, nextAction, bookmarkAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])

        if settings.songNotificationsEnabled {
            requestAuthorizationIfNeeded()
        }

        settings.$songNotificationsEnabled
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if enabled {
                    self?.requestAuthorizationIfNeeded()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            playbackState.$hasTrack,
            playbackState.$isPlaying,
            playbackState.$title,
            playbackState.$artist
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] hasTrack, isPlaying, title, artist in
            self?.handleTrackUpdate(hasTrack: hasTrack, isPlaying: isPlaying, title: title, artist: artist)
        }
        .store(in: &cancellables)
    }

    func attachActionHandlers(
        onPlayPause: @escaping () -> Void,
        onNextTrack: @escaping () -> Void,
        onBookmark: @escaping () -> Void
    ) {
        self.onPlayPauseAction = onPlayPause
        self.onNextTrackAction = onNextTrack
        self.onBookmarkAction = onBookmark
    }

    private func requestAuthorizationIfNeeded() {
        guard isRunningInBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func handleTrackUpdate(hasTrack: Bool, isPlaying: Bool, title: String, artist: String) {
        guard isRunningInBundle,
              settings.songNotificationsEnabled,
              hasTrack,
              isPlaying,
              !title.isEmpty,
              title != "YouTube Music",
              title != "Spotify",
              title != "Apple Music",
              title != "TIDAL",
              title != "TIDAL Connected · DSP Active" else { return }

        let key = "\(title)|\(artist)"
        guard key != lastNotifiedTrackKey else { return }
        lastNotifiedTrackKey = key

        // Only notify when the main window is hidden (or app is inactive)
        guard !isMainWindowVisible() || !NSApp.isActive else { return }

        pendingNotificationTask?.cancel()
        pendingNotificationTask = Task { [weak self] in
            // Wait briefly so high-res artwork finishes loading before displaying the banner
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self = self else { return }
            self.deliverNotification(title: title, artist: artist, album: self.playbackState.album, artwork: self.playbackState.artworkImage)
        }
    }

    private func deliverNotification(title: String, artist: String, album: String, artwork: NSImage?) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] notifSettings in
            switch notifSettings.authorizationStatus {
            case .authorized, .provisional:
                break
            case .notDetermined:
                center.requestAuthorization(options: [.alert]) { granted, _ in
                    guard granted else { return }
                    Task { @MainActor [weak self] in
                        self?.deliverNotification(title: title, artist: artist, album: album, artwork: artwork)
                    }
                }
                return
            default:
                return
            }

            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = artist
            content.categoryIdentifier = Self.categoryID
            if !album.isEmpty {
                content.body = album
            }

            if let artwork = artwork, let fileURL = Self.writeTempArtwork(artwork) {
                if let attachment = try? UNNotificationAttachment(identifier: "artwork-\(UUID().uuidString)", url: fileURL, options: nil) {
                    content.attachments = [attachment]
                } else {
                    try? FileManager.default.removeItem(at: fileURL)
                }
            }

            // Use fixed identifier so new songs replace the previous banner cleanly
            let request = UNNotificationRequest(
                identifier: "auralis-now-playing",
                content: content,
                trigger: nil
            )
            center.add(request, withCompletionHandler: nil)
        }
    }

    nonisolated private static func writeTempArtwork(_ image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        // `UNNotificationAttachment` moves the source file into Apple's store,
        // so each notification needs a unique temp filename (avoids collision/missing-file bugs).
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("auralis-np-\(UUID().uuidString).png")
        do {
            try pngData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionID = response.actionIdentifier
        Task { @MainActor in
            switch actionID {
            case Self.actionPlayPauseID:
                self.onPlayPauseAction?()
            case Self.actionNextID:
                self.onNextTrackAction?()
            case Self.actionBookmarkID:
                self.onBookmarkAction?()
            default:
                self.onActivateApp()
            }
        }
        completionHandler()
    }
}
