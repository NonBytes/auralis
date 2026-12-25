import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers

private enum ActivityMetric: String, CaseIterable, Identifiable {
    case minutes = "Minutes"
    case plays = "Plays"
    var id: String { rawValue }
}

private enum ActivityChartStyle: String, CaseIterable, Identifiable {
    case bar
    case area
    var id: String { rawValue }
}

struct StatsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var statsService: ListeningStatsService
    let onPlayTrack: (_ videoId: String, _ searchQuery: String) -> Void

    @State private var selectedPeriod: StatsPeriod = .week
    @State private var selectedSource: MusicSource? = nil
    @State private var activityMetric: ActivityMetric = .minutes
    @State private var activityStyle: ActivityChartStyle = .bar
    @State private var showClearConfirm: Bool = false
    @State private var showWrappedSheet: Bool = false

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    var body: some View {
        let snap = statsService.dashboardSnapshot(for: selectedPeriod, source: selectedSource)
        let now = Date()

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 26, height: 26)
                        Image(systemName: "chart.bar.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Listening Stats")
                            .font(.system(size: 15, weight: .bold))
                        Text("100% private local history")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                YTMSegmentedPill(
                    items: StatsPeriod.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $selectedPeriod,
                    height: 28
                )
                .frame(width: 290)

                YTMPillButton(title: "Wrapped", icon: "sparkles.rectangle.stack", isAccent: true, height: 28) {
                    showWrappedSheet = true
                }
                .disabled(snap.playCount == 0)
                .opacity(snap.playCount == 0 ? 0.45 : 1.0)
                .help("Export shareable Wrapped summary card (PNG)")

                Menu {
                    Button {
                        exportStatsCSV()
                    } label: {
                        Label("Export CSV…", systemImage: "tablecells")
                    }
                    Button {
                        exportStatsJSON()
                    } label: {
                        Label("Export JSON…", systemImage: "curlybraces")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Export")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .disabled(statsService.events.isEmpty)
                .opacity(statsService.events.isEmpty ? 0.45 : 1.0)
                .accessibilityLabel("Export Listening Stats")

                YTMPillButton(title: "Reset Stats", icon: "trash", height: 28) {
                    showClearConfirm = true
                }
                .disabled(statsService.events.isEmpty)
                .opacity(statsService.events.isEmpty ? 0.45 : 1.0)
                .help("Reset all listening stats, charts, and play history")
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Source Filter Strip
                    HStack(spacing: 6) {
                        sourceFilterChip(title: "All Sources", source: nil, accent: YTMTheme.red, fg: .white)
                        ForEach(MusicSource.allCases) { src in
                            sourceFilterChip(title: src.shortName, source: src, accent: src.accentColor, fg: src.accentForegroundColor)
                        }
                        Spacer()
                    }

                    // KPI Row
                    HStack(spacing: 10) {
                        kpiCard(icon: "clock.fill", title: "Listening Time", value: ListeningStatsService.formatDurationLong(snap.totalSeconds))
                        kpiCard(icon: "music.note.list", title: "Tracks Played", value: "\(snap.playCount)")
                        kpiCard(icon: "person.2.fill", title: "Artists", value: "\(snap.uniqueArtists)")
                        kpiCard(icon: "flame.fill", title: "Daily Streak", value: "\(snap.streakDays)d")
                    }

                    // Primary Listening Activity Graph
                    ActivityChartCard(
                        buckets: snap.activity,
                        period: selectedPeriod,
                        metric: $activityMetric,
                        style: $activityStyle
                    )

                    // Secondary Visual Charts Row: 24h Rhythm + Top Artists Share Donut
                    HStack(alignment: .top, spacing: 12) {
                        HourlyRhythmChartCard(
                            hourly: snap.hourly,
                            summaries: snap.timeOfDay
                        )
                        .frame(maxWidth: .infinity)

                        ArtistShareDonutCard(
                            slices: snap.artistSlices,
                            totalSeconds: snap.totalSeconds
                        )
                        .frame(maxWidth: .infinity)
                    }

                    // 30-Day Listening Habits Insight Strip (cached per eventsRevision)
                    let habits = statsService.cachedListeningHabits()
                    let monthlyLeaders = habits.leaders
                    let peakWindow = habits.peak
                    if !monthlyLeaders.isEmpty || peakWindow != nil {
                        YTMCard(padding: 12) {
                            HStack(spacing: 16) {
                                if let peak = peakWindow {
                                    HStack(spacing: 6) {
                                        Image(systemName: "clock.fill")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(YTMTheme.red)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Peak Listening")
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                            Text(peak)
                                                .font(.system(size: 11.5, weight: .bold))
                                        }
                                    }
                                }
                                if !monthlyLeaders.isEmpty {
                                    Divider().frame(height: 24).opacity(0.4)
                                    HStack(spacing: 8) {
                                        Image(systemName: "crown.fill")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(YTMTheme.red)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Top Artists (Last 30 Days)")
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                            Text(monthlyLeaders.map { "\($0.artist) (\($0.playCount))" }.joined(separator: "  ·  "))
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    // Top Tracks & Top Artists side by side (matched equal card heights)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            YTMSectionLabel(text: "Top Tracks")
                            YTMCard(padding: 10, fillHeight: true) {
                                if snap.topTracks.isEmpty {
                                    emptyPlaceholder("Play songs for 20s+ to build your personal Wrapped")
                                } else {
                                    VStack(spacing: 4) {
                                        ForEach(Array(snap.topTracks.enumerated()), id: \.element.id) { idx, track in
                                            Button {
                                                onPlayTrack(track.videoId, "\(track.title) \(track.artist)")
                                            } label: {
                                                HStack(spacing: 8) {
                                                    Text("\(idx + 1)")
                                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                        .foregroundStyle(idx < 3 ? YTMTheme.red : .secondary)
                                                        .frame(width: 18)

                                                    VStack(alignment: .leading, spacing: 1) {
                                                        Text(track.title)
                                                            .font(.system(size: 12, weight: .semibold))
                                                            .foregroundStyle(.primary)
                                                            .lineLimit(1)
                                                        Text(track.artist)
                                                            .font(.system(size: 10.5))
                                                            .foregroundStyle(.secondary)
                                                            .lineLimit(1)
                                                    }

                                                    Spacer(minLength: 4)

                                                    Text("\(track.playCount)×")
                                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 2)
                                                        .background(Color.primary.opacity(0.06))
                                                        .clipShape(Capsule())
                                                }
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 5)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .help("Click to play track")
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                        VStack(alignment: .leading, spacing: 4) {
                            YTMSectionLabel(text: "Top Artists")
                            YTMCard(padding: 10, fillHeight: true) {
                                if snap.topArtists.isEmpty {
                                    emptyPlaceholder("No artist stats yet")
                                } else {
                                    let maxPlays = max(1, snap.topArtists.first?.playCount ?? 1)
                                    VStack(spacing: 11) {
                                        ForEach(Array(snap.topArtists.enumerated()), id: \.element.id) { idx, artist in
                                            VStack(alignment: .leading, spacing: 5) {
                                                HStack {
                                                    Text("\(idx + 1). \(artist.artist)")
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .lineLimit(1)
                                                    Spacer()
                                                    Text("\(artist.playCount) \(artist.playCount == 1 ? "play" : "plays") • \(ListeningStatsService.formatDurationLong(artist.totalSeconds))")
                                                        .font(.system(size: 10, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                }
                                                GeometryReader { geo in
                                                    ZStack(alignment: .leading) {
                                                        Capsule().fill(Color.primary.opacity(0.08))
                                                        Capsule()
                                                            .fill(idx == 0 ? YTMTheme.red : YTMTheme.redSoft.opacity(0.7))
                                                            .frame(width: max(6, geo.size.width * CGFloat(artist.playCount) / CGFloat(maxPlays)))
                                                    }
                                                }
                                                .frame(height: 5)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    // Recently Played
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            YTMSectionLabel(text: "Recently Played")
                            Spacer()
                            if !statsService.events.isEmpty {
                                Button("Clear History") {
                                    showClearConfirm = true
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.bottom, 4)
                            }
                        }

                        YTMCard(padding: 10) {
                            if snap.recent.isEmpty {
                                emptyPlaceholder("Your recent plays will appear here")
                            } else {
                                LazyVStack(spacing: 4) {
                                    ForEach(snap.recent) { ev in
                                        Button {
                                            onPlayTrack(ev.videoId, "\(ev.title) \(ev.artist)")
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.system(size: 14))
                                                    .foregroundStyle(YTMTheme.red.opacity(0.85))
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(ev.title)
                                                        .font(.system(size: 12, weight: .medium))
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                    HStack(spacing: 5) {
                                                        Text(ev.artist)
                                                            .font(.system(size: 10.5))
                                                            .foregroundStyle(.secondary)
                                                            .lineLimit(1)
                                                        if let src = ev.source, let badge = sourceBadge(for: src) {
                                                            HStack(spacing: 3) {
                                                                Circle()
                                                                    .fill(badge.color)
                                                                    .frame(width: 5, height: 5)
                                                                Text(badge.label)
                                                                    .font(.system(size: 9.5, weight: .medium))
                                                                    .foregroundStyle(.secondary)
                                                            }
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1)
                                                            .background(Color.primary.opacity(0.05))
                                                            .clipShape(Capsule())
                                                        }
                                                    }
                                                }
                                                Spacer()
                                                Text(Self.relativeDateFormatter.localizedString(for: ev.playedAt, relativeTo: now))
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 5)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(minWidth: 640, minHeight: 540)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .alert("Reset All Listening Stats?", isPresented: $showClearConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset All Stats", role: .destructive) {
                statsService.clearAllHistory()
            }
        } message: {
            Text("This permanently resets all listening time, charts, top tracks, top artists, daily streak, and play history.")
        }
        .sheet(isPresented: $showWrappedSheet) {
            WrappedCardSheetView(
                periodLabel: selectedPeriod.rawValue,
                totalTime: ListeningStatsService.formatDurationLong(snap.totalSeconds),
                playCount: snap.playCount,
                uniqueArtists: snap.uniqueArtists,
                streakDays: snap.streakDays,
                topTracks: snap.topTracks,
                topArtists: snap.topArtists,
                onClose: { showWrappedSheet = false }
            )
        }
    }

    private func exportStatsCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Auralis-Listening-Stats.csv"
        if panel.runModal() == .OK, let url = panel.url {
            try? statsService.exportCSV().write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func exportStatsJSON() {
        guard let data = statsService.exportJSON() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Auralis-Listening-Stats.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func sourceFilterChip(title: String, source: MusicSource?, accent: Color, fg: Color) -> some View {
        let active = selectedSource == source
        return Button {
            selectedSource = source
        } label: {
            HStack(spacing: 5) {
                if let source {
                    Circle()
                        .fill(active ? fg.opacity(0.9) : source.accentColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? fg : .primary.opacity(0.8))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(active ? accent : Color.primary.opacity(0.06))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sourceBadge(for raw: String) -> (label: String, color: Color)? {
        switch raw {
        case MusicSource.youtubeMusic.rawValue:
            return ("YT Music", YTMTheme.red)
        case MusicSource.spotify.rawValue:
            return ("Spotify", YTMTheme.green)
        case MusicSource.appleMusic.rawValue:
            return ("Apple Music", MusicSource.appleMusic.accentColor)
        case MusicSource.tidal.rawValue:
            return ("TIDAL", MusicSource.tidal.accentColor)
        case MusicSource.localFiles.rawValue:
            return ("Local", MusicSource.localFiles.accentColor)
        default:
            return nil
        }
    }

    private func kpiCard(icon: String, title: String, value: String) -> some View {
        YTMCard(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    Text(title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
        }
    }

    private func emptyPlaceholder(_ msg: String) -> some View {
        Text(msg)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
    }
}

// MARK: - Listening Activity Chart Card (Isolated State for Zero-Lag Hover)

private struct ActivityChartCard: View {
    let buckets: [ActivityBucket]
    let period: StatsPeriod
    @Binding var metric: ActivityMetric
    @Binding var style: ActivityChartStyle

    @State private var hoveredID: Int? = nil

    private var hasData: Bool {
        buckets.contains { $0.plays > 0 || $0.minutes > 0 }
    }

    private var maxMetricValue: Double {
        let peak = buckets.map { metricValue($0) }.max() ?? 0
        return max(1, peak * 1.18)
    }

    private var hoveredBucket: ActivityBucket? {
        guard let id = hoveredID, id >= 0, id < buckets.count else { return nil }
        return buckets[id]
    }

    private var peakBucket: ActivityBucket? {
        buckets.max(by: { metricValue($0) < metricValue($1) })
    }

    private var xAxisIndices: [Int] {
        let count = buckets.count
        guard count > 0 else { return [] }
        if count <= 8 { return Array(0..<count) }
        if count == 24 { return [0, 3, 6, 9, 12, 15, 18, 21, 23] }
        let step = max(1, count / 6)
        var res = Array(stride(from: 0, to: count, by: step))
        if res.last != count - 1 { res.append(count - 1) }
        return res
    }

    private func metricValue(_ b: ActivityBucket) -> Double {
        metric == .minutes ? b.minutes : Double(b.plays)
    }

    private func formatMetric(_ b: ActivityBucket) -> String {
        let mins = Int(round(b.minutes))
        let playStr = "\(b.plays) \(b.plays == 1 ? "play" : "plays")"
        return "\(mins)m • \(playStr)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                YTMSectionLabel(text: "Listening Activity")

                if let hovered = hoveredBucket {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 6, height: 6)
                        Text("\(hovered.detailLabel)  ·  \(formatMetric(hovered))")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(YTMTheme.red.opacity(0.12))
                    .clipShape(Capsule())
                    .padding(.bottom, 4)
                } else if hasData, let peak = peakBucket, metricValue(peak) > 0 {
                    Text("Peak: \(peak.detailLabel) (\(formatMetric(peak)))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }

                Spacer()

                // Chart Style Toggle (Bar / Area)
                HStack(spacing: 2) {
                    styleToggleBtn(icon: "chart.bar.fill", target: .bar, help: "Bar Chart")
                    styleToggleBtn(icon: "chart.xyaxis.line", target: .area, help: "Area Trend")
                }
                .padding(2)
                .background(Color.primary.opacity(0.07))
                .clipShape(Capsule())
                .padding(.bottom, 4)

                // Metric Switcher (Minutes / Plays)
                YTMSegmentedPill(
                    items: ActivityMetric.allCases.map { YTMSegmentedItem(id: $0, label: $0.rawValue, icon: nil) },
                    selection: $metric,
                    height: 24
                )
                .frame(width: 132)
                .padding(.bottom, 4)
            }

            YTMCard(padding: 14) {
                if !hasData {
                    VStack(spacing: 6) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text("No listening activity in \(period.rawValue.lowercased()) yet")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 155)
                } else {
                    Chart {
                        ForEach(buckets) { b in
                            let val = metricValue(b)
                            let isHovered = hoveredID == b.id

                            if style == .bar {
                                BarMark(
                                    x: .value("Slot", b.id),
                                    y: .value(metric.rawValue, val)
                                )
                                .foregroundStyle(
                                    isHovered
                                        ? AnyShapeStyle(YTMTheme.red)
                                        : AnyShapeStyle(
                                            LinearGradient(
                                                colors: [YTMTheme.red, YTMTheme.redSoft.opacity(0.65)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                )
                                .opacity(hoveredID == nil || isHovered ? 1.0 : 0.42)
                                .cornerRadius(buckets.count > 16 ? 3 : 5)
                            } else {
                                AreaMark(
                                    x: .value("Slot", b.id),
                                    y: .value(metric.rawValue, val)
                                )
                                .interpolationMethod(.monotone)
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [YTMTheme.red.opacity(0.32), YTMTheme.red.opacity(0.01)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )

                                LineMark(
                                    x: .value("Slot", b.id),
                                    y: .value(metric.rawValue, val)
                                )
                                .interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                                .foregroundStyle(YTMTheme.red)

                                if isHovered {
                                    PointMark(
                                        x: .value("Slot", b.id),
                                        y: .value(metric.rawValue, val)
                                    )
                                    .symbolSize(55)
                                    .foregroundStyle(YTMTheme.red)
                                }
                            }
                        }

                        if let hID = hoveredID {
                            RuleMark(x: .value("Hover", hID))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .foregroundStyle(Color.primary.opacity(0.28))
                        }
                    }
                    .chartYScale(domain: 0...maxMetricValue)
                    .chartXAxis {
                        AxisMarks(values: xAxisIndices) { value in
                            if let idx = value.as(Int.self), idx >= 0, idx < buckets.count {
                                AxisValueLabel {
                                    Text(buckets[idx].shortLabel)
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                                .foregroundStyle(Color.primary.opacity(0.1))
                            AxisValueLabel {
                                if let num = value.as(Double.self) {
                                    Text(metric == .minutes ? "\(Int(round(num)))m" : "\(Int(round(num)))")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let loc):
                                        guard let plotFrame = proxy.plotFrame else { return }
                                        let origin = geo[plotFrame].origin
                                        let plotX = loc.x - origin.x
                                        if let idx: Int = proxy.value(atX: plotX) {
                                            let clamped = max(0, min(buckets.count - 1, idx))
                                            if hoveredID != clamped { hoveredID = clamped }
                                        }
                                    case .ended:
                                        hoveredID = nil
                                    }
                                }
                        }
                    }
                    .frame(height: 165)
                }
            }
        }
    }

    private func styleToggleBtn(icon: String, target: ActivityChartStyle, help: String) -> some View {
        let selected = style == target
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                style = target
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(width: 24, height: 20)
                .background(selected ? YTMTheme.red : Color.clear)
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - 24h Listening Rhythm Card

private struct HourlyRhythmChartCard: View {
    let hourly: [HourlyRhythmBucket]
    let summaries: [TimeOfDaySummary]

    @State private var hoveredHour: Int? = nil

    private var hasData: Bool {
        hourly.contains { $0.plays > 0 || $0.minutes > 0 }
    }

    private var maxMins: Double {
        max(1, (hourly.map(\.minutes).max() ?? 0) * 1.18)
    }

    private var peakSummary: TimeOfDaySummary? {
        summaries.max(by: { $0.minutes < $1.minutes })
    }

    private var hoveredBucket: HourlyRhythmBucket? {
        guard let h = hoveredHour, h >= 0, h < hourly.count else { return nil }
        return hourly[h]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                YTMSectionLabel(text: "Listening Rhythm (24h)")
                Spacer()
                if let h = hoveredBucket {
                    Text("\(h.detailLabel) • \(Int(round(h.minutes)))m")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(YTMTheme.red)
                        .padding(.bottom, 4)
                } else if hasData, let peak = peakSummary, peak.minutes > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: peak.icon)
                            .font(.system(size: 9.5))
                            .foregroundStyle(YTMTheme.red)
                        Text("Peak: \(peak.label)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 4)
                }
            }

            YTMCard(padding: 12) {
                if !hasData {
                    Text("Listen across the day to see your rhythm")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 158)
                } else {
                    VStack(spacing: 10) {
                        Chart(hourly) { b in
                            let isHovered = hoveredHour == b.hour
                            BarMark(
                                x: .value("Hour", b.hour),
                                y: .value("Minutes", b.minutes)
                            )
                            .foregroundStyle(
                                isHovered
                                    ? YTMTheme.red
                                    : (b.minutes > 0 ? YTMTheme.redSoft.opacity(0.85) : Color.primary.opacity(0.08))
                            )
                            .opacity(hoveredHour == nil || isHovered ? 1.0 : 0.4)
                            .cornerRadius(2.5)
                        }
                        .chartYScale(domain: 0...maxMins)
                        .chartXAxis {
                            AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                                if let h = value.as(Int.self) {
                                    AxisValueLabel {
                                        Text(String(format: "%02d", h))
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .chartYAxis(.hidden)
                        .chartOverlay { proxy in
                            GeometryReader { geo in
                                Rectangle()
                                    .fill(.clear)
                                    .contentShape(Rectangle())
                                    .onContinuousHover { phase in
                                        switch phase {
                                        case .active(let loc):
                                            guard let plotFrame = proxy.plotFrame else { return }
                                            let plotX = loc.x - geo[plotFrame].origin.x
                                            if let h: Int = proxy.value(atX: plotX) {
                                                let clamped = max(0, min(23, h))
                                                if hoveredHour != clamped { hoveredHour = clamped }
                                            }
                                        case .ended:
                                            hoveredHour = nil
                                        }
                                    }
                            }
                        }
                        .frame(height: 102)

                        Divider().opacity(0.35)

                        // 4 Time-of-Day pills
                        HStack(spacing: 6) {
                            ForEach(summaries, id: \.label) { item in
                                let isPeak = peakSummary?.label == item.label && item.minutes > 0
                                VStack(spacing: 2) {
                                    HStack(spacing: 3) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 9))
                                            .foregroundStyle(isPeak ? YTMTheme.red : .secondary)
                                        Text(item.label)
                                            .font(.system(size: 9.5, weight: isPeak ? .semibold : .medium))
                                            .foregroundStyle(isPeak ? .primary : .secondary)
                                            .lineLimit(1)
                                    }
                                    Text("\(Int(round(item.share * 100)))%")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(isPeak ? YTMTheme.red : .primary.opacity(0.8))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(isPeak ? YTMTheme.red.opacity(0.09) : Color.primary.opacity(0.035))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Artist Share Donut Chart Card

private struct ArtistShareDonutCard: View {
    let slices: [ArtistShareSlice]
    let totalSeconds: Double

    @State private var hoveredSliceID: String? = nil

    private static let palette: [Color] = [
        YTMTheme.red,
        Color(red: 1.0, green: 0.42, blue: 0.24),
        Color(red: 0.68, green: 0.34, blue: 0.96),
        Color(red: 0.16, green: 0.64, blue: 0.98),
        Color(red: 0.16, green: 0.80, blue: 0.48)
    ]

    private func colorForSlice(_ idx: Int, isOthers: Bool) -> Color {
        if isOthers { return Color.primary.opacity(0.22) }
        return Self.palette[idx % Self.palette.count]
    }

    private var focusedSlice: ArtistShareSlice? {
        if let id = hoveredSliceID {
            return slices.first(where: { $0.id == id })
        }
        return slices.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                YTMSectionLabel(text: "Artist Share")
                Spacer()
                if let top = slices.first {
                    Text("#1 \(top.artist)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.bottom, 4)
                }
            }

            YTMCard(padding: 12) {
                if slices.isEmpty {
                    Text("No artist breakdown yet")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 158)
                } else {
                    HStack(spacing: 14) {
                        ZStack {
                            Chart(Array(slices.enumerated()), id: \.element.id) { idx, slice in
                                let isSelected = hoveredSliceID == slice.id
                                SectorMark(
                                    angle: .value("Share", slice.share),
                                    innerRadius: .ratio(0.62),
                                    outerRadius: isSelected ? .ratio(1.0) : .ratio(0.93),
                                    angularInset: 1.8
                                )
                                .cornerRadius(4)
                                .foregroundStyle(colorForSlice(idx, isOthers: slice.isOthers))
                                .opacity(hoveredSliceID == nil || isSelected ? 1.0 : 0.35)
                            }
                            .frame(width: 132, height: 132)

                            VStack(spacing: 1) {
                                if let focus = focusedSlice {
                                    Text("\(Int(round(focus.share * 100)))%")
                                        .font(.system(size: 16, weight: .bold, design: .rounded))
                                        .foregroundStyle(.primary)
                                    Text(focus.artist)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .frame(maxWidth: 74)
                                } else {
                                    Text(ListeningStatsService.formatDurationLong(totalSeconds))
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(slices.enumerated()), id: \.element.id) { idx, slice in
                                let isHovered = hoveredSliceID == slice.id
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(colorForSlice(idx, isOthers: slice.isOthers))
                                        .frame(width: 7, height: 7)

                                    Text(slice.artist)
                                        .font(.system(size: 11, weight: isHovered ? .bold : .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer(minLength: 4)

                                    Text("\(Int(round(slice.share * 100)))%")
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(isHovered ? YTMTheme.red : .secondary)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(isHovered ? Color.primary.opacity(0.06) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .contentShape(Rectangle())
                                .onHover { inside in
                                    withAnimation(.easeInOut(duration: 0.12)) {
                                        hoveredSliceID = inside ? slice.id : (hoveredSliceID == slice.id ? nil : hoveredSliceID)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .frame(height: 158)
                }
            }
        }
    }
}
