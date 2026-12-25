import AppKit
import SwiftUI

enum LibraryManagerTab: String, CaseIterable, Identifiable {
    case memories = "Track Memory"
    case bookmarks = "Bookmarks"
    case moods = "Mood Modes"
    var id: String { rawValue }
}

@MainActor
final class LibraryManagerWindowController: NSWindowController {
    private let makeView: (_ initialTab: LibraryManagerTab) -> LibraryManagerView
    private var currentTab: LibraryManagerTab = .memories

    init(
        trackMemory: TrackMemoryService,
        bookmarkService: TrackBookmarkService,
        moodModeService: MoodModeService,
        playbackState: PlaybackState,
        settings: AppSettings,
        onJumpToBookmark: @escaping (_ title: String, _ artist: String, _ timestamp: Double) -> Void
    ) {
        let window = EscClosableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 520),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Track Memory, Bookmarks & Moods"
        window.minSize = NSSize(width: 540, height: 420)
        window.isReleasedWhenClosed = false
        window.center()

        var closeHandler: () -> Void = {}
        self.makeView = { initialTab in
            LibraryManagerView(
                initialTab: initialTab,
                trackMemory: trackMemory,
                bookmarkService: bookmarkService,
                moodModeService: moodModeService,
                playbackState: playbackState,
                settings: settings,
                onJumpToBookmark: onJumpToBookmark,
                onClose: { closeHandler() }
            )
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

    func show(tab: LibraryManagerTab = .memories) {
        guard let window else { return }
        currentTab = tab
        window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeView(tab)))
        window.bringToFrontAndFocus(forceFront: false)
    }

    func toggle(tab: LibraryManagerTab = .memories) {
        if window?.isVisible == true && currentTab == tab {
            window?.orderOut(nil)
            window?.setContentViewControllerPreservingFrame(nil)
        } else {
            show(tab: tab)
        }
    }
}

struct LibraryManagerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var trackMemory: TrackMemoryService
    @ObservedObject var bookmarkService: TrackBookmarkService
    @ObservedObject var moodModeService: MoodModeService
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var settings: AppSettings

    let onJumpToBookmark: (_ title: String, _ artist: String, _ timestamp: Double) -> Void
    let onClose: () -> Void

    @State private var selectedTab: LibraryManagerTab
    @State private var searchQuery: String = ""
    @State private var newMoodName: String = ""

    init(
        initialTab: LibraryManagerTab,
        trackMemory: TrackMemoryService,
        bookmarkService: TrackBookmarkService,
        moodModeService: MoodModeService,
        playbackState: PlaybackState,
        settings: AppSettings,
        onJumpToBookmark: @escaping (_ title: String, _ artist: String, _ timestamp: Double) -> Void,
        onClose: @escaping () -> Void
    ) {
        self._selectedTab = State(initialValue: initialTab)
        self.trackMemory = trackMemory
        self.bookmarkService = bookmarkService
        self.moodModeService = moodModeService
        self.playbackState = playbackState
        self.settings = settings
        self.onJumpToBookmark = onJumpToBookmark
        self.onClose = onClose
    }

    private var cardBg: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                YTMSegmentedPill(
                    items: LibraryManagerTab.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $selectedTab,
                    height: 28
                )
                .frame(width: 310)

                Spacer()

                if selectedTab != .moods {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("Filter…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .frame(width: 150)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.45)

            ScrollView {
                VStack(spacing: 10) {
                    switch selectedTab {
                    case .memories:
                        trackMemoryContent
                    case .bookmarks:
                        bookmarksContent
                    case .moods:
                        moodsContent
                    }
                }
                .padding(16)
            }
        }
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    // MARK: - Track Memory Tab

    @ViewBuilder
    private var trackMemoryContent: some View {
        if playbackState.hasTrack && !playbackState.title.isEmpty {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Now Playing: \(playbackState.title)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text("Save current volume (\(Int(round(playbackState.volume)))%) & speed (\(String(format: "%.2gx", settings.playbackRate)))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                YTMPillButton(title: "Save Current", icon: "plus", isAccent: true, height: 26) {
                    trackMemory.saveCurrentVolumeAndSpeed(
                        title: playbackState.title,
                        artist: playbackState.artist,
                        volume: playbackState.volume,
                        rate: settings.playbackRate,
                        peqProfileID: nil
                    )
                }
            }
            .padding(12)
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))
        }

        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = trackMemory.allEntriesSorted.filter {
            q.isEmpty || $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }

        if list.isEmpty {
            emptyState(icon: "memorychip", message: q.isEmpty ? "No saved track memories yet. Save volume, speed, or intro/outro skips from above or via ⌘K." : "No memories match “\(searchQuery)”")
        } else {
            ForEach(list) { item in
                TrackMemoryRowCard(entry: item, trackMemory: trackMemory, cardBg: cardBg, cardBorder: cardBorder)
            }
        }
    }

    // MARK: - Bookmarks Browser Tab

    @ViewBuilder
    private var bookmarksContent: some View {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = bookmarkService.bookmarks.filter {
            q.isEmpty
                || $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.note.lowercased().contains(q)
        }

        if list.isEmpty {
            emptyState(icon: "bookmark", message: q.isEmpty ? "No song bookmarks yet. Hover any lyric line or use ⌘K → Bookmark Current Moment." : "No bookmarks match “\(searchQuery)”")
        } else {
            ForEach(list) { bm in
                HStack(spacing: 10) {
                    Text(TrackBookmarkService.formatTimestamp(bm.timestamp))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(YTMTheme.red)
                        .clipShape(Capsule())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(bm.note)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text("\(bm.title) — \(bm.artist)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    YTMPillButton(title: "Jump", icon: "play.fill", height: 24) {
                        onJumpToBookmark(bm.title, bm.artist, bm.timestamp)
                        onClose()
                    }

                    YTMPillIconButton(icon: "trash", isDestructive: true, size: 24, help: "Delete Bookmark") {
                        bookmarkService.removeBookmark(id: bm.id)
                    }
                }
                .padding(12)
                .background(cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))
            }
        }
    }

    // MARK: - Mood Modes Tab

    @ViewBuilder
    private var moodsContent: some View {
        HStack(spacing: 8) {
            TextField("Save current EQ + Night + Spatial + Ambient as Mood…", text: $newMoodName)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
                .onSubmit { saveCustomMood() }

            YTMPillButton(title: "Save Mood", icon: "plus", isAccent: true, height: 26) {
                saveCustomMood()
            }
        }

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(moodModeService.allMoods) { mood in
                let isActive = moodModeService.activeMoodID == mood.id
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: mood.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isActive ? .white : YTMTheme.red)
                        Text(mood.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isActive ? .white : .primary)
                        Spacer()
                        if !mood.isBuiltIn {
                            Button {
                                moodModeService.deleteCustomMood(id: mood.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isActive ? .white.opacity(0.8) : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text(moodSummary(mood))
                        .font(.system(size: 10.5))
                        .foregroundStyle(isActive ? .white.opacity(0.85) : .secondary)
                        .lineLimit(2)

                    Button {
                        moodModeService.apply(mood)
                    } label: {
                        Text(isActive ? "Active" : "Apply Mood")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(isActive ? Color.white.opacity(0.22) : Color.primary.opacity(0.08))
                            .foregroundStyle(isActive ? .white : .primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(isActive ? YTMTheme.red : cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isActive ? YTMTheme.red : cardBorder, lineWidth: 1))
            }
        }
    }

    private func saveCustomMood() {
        let trimmed = newMoodName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        moodModeService.saveCurrentAsCustomMood(name: trimmed)
        newMoodName = ""
    }

    private func moodSummary(_ mood: MoodMode) -> String {
        var parts: [String] = []
        if let eq = mood.eqPresetName { parts.append("EQ: \(eq)") }
        if mood.nightModeEnabled { parts.append("Night Mode") }
        if mood.spatialMode != .off { parts.append("Spatial: \(mood.spatialMode.displayName)") }
        if mood.crossfeedMode != .off { parts.append("Crossfeed: \(mood.crossfeedMode.displayName)") }
        if let customLevels = mood.ambientLevels, !customLevels.isEmpty {
            let names = customLevels.keys.compactMap { AmbientChannel(rawValue: $0)?.displayName }.sorted()
            if !names.isEmpty { parts.append("Ambient: \(names.joined(separator: " + "))") }
        } else if let sid = mood.ambientSceneID,
                  let name = AmbientScene.presets.first(where: { $0.id == sid })?.name {
            parts.append("Ambient: \(name)")
        }
        return parts.isEmpty ? "Default audio settings" : parts.joined(separator: " • ")
    }

    private func emptyState(icon: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26))
                .foregroundStyle(.secondary.opacity(0.6))
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

private struct TrackMemoryRowCard: View {
    let entry: TrackMemoryEntry
    let trackMemory: TrackMemoryService
    let cardBg: Color
    let cardBorder: Color

    @State private var introSec: Double
    @State private var outroSec: Double
    @State private var volumePct: Double
    @State private var useVolume: Bool
    @State private var rate: Double
    @State private var useRate: Bool

    init(entry: TrackMemoryEntry, trackMemory: TrackMemoryService, cardBg: Color, cardBorder: Color) {
        self.entry = entry
        self.trackMemory = trackMemory
        self.cardBg = cardBg
        self.cardBorder = cardBorder
        _introSec = State(initialValue: entry.introSkipSeconds)
        _outroSec = State(initialValue: entry.outroSkipSeconds)
        _volumePct = State(initialValue: entry.volumeOverride ?? 70)
        _useVolume = State(initialValue: entry.volumeOverride != nil)
        _rate = State(initialValue: entry.playbackRate ?? 1.0)
        _useRate = State(initialValue: entry.playbackRate != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(entry.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                YTMPillButton(title: "Save", icon: nil, isAccent: true, height: 22) {
                    var updated = entry
                    updated.introSkipSeconds = introSec
                    updated.outroSkipSeconds = outroSec
                    updated.volumeOverride = useVolume ? volumePct : nil
                    updated.playbackRate = useRate ? rate : nil
                    trackMemory.upsert(updated)
                }
                YTMPillIconButton(icon: "trash", isDestructive: true, size: 22, help: "Delete Memory") {
                    trackMemory.remove(forTitle: entry.title, artist: entry.artist)
                }
            }

            HStack(spacing: 14) {
                Toggle("Vol", isOn: $useVolume)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                if useVolume {
                    Text("\(Int(round(volumePct)))%")
                        .font(.system(size: 10.5, design: .monospaced))
                        .frame(width: 34)
                    Slider(value: $volumePct, in: 0...100).frame(width: 72)
                }

                Toggle("Speed", isOn: $useRate)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                if useRate {
                    Text(String(format: "%.2gx", rate))
                        .font(.system(size: 10.5, design: .monospaced))
                        .frame(width: 36)
                    Slider(value: $rate, in: 0.5...2.0, step: 0.05).frame(width: 68)
                }
            }

            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    Text("Intro Skip:")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Stepper("\(Int(round(introSec)))s", value: $introSec, in: 0...120, step: 1)
                        .font(.system(size: 11, design: .monospaced))
                }
                HStack(spacing: 4) {
                    Text("Outro Skip:")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Stepper("\(Int(round(outroSec)))s", value: $outroSec, in: 0...120, step: 1)
                        .font(.system(size: 11, design: .monospaced))
                }
            }
        }
        .padding(12)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))
        .onChange(of: entry) { _, updated in
            introSec = updated.introSkipSeconds
            outroSec = updated.outroSkipSeconds
            volumePct = updated.volumeOverride ?? 70
            useVolume = updated.volumeOverride != nil
            rate = updated.playbackRate ?? 1.0
            useRate = updated.playbackRate != nil
        }
    }
}
