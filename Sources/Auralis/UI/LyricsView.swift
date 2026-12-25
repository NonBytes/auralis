import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LyricsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var lyricsService: LyricsService
    @ObservedObject var bookmarkService: TrackBookmarkService
    @ObservedObject var settings: AppSettings

    let onSeek: (Double) -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onShareCard: () -> Void
    let onClose: () -> Void

    @State private var showBookmarkPrompt: Bool = false
    @State private var bookmarkNoteDraft: String = ""

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.4)
            lyricsToolsSubBar
            if showBookmarkPrompt || !currentTrackBookmarks.isEmpty {
                Divider().opacity(0.3)
                bookmarksStrip
            }
            Divider().opacity(0.35)
            lyricsBody
            Divider().opacity(0.35)
            // Isolated footer clock observer — blurred background & header never re-render on playback ticks
            LyricsFooterControlBar(
                playbackState: playbackState,
                clock: playbackState.clock,
                onSeek: onSeek,
                onPlayPause: onPlayPause,
                onNext: onNext,
                onPrevious: onPrevious
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backgroundLayer)
        .tint(YTMTheme.red)
        .onAppear {
            lyricsService.setRomanizationEnabled(settings.lyricsShowRomanization)
            lyricsService.setTranslation(enabled: settings.lyricsShowTranslation, targetLang: settings.lyricsTranslationLang)
        }
        .onChange(of: settings.lyricsShowRomanization) { _, val in
            lyricsService.setRomanizationEnabled(val)
        }
        .onChange(of: settings.lyricsShowTranslation) { _, val in
            lyricsService.setTranslation(enabled: val, targetLang: settings.lyricsTranslationLang)
        }
        .onChange(of: settings.lyricsTranslationLang) { _, lang in
            lyricsService.setTranslation(enabled: settings.lyricsShowTranslation, targetLang: lang)
        }
    }

    // Properly constrained background so album art NEVER expands the layout width
    private var backgroundLayer: some View {
        GeometryReader { geo in
            ZStack {
                YTMTheme.canvas(colorScheme)

                if let art = playbackState.artworkImage {
                    Image(nsImage: AmbientBackdropCache.blurredImage(for: art, radius: 12.0))
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity(isDark ? 0.24 : 0.12)
                        .clipped()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }

    // MARK: - Draggable Header Bar

    private var headerBar: some View {
        ZStack {
            // Native AppKit drag surface covering the entire header background
            LyricsWindowDragHandle()

            HStack(spacing: 10) {
                // Mini artwork
                Group {
                    if let art = playbackState.artworkImage {
                        Image(nsImage: art)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            YTMTheme.red
                            Image(systemName: "music.note")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 2) {
                    Text(playbackState.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(playbackState.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .allowsHitTesting(false)

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    YTMPillIconButton(icon: "textformat.size.smaller", size: 24, help: "Smaller Text") {
                        settings.lyricsFontSize = max(13, settings.lyricsFontSize - 2)
                    }

                    YTMPillIconButton(icon: "textformat.size.larger", size: 24, help: "Larger Text") {
                        settings.lyricsFontSize = min(30, settings.lyricsFontSize + 2)
                    }

                    YTMPillIconButton(
                        icon: settings.isDesktopLyricsActive ? "captions.bubble.fill" : "captions.bubble",
                        isActive: settings.isDesktopLyricsActive,
                        size: 24,
                        help: "Toggle Click-Through Desktop Lyrics"
                    ) {
                        settings.isDesktopLyricsActive.toggle()
                    }

                    if settings.isDesktopLyricsActive {
                        YTMPillIconButton(
                            icon: settings.desktopLyricsLocked ? "lock.fill" : "lock.open.fill",
                            isActive: !settings.desktopLyricsLocked,
                            size: 24,
                            help: settings.desktopLyricsLocked ? "Unlock Desktop Lyrics to drag position" : "Lock Desktop Lyrics (click-through)"
                        ) {
                            settings.desktopLyricsLocked.toggle()
                        }
                    }

                    YTMPillIconButton(
                        icon: "bookmark.fill",
                        isActive: showBookmarkPrompt,
                        size: 24,
                        help: "Bookmark Current Moment"
                    ) {
                        bookmarkNoteDraft = ""
                        showBookmarkPrompt.toggle()
                    }

                    YTMPillIconButton(
                        icon: settings.lyricsAlwaysOnTop ? "pin.fill" : "pin",
                        isActive: settings.lyricsAlwaysOnTop,
                        size: 24,
                        help: "Always on Top"
                    ) {
                        settings.lyricsAlwaysOnTop.toggle()
                    }

                    YTMPillIconButton(icon: "square.and.arrow.up", size: 24, help: "Share Lyric Card", action: onShareCard)

                    if case .synced = lyricsService.content {
                        YTMPillIconButton(icon: "doc.badge.arrow.up", size: 24, help: "Export Synced Lyrics (.lrc)") {
                            exportCurrentLRC()
                        }
                    }

                    YTMPillIconButton(icon: "arrow.clockwise", size: 24, help: "Reload Lyrics") {
                        lyricsService.refreshCurrentTrack()
                    }

                    YTMPillIconButton(icon: "xmark", isDestructive: true, size: 24, help: "Close Lyrics", action: onClose)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .frame(height: 56)
    }

    // MARK: - Song Moment Bookmarks Strip

    private var currentTrackBookmarks: [TrackBookmark] {
        bookmarkService.bookmarks(forTitle: playbackState.title, artist: playbackState.artist)
    }

    private var bookmarksStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showBookmarkPrompt {
                HStack(spacing: 6) {
                    Text(TrackBookmarkService.formatTimestamp(playbackState.clock.currentTime))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(YTMTheme.red)
                        .clipShape(Capsule())

                    TextField("Note (e.g. guitar solo)", text: $bookmarkNoteDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                        .onSubmit { saveCurrentBookmark() }

                    Button("Save") { saveCurrentBookmark() }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(isDark ? 0.08 : 0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !currentTrackBookmarks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(currentTrackBookmarks) { bm in
                            HStack(spacing: 4) {
                                Button {
                                    onSeek(bm.timestamp)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(TrackBookmarkService.formatTimestamp(bm.timestamp))
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(YTMTheme.red)
                                        Text(bm.note)
                                            .font(.system(size: 10, weight: .medium))
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                .help("Jump to \(TrackBookmarkService.formatTimestamp(bm.timestamp))")

                                Button {
                                    bookmarkService.removeBookmark(id: bm.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove bookmark \(bm.note)")
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(isDark ? 0.09 : 0.06))
                            .clipShape(Capsule())
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func saveCurrentBookmark() {
        _ = bookmarkService.addBookmark(
            title: playbackState.title,
            artist: playbackState.artist,
            timestamp: playbackState.clock.currentTime,
            note: bookmarkNoteDraft
        )
        bookmarkNoteDraft = ""
        showBookmarkPrompt = false
    }

    private func exportCurrentLRC() {
        guard case let .synced(lines) = lyricsService.content else { return }
        let lrc = LyricsService.exportLRC(
            title: playbackState.title,
            artist: playbackState.artist,
            album: playbackState.album,
            lines: lines,
            translatedLines: settings.lyricsShowTranslation ? lyricsService.translatedLines : [:]
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let safeTitle = playbackState.title.isEmpty ? "lyrics" : playbackState.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeTitle).lrc"
        if panel.runModal() == .OK, let url = panel.url {
            try? lrc.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Romanization & Sync Offset Bar

    private var lyricsToolsSubBar: some View {
        HStack(spacing: 6) {
            YTMToggleChip(title: "Romaji", icon: "character.textbox", isOn: $settings.lyricsShowRomanization)

            YTMToggleChip(title: "Translate", icon: "globe", isOn: $settings.lyricsShowTranslation)

            if settings.lyricsShowTranslation {
                Menu {
                    ForEach([("th", "ไทย (TH)"), ("en", "English (EN)"), ("ja", "日本語 (JA)"), ("ko", "한국어 (KO)"), ("zh-CN", "中文 (ZH)")], id: \.0) { code, label in
                        Button {
                            settings.lyricsTranslationLang = code
                        } label: {
                            if settings.lyricsTranslationLang == code {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                } label: {
                    Text(settings.lyricsTranslationLang.prefix(2).uppercased())
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .accessibilityLabel("Translation Language")
            }

            if lyricsService.isTranslating {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.leading, 2)
            }

            Spacer(minLength: 4)

            // Per-track Sync Offset (-0.5s / 0.0s / +0.5s)
            HStack(spacing: 2) {
                Button {
                    lyricsService.adjustOffset(by: -0.5)
                } label: {
                    Text("-0.5s")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.8))
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Delay lyrics by 0.5s")

                Button {
                    lyricsService.resetOffset()
                } label: {
                    Text(String(format: "%+.1fs", lyricsService.currentOffset))
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(abs(lyricsService.currentOffset) > 0.05 ? .white : .secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(abs(lyricsService.currentOffset) > 0.05 ? YTMTheme.red : Color.clear)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Click to reset lyric sync offset to 0.0s")

                Button {
                    lyricsService.adjustOffset(by: 0.5)
                } label: {
                    Text("+0.5s")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.8))
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Advance lyrics by 0.5s")
            }
            .padding(2)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Lyrics Content

    @ViewBuilder
    private var lyricsBody: some View {
        switch lyricsService.content {
        case .idle:
            placeholderView(icon: "music.quarternote.3", message: "Play a song to view synced lyrics")
        case .loading:
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.regular)
                Text("Finding synced lyrics…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .instrumental:
            placeholderView(icon: "pianokeys", message: "Instrumental track")
        case .notFound:
            placeholderView(icon: "text.bubble", message: "No lyrics found for this track")
        case .plain(let text):
            ScrollView {
                Text(text)
                    .font(.system(size: settings.lyricsFontSize, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineSpacing(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
            }
        case .synced(let lines):
            SyncedLyricsScrollView(
                lines: lines,
                clock: playbackState.clock,
                lyricsService: lyricsService,
                fontSize: settings.lyricsFontSize,
                showRomanization: settings.lyricsShowRomanization,
                showTranslation: settings.lyricsShowTranslation,
                onSeek: onSeek,
                onBookmarkLine: { line in
                    _ = bookmarkService.addBookmark(
                        title: playbackState.title,
                        artist: playbackState.artist,
                        timestamp: line.time,
                        note: String(line.text.prefix(40))
                    )
                }
            )
        }
    }

    private func placeholderView(icon: String, message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(.secondary.opacity(0.6))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Isolated synced lyrics list observer — prevents 3 Hz clock ticks from redrawing the blurred background & header.
private struct SyncedLyricsScrollView: View {
    let lines: [LyricLine]
    @ObservedObject var clock: PlaybackClock
    @ObservedObject var lyricsService: LyricsService
    let fontSize: Double
    let showRomanization: Bool
    let showTranslation: Bool
    let onSeek: (Double) -> Void
    let onBookmarkLine: (LyricLine) -> Void
    @State private var hoveredLineID: Int?

    var body: some View {
        let activeIndex = lyricsService.activeLineIndex(at: clock.currentTime)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Spacer().frame(height: 18)
                    ForEach(lines) { line in
                        let idx = line.id
                        let isActive = (idx == activeIndex)
                        let isPast = (activeIndex != nil && idx < activeIndex!)
                        let romText = showRomanization ? lyricsService.romanizedLines[idx] : nil
                        let transText = showTranslation ? lyricsService.translatedLines[idx] : nil

                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                onSeek(line.time)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.text)
                                        .font(.system(
                                            size: isActive ? fontSize + 1.5 : fontSize,
                                            weight: isActive ? .bold : .medium
                                        ))
                                        .foregroundStyle(
                                            isActive
                                                ? YTMTheme.red
                                                : Color.primary.opacity(isPast ? 0.34 : 0.65)
                                        )

                                    if let rom = romText, !rom.isEmpty {
                                        Text(rom)
                                            .font(.system(size: max(11, fontSize - 4), weight: .regular))
                                            .foregroundStyle(
                                                isActive
                                                    ? YTMTheme.redSoft.opacity(0.88)
                                                    : Color.primary.opacity(isPast ? 0.26 : 0.48)
                                            )
                                    }

                                    if let tr = transText, !tr.isEmpty {
                                        Text(tr)
                                            .font(.system(size: max(11, fontSize - 3.5), weight: .medium))
                                            .foregroundStyle(
                                                isActive
                                                    ? Color.primary.opacity(0.88)
                                                    : Color.primary.opacity(isPast ? 0.28 : 0.50)
                                            )
                                    }
                                }
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                                .animation(.easeInOut(duration: 0.18), value: isActive)
                            }
                            .buttonStyle(.plain)

                            if hoveredLineID == idx || isActive {
                                Button {
                                    onBookmarkLine(line)
                                } label: {
                                    Image(systemName: "bookmark.badge.plus")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(isActive ? YTMTheme.red.opacity(0.85) : .secondary.opacity(0.7))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Bookmark this line (\(TrackBookmarkService.formatTimestamp(line.time)))")
                            }
                        }
                        .onHover { hovering in
                            if hovering {
                                hoveredLineID = idx
                            } else if hoveredLineID == idx {
                                hoveredLineID = nil
                            }
                        }
                        .id(line.id)
                    }
                    Spacer().frame(height: 90)
                }
                .padding(.horizontal, 20)
            }
            .onChange(of: activeIndex) { _, newIdx in
                guard let idx = newIdx, lines.indices.contains(idx) else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(lines[idx].id, anchor: .center)
                }
            }
        }
    }
}

/// Isolated footer playback bar observing `PlaybackClock` directly.
private struct LyricsFooterControlBar: View {
    @ObservedObject var playbackState: PlaybackState
    @ObservedObject var clock: PlaybackClock
    let onSeek: (Double) -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            YTMScrubberBar(
                clock: clock,
                barHeight: 3.5,
                trackColor: Color.primary.opacity(0.12),
                showKnobOnScrub: true,
                onSeek: onSeek
            )

            HStack {
                Spacer()

                HStack(spacing: 10) {
                    Button(action: onPrevious) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 12))
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button(action: onPlayPause) {
                        ZStack {
                            Circle()
                                .fill(YTMTheme.red)
                                .frame(width: 26, height: 26)
                            Image(systemName: playbackState.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: playbackState.isPlaying ? 0 : 1)
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button(action: onNext) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 12))
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(.primary)

                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}

/// Reliable native AppKit drag area for moving the Lyrics window smoothly from its header bar.
private struct LyricsWindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragHandleNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragHandleNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
