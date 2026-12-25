import AppKit
import SwiftUI

@MainActor
final class HelpGuideWindowController: NSWindowController {
    private let version: String
    private let makeView: () -> HelpGuideView

    init(version: String) {
        self.version = version
        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Auralis Guide & Features"
        window.minSize = NSSize(width: 580, height: 480)
        window.isReleasedWhenClosed = false
        window.center()

        var closeHandler: (() -> Void) = {}
        self.makeView = {
            HelpGuideView(version: version, onClose: { closeHandler() })
        }
        super.init(window: window)
        closeHandler = { [weak self] in
            self?.window?.orderOut(nil)
            self?.window?.setContentViewControllerPreservingFrame(nil)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        guard let window else { return }
        if window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeView()))
        }
        window.bringToFrontAndFocus(forceFront: false)
    }
}

private struct GuideItem: Identifiable {
    let name: String
    let detail: String
    var keys: String? = nil

    var id: String { name }
}

private struct GuideSection: Identifiable {
    let id: String
    let icon: String
    let title: String
    var keys: String? = nil
    let items: [GuideItem]
}

struct HelpGuideView: View {
    @Environment(\.colorScheme) private var colorScheme
    let version: String
    let onClose: () -> Void

    @State private var searchQuery: String = ""

    private var cardBg: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    private static let sections: [GuideSection] = [
        GuideSection(
            id: "hub",
            icon: "music.note.house.fill",
            title: "5-Source Unified Music Hub",
            items: [
                GuideItem(
                    name: "YouTube Music / Spotify / Apple Music / TIDAL / Local Lossless",
                    detail: "Switch tabs instantly using the top toolbar pill or shortcuts. Drag & drop FLAC, ALAC, WAV, AIFF, M4A, or MP3 files/folders into Local for Direct-to-DSP or Bit-Perfect playback with auto DAC sample-rate matching.",
                    keys: "⌥⌘1 / ⌥⌘2 / ⌥⌘3 / ⌥⌘4 / ⌥⌘5"
                ),
                GuideItem(
                    name: "Unified Toolbar Transport",
                    detail: "Live pill always controls whichever app is actively playing, even while browsing another tab."
                ),
                GuideItem(
                    name: "Cross-App Song Jumper",
                    detail: "Open Command Palette or right-click the Dock icon → Open Current Song In… to jump the playing song to another service.",
                    keys: "⌘K"
                ),
                GuideItem(
                    name: "Smart Exclusive Playback",
                    detail: "Starting playback in one app pauses the others automatically without launching closed apps."
                )
            ]
        ),
        GuideSection(
            id: "eq",
            icon: "slider.horizontal.3",
            title: "Audio & EQ Studio",
            keys: "⇧⌘E",
            items: [
                GuideItem(
                    name: "Simple EQ (Default)",
                    detail: "12 one-click sound presets (Flat, Bass Boost, Vocal, Warm, Pop, Rock, etc.), 10-band graphic sliders (31 Hz–16 kHz), Quick Bass/Treble tone, and Spatial Sound."
                ),
                GuideItem(
                    name: "Anti-Clip Headroom",
                    detail: "Automatically adjusts preamp headroom whenever you boost EQ bands so audio stays clean without distortion."
                ),
                GuideItem(
                    name: "Pro Parametric EQ",
                    detail: "Switch to Pro mode for 20 bands (24 stages), 8 filter types, 12/24/48 dB/oct slopes, Mid/Side EQ, Dynamic EQ, FIR convolution (.wav/.aif/.flac), and Auto-EQ Curve Matcher."
                ),
                GuideItem(
                    name: "AutoEQ Cloud & Bindings",
                    detail: "Browse 8,850+ headphone/IEM profiles with curve preview. Bind specific EQ profiles automatically to output devices, music sources, or external apps."
                ),
                GuideItem(
                    name: "Audiophile Toolkit & Listening Comfort",
                    detail: "Binaural Spatial Audio (Studio/Cinema/Concert), BS2B Crossfeed, Tube Warmth, Stereo Width, Balance, Loudness Normalization, Night Mode (Late-Night Compressor), Headphone Volume Cap & Ear Fatigue Guard, Test Tone, and Double-Blind ABX test."
                ),
                GuideItem(
                    name: "Per-Track Auto-Memory & Manager",
                    detail: "Save per-song volume, playback speed, and intro/outro skip points via Command Palette (⌘K) or open the Track Memory Manager (Menu Bar bookmark button) to search, edit, or delete saved entries."
                ),
                GuideItem(
                    name: "Quick Mood Modes & Audio Ducking",
                    detail: "1-click macros (Coding, Late Night, Podcast, Cinema, or custom) combine EQ, Night Mode, Spatial, Crossfeed & Ambient. Use Duck in Menu Bar (or ⌃⌥D / ⌘K / auralis-cli duck) to temporarily drop volume to 15%."
                )
            ]
        ),
        GuideSection(
            id: "lyrics",
            icon: "quote.bubble.fill",
            title: "Lyrics, Overlays & Cinema Mode",
            items: [
                GuideItem(
                    name: "Synced Lyrics",
                    detail: "Automatic LRCLIB synced lyrics with 500-track offline disk cache, per-track offset sync, Romaji, and bilingual translation (TH/EN/JA/KO/ZH).",
                    keys: "⇧⌘K"
                ),
                GuideItem(
                    name: "Click-Through Desktop Lyrics (Dual-Line)",
                    detail: "Transparent floating karaoke line above all apps with optional second line for translation or Romaji. Unlock the padlock icon to drag position; adjust size & opacity in Menu Bar → Options."
                ),
                GuideItem(
                    name: "Song Moment Bookmarks Browser & Export LRC",
                    detail: "Hover any synced lyric line to bookmark that moment directly, search all saved bookmarks across songs in the Bookmarks Browser, and export synced lyrics as .lrc files.",
                    keys: "⌘K"
                ),
                GuideItem(
                    name: "Cinema Mode & Mini Player",
                    detail: "Ambient full artwork display with 30fps live RTA visualizer, floating PiP Mini Player, Notch Dynamic HUD, and live album-art Dock icon.",
                    keys: "⇧⌘N / ⇧⌘M"
                )
            ]
        ),
        GuideSection(
            id: "ambient",
            icon: "cloud.rain.fill",
            title: "Ambient Soundscapes, Timers & Focus",
            items: [
                GuideItem(
                    name: "Ambient Soundscapes Mixer",
                    detail: "Seamless loudness-normalized loops (Rain, Brown Noise, Pink Noise, Wind, Ocean, Fireplace) with 4 quick scenes and custom saved mixes. Open via Command Palette, Menu Bar → Options, or Dock menu.",
                    keys: "⌘K"
                ),
                GuideItem(
                    name: "Sleep Timer",
                    detail: "Countdown (15–60 min), End of Track, or After 2/3/5 tracks with smooth 4.5s fade-out and optional Sleep Mac when done."
                ),
                GuideItem(
                    name: "Focus Pomodoro + Auto-Ambient & A-B Loop",
                    detail: "Built-in focus timer cycles in Menu Bar Popover can auto-play your chosen Ambient scene and Warm EQ during Focus, fading out on break. Plus A-B looping for practice or replay.",
                    keys: "⌥⌘L"
                )
            ]
        ),
        GuideSection(
            id: "power",
            icon: "command",
            title: "Stats, Sync & Power Tools",
            items: [
                GuideItem(
                    name: "Listening Stats & Habits",
                    detail: "100% local listening history across all 3 apps with Swift Charts, Peak Listening window, 30-day Top Artists, daily streak, shareable Wrapped Card PNG, and CSV/JSON export.",
                    keys: "⇧⌘S"
                ),
                GuideItem(
                    name: "Command Palette",
                    detail: "Quickly run actions, switch sources, jump songs, replay recently played tracks, apply EQ presets, or control timers.",
                    keys: "⌘K"
                ),
                GuideItem(
                    name: "Scrobbling, Full Sync & CLI Companion",
                    detail: "Optional ListenBrainz / Last.fm scrobbling, Discord Rich Presence, actionable song notifications (Play/Pause, Next, Bookmark), iCloud Drive Sync & JSON Backup (profiles, stats, track memories, bookmarks & ambient presets), Local API, scripts/auralis-cli, auralis:// URL scheme, and extras/raycast Script Commands."
                ),
                GuideItem(
                    name: "Smart Dock & Menu Bar Audio Bars",
                    detail: "Live animated mini equalizer bars in the Menu Bar while playing. Right-click the Dock icon for transport, source switcher, Simple EQ presets, Cross-App Song Jumper, Desktop Lyrics, and Ambient Mixer."
                )
            ]
        )
    ]

    private static let shortcuts: [(action: String, keys: String)] = [
        ("Command Palette", "⌘K"),
        ("Switch Music Source", "⌥⌘1 / ⌥⌘2 / ⌥⌘3 / ⌥⌘4 / ⌥⌘5"),
        ("Audio & EQ Studio", "⇧⌘E"),
        ("Swap PEQ Compare Slot (A ↔ B)", "⌘B"),
        ("Synced Lyrics", "⇧⌘K"),
        ("Cinema Mode", "⇧⌘N"),
        ("Listening Stats", "⇧⌘S"),
        ("Mini Player", "⇧⌘M"),
        ("Audio-Only Mode", "⇧⌘A"),
        ("Always on Top", "⇧⌘T"),
        ("A-B Loop", "⌥⌘L"),
        ("Copy Clean Song Link", "⇧⌘C"),
        ("User Guide & Features", "⇧⌘/"),
        ("Settings", "⌘,"),
        ("Global: Play / Pause", "⌃⌥Space"),
        ("Global: Next / Previous", "⌃⌥→ / ⌃⌥←"),
        ("Global: PEQ On / Off & Slot A↔B", "⌃⌥E / ⌃⌥S"),
        ("Global: Ambient Mixer & Desktop Lyrics", "⌃⌥A / ⌃⌥L"),
        ("Global: Duck Audio (15%)", "⌃⌥D")
    ]

    private var filteredSections: [GuideSection] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Self.sections }
        return Self.sections.compactMap { section in
            if section.title.lowercased().contains(q) { return section }
            let hits = section.items.filter {
                $0.name.lowercased().contains(q)
                    || $0.detail.lowercased().contains(q)
                    || ($0.keys?.lowercased().contains(q) ?? false)
            }
            return hits.isEmpty ? nil : GuideSection(id: section.id, icon: section.icon, title: section.title, keys: section.keys, items: hits)
        }
    }

    private var filteredShortcuts: [(action: String, keys: String)] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Self.shortcuts }
        return Self.shortcuts.filter { $0.action.lowercased().contains(q) || $0.keys.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "questionmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auralis Guide & Features")
                        .font(.system(size: 16, weight: .bold))
                    Text("Version \(version) — Manual, features & keyboard shortcuts")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Search guide…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(width: 150)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.45)

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(filteredSections) { section in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 7) {
                                Image(systemName: section.icon)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(YTMTheme.red)
                                Text(section.title)
                                    .font(.system(size: 13.5, weight: .bold))
                                Spacer()
                                if let sectionKeys = section.keys {
                                    ShortcutKeycapsView(combo: sectionKeys)
                                }
                            }

                            ForEach(section.items) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(item.name)
                                            .font(.system(size: 12, weight: .semibold))
                                        if let itemKeys = item.keys {
                                            ShortcutKeycapsView(combo: itemKeys)
                                        }
                                    }
                                    Text(item.detail)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(cardBorder, lineWidth: 1))
                    }

                    if !filteredShortcuts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 7) {
                                Image(systemName: "keyboard.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(YTMTheme.red)
                                Text("Keyboard Shortcuts")
                                    .font(.system(size: 13.5, weight: .bold))
                            }

                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 32),
                                    GridItem(.flexible(), spacing: 32)
                                ],
                                spacing: 10
                            ) {
                                ForEach(filteredShortcuts, id: \.action) { sc in
                                    HStack(spacing: 10) {
                                        Text(sc.action)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .lineLimit(1)
                                        Spacer(minLength: 8)
                                        ShortcutKeycapsView(combo: sc.keys)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(cardBorder, lineWidth: 1))
                    }
                }
                .padding(16)
            }

            Divider().opacity(0.45)

            // Footer links
            HStack(spacing: 10) {
                linkButton("GitHub", icon: "link", url: "https://github.com/NonBytes/auralis")
                linkButton("Report Issue", icon: "exclamationmark.bubble", url: "https://github.com/NonBytes/auralis/issues")
                linkButton("Privacy & Security", icon: "lock.shield", url: "https://github.com/NonBytes/auralis/blob/main/SECURITY.md")
                Spacer()
                YTMPillButton(title: "Close", icon: nil, isAccent: true, height: 26, action: onClose)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 580, minHeight: 480)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func linkButton(_ title: String, icon: String, url: String) -> some View {
        Button {
            if let u = URL(string: url) {
                NSWorkspace.shared.open(u)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(YTMTheme.red)
        }
        .buttonStyle(.plain)
    }
}
