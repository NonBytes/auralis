import Foundation
import SwiftUI

enum MusicSource: String, Codable, CaseIterable, Identifiable {
    case youtubeMusic = "youtubeMusic"
    case spotify = "spotify"
    case appleMusic = "appleMusic"
    case localFiles = "localFiles"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .youtubeMusic: return "YouTube Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .localFiles: return "Local Lossless"
        }
    }

    var shortName: String {
        switch self {
        case .youtubeMusic: return "YT Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .localFiles: return "Local"
        }
    }

    var iconName: String {
        switch self {
        case .youtubeMusic: return "play.circle.fill"
        case .spotify: return "dot.radiowaves.left.and.right"
        case .appleMusic: return "music.note"
        case .localFiles: return "opticaldisc.fill"
        }
    }

    var externalBundleID: String? {
        switch self {
        case .youtubeMusic, .localFiles: return nil
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        }
    }

    /// True for third-party macOS desktop apps controlled via Automation / Distributed Notifications.
    var isExternalApp: Bool {
        externalBundleID != nil
    }

    /// True for sources rendered/played directly inside Auralis (YouTube Music & Local Lossless).
    var isBuiltInSource: Bool {
        !isExternalApp
    }

    var shortcutHint: String {
        switch self {
        case .youtubeMusic: return "⌥⌘1"
        case .spotify: return "⌥⌘2"
        case .appleMusic: return "⌥⌘3"
        case .localFiles: return "⌥⌘4"
        }
    }

    var accentColor: Color {
        switch self {
        case .youtubeMusic: return YTMTheme.red
        case .spotify: return Color(red: 0.11, green: 0.73, blue: 0.33)
        case .appleMusic: return Color(red: 0.98, green: 0.14, blue: 0.24)
        case .localFiles: return Color(red: 0.96, green: 0.62, blue: 0.04)
        }
    }
}
