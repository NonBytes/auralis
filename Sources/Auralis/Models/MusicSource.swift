import Foundation
import SwiftUI

enum MusicSource: String, Codable, CaseIterable, Identifiable {
    case youtubeMusic = "youtubeMusic"
    case spotify = "spotify"
    case appleMusic = "appleMusic"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .youtubeMusic: return "YouTube Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        }
    }

    var shortName: String {
        switch self {
        case .youtubeMusic: return "YT Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        }
    }

    var iconName: String {
        switch self {
        case .youtubeMusic: return "play.circle.fill"
        case .spotify: return "dot.radiowaves.left.and.right"
        case .appleMusic: return "music.note"
        }
    }

    var externalBundleID: String? {
        switch self {
        case .youtubeMusic: return nil
        case .spotify: return "com.spotify.client"
        case .appleMusic: return "com.apple.Music"
        }
    }

    var accentColor: Color {
        switch self {
        case .youtubeMusic: return YTMTheme.red
        case .spotify: return Color(red: 0.11, green: 0.73, blue: 0.33)
        case .appleMusic: return Color(red: 0.98, green: 0.14, blue: 0.24)
        }
    }
}
