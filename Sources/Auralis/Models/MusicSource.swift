import Foundation
import SwiftUI

enum MusicSource: String, Codable, CaseIterable, Identifiable {
    case youtubeMusic = "youtubeMusic"
    case spotify = "spotify"
    case appleMusic = "appleMusic"
    case tidal = "tidal"
    case localFiles = "localFiles"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .youtubeMusic: return "YouTube Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .tidal: return "TIDAL"
        case .localFiles: return "Local Lossless"
        }
    }

    var shortName: String {
        switch self {
        case .youtubeMusic: return "YT Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .tidal: return "TIDAL"
        case .localFiles: return "Local"
        }
    }

    var iconName: String {
        switch self {
        case .youtubeMusic: return "play.circle.fill"
        case .spotify: return "dot.radiowaves.left.and.right"
        case .appleMusic: return "music.note"
        case .tidal: return "diamond.fill"
        case .localFiles: return "opticaldisc.fill"
        }
    }

    var externalBundleID: String? {
        switch self {
        case .youtubeMusic, .localFiles: return nil
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        case .tidal: return "com.tidal.desktop"
        }
    }

    /// True for third-party macOS desktop apps controlled via Automation / Distributed Notifications / MediaRemote.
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
        case .tidal: return "⌥⌘4"
        case .localFiles: return "⌥⌘5"
        }
    }

    var accentColor: Color {
        switch self {
        case .youtubeMusic: return YTMTheme.red
        case .spotify: return Color(red: 0.11, green: 0.73, blue: 0.33)
        case .appleMusic: return Color(red: 0.0, green: 0.48, blue: 1.0)
        case .tidal: return Color(red: 0.0, green: 0.78, blue: 0.88)
        case .localFiles: return Color(red: 0.96, green: 0.62, blue: 0.04)
        }
    }

    var accentForegroundColor: Color {
        self == .localFiles ? .black.opacity(0.88) : .white
    }
}
