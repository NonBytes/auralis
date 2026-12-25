import Foundation
import Carbon.HIToolbox
import AppKit

enum DSPAudioScope: String, Codable, CaseIterable, Identifiable {
    case selectedApps = "selectedApps"
    case systemWide = "systemWide"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .selectedApps: return "Selected Apps"
        case .systemWide: return "All Mac Audio"
        }
    }

    var iconName: String {
        switch self {
        case .selectedApps: return "app.badge.checkmark"
        case .systemWide: return "speaker.wave.3.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .selectedApps: return "Music Hub + any custom apps you pick"
        case .systemWide: return "All macOS audio (with optional exclusions)"
        }
    }
}

struct CustomAudioApp: Identifiable, Codable, Hashable {
    let bundleID: String
    let name: String

    var id: String { bundleID }
}

enum CrossfeedMode: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case light = "light"
    case medium = "medium"
    case studio = "studio"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .light: return "Light"
        case .medium: return "Medium"
        case .studio: return "Studio"
        }
    }

    /// Low-pass cutoff frequency (Hz) and crossfeed level (linear ratio) modeled on BS2B / Jan Meier crossfeed.
    var parameters: (cutoffHz: Double, feedLinear: Double, delayMs: Double) {
        switch self {
        case .off: return (700, 0.0, 0.0)
        case .light: return (700, 0.28, 0.24)   // Subtle natural soundstage (great for HD 800 S)
        case .medium: return (700, 0.42, 0.26)  // Classic Jan Meier / BS2B default
        case .studio: return (650, 0.56, 0.28)  // Strong nearfield speaker simulation
        }
    }
}

enum SpatialAudioMode: String, Codable, CaseIterable, Identifiable {
    case off = "off"
    case studio = "studio"
    case cinema = "cinema"
    case concert = "concert"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .studio: return "Studio"
        case .cinema: return "Cinema"
        case .concert: return "Concert"
        }
    }

    var subtitle: String {
        switch self {
        case .off: return "Bit-transparent stereo bypass"
        case .studio: return "Tight nearfield room externalization"
        case .cinema: return "Wide 3D surround soundstage"
        case .concert: return "Expansive acoustic live hall"
        }
    }

    var next: SpatialAudioMode {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    /// Calibrated acoustic virtualization parameters for binaural width, early reflections & 4-channel Hadamard FDN.
    var parameters: (
        baseMix: Double,
        earlyGain: Double,
        fdnGain: Double,
        fdnFeedback: Double,
        wallCutoffHz: Double,
        dampCutoffHz: Double,
        delayScale: Double,
        widthBoost: Double
    ) {
        switch self {
        case .off:
            return (0.0, 0.0, 0.0, 0.0, 5000, 4000, 1.0, 1.0)
        case .studio:
            // Tight nearfield control room: laser-focused vocal + clear out-of-head room cues
            return (1.0, 0.42, 0.24, 0.48, 6500, 5000, 0.72, 1.35)
        case .cinema:
            // Expansive 3D surround stage: dramatic wrap-around width + warm room depth
            return (1.0, 0.58, 0.44, 0.68, 5200, 3800, 1.05, 1.65)
        case .concert:
            // Grand acoustic concert hall: spacious early reflections + lush damped 3D hall tail
            return (1.0, 0.62, 0.66, 0.81, 4500, 3000, 1.42, 1.80)
        }
    }
}

struct GlobalHotKeyBinding: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier mask (cmdKey, optionKey, controlKey, shiftKey)

    var displayString: String {
        var out = ""
        if (modifiers & UInt32(controlKey)) != 0 { out += "⌃" }
        if (modifiers & UInt32(optionKey)) != 0 { out += "⌥" }
        if (modifiers & UInt32(shiftKey)) != 0 { out += "⇧" }
        if (modifiers & UInt32(cmdKey)) != 0 { out += "⌘" }
        out += Self.keyName(for: keyCode)
        return out
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }

    static func keyName(for code: UInt32) -> String {
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(code))"
        }
    }
}

struct GlobalHotKeyMap: Codable, Equatable {
    var playPause: GlobalHotKeyBinding
    var nextTrack: GlobalHotKeyBinding
    var previousTrack: GlobalHotKeyBinding
    var toggleMiniPlayer: GlobalHotKeyBinding
    var toggleMainWindow: GlobalHotKeyBinding
    var togglePEQ: GlobalHotKeyBinding
    var switchPEQSlot: GlobalHotKeyBinding
    var toggleAmbientMixer: GlobalHotKeyBinding
    var toggleDesktopLyrics: GlobalHotKeyBinding
    var toggleDuck: GlobalHotKeyBinding

    static let defaults = GlobalHotKeyMap(
        playPause: GlobalHotKeyBinding(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
        nextTrack: GlobalHotKeyBinding(keyCode: UInt32(kVK_RightArrow), modifiers: UInt32(controlKey | optionKey)),
        previousTrack: GlobalHotKeyBinding(keyCode: UInt32(kVK_LeftArrow), modifiers: UInt32(controlKey | optionKey)),
        toggleMiniPlayer: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(controlKey | optionKey)),
        toggleMainWindow: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_Y), modifiers: UInt32(controlKey | optionKey)),
        togglePEQ: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey)),
        switchPEQSlot: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey)),
        toggleAmbientMixer: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey)),
        toggleDesktopLyrics: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey)),
        toggleDuck: GlobalHotKeyBinding(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(controlKey | optionKey))
    )

    private enum CodingKeys: String, CodingKey {
        case playPause, nextTrack, previousTrack, toggleMiniPlayer, toggleMainWindow, togglePEQ, switchPEQSlot, toggleAmbientMixer, toggleDesktopLyrics, toggleDuck
    }

    init(
        playPause: GlobalHotKeyBinding,
        nextTrack: GlobalHotKeyBinding,
        previousTrack: GlobalHotKeyBinding,
        toggleMiniPlayer: GlobalHotKeyBinding,
        toggleMainWindow: GlobalHotKeyBinding,
        togglePEQ: GlobalHotKeyBinding = Self.defaults.togglePEQ,
        switchPEQSlot: GlobalHotKeyBinding = Self.defaults.switchPEQSlot,
        toggleAmbientMixer: GlobalHotKeyBinding = Self.defaults.toggleAmbientMixer,
        toggleDesktopLyrics: GlobalHotKeyBinding = Self.defaults.toggleDesktopLyrics,
        toggleDuck: GlobalHotKeyBinding = Self.defaults.toggleDuck
    ) {
        self.playPause = playPause
        self.nextTrack = nextTrack
        self.previousTrack = previousTrack
        self.toggleMiniPlayer = toggleMiniPlayer
        self.toggleMainWindow = toggleMainWindow
        self.togglePEQ = togglePEQ
        self.switchPEQSlot = switchPEQSlot
        self.toggleAmbientMixer = toggleAmbientMixer
        self.toggleDesktopLyrics = toggleDesktopLyrics
        self.toggleDuck = toggleDuck
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.playPause = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .playPause) ?? Self.defaults.playPause
        self.nextTrack = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .nextTrack) ?? Self.defaults.nextTrack
        self.previousTrack = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .previousTrack) ?? Self.defaults.previousTrack
        self.toggleMiniPlayer = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .toggleMiniPlayer) ?? Self.defaults.toggleMiniPlayer
        self.toggleMainWindow = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .toggleMainWindow) ?? Self.defaults.toggleMainWindow
        self.togglePEQ = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .togglePEQ) ?? Self.defaults.togglePEQ
        self.switchPEQSlot = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .switchPEQSlot) ?? Self.defaults.switchPEQSlot
        self.toggleAmbientMixer = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .toggleAmbientMixer) ?? Self.defaults.toggleAmbientMixer
        self.toggleDesktopLyrics = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .toggleDesktopLyrics) ?? Self.defaults.toggleDesktopLyrics
        self.toggleDuck = try c.decodeIfPresent(GlobalHotKeyBinding.self, forKey: .toggleDuck) ?? Self.defaults.toggleDuck
    }
}
