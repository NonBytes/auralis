import SwiftUI

struct AutoEQBrowserView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var cloudService: AutoEQCloudService
    let peqStore: PEQStore
    let dspService: NativeAudioDSPService
    let sampleRate: Double

    let onClose: () -> Void
    let onImported: (String) -> Void

    @State private var query: String = ""
    @State private var sourceFilter: String = "All"
    @State private var cachedMatches: [AutoEQEntry] = []
    @State private var previewProfile: PEQProfile? = nil
    @State private var previewEntryID: String? = nil
    @State private var isAuditioning: Bool = true
    @State private var previewTask: Task<Void, Never>? = nil
    @State private var isViewVisible: Bool = false
    private let sourceFilters = ["All", "oratory1990", "crinacle", "Rtings", "HypetheSonics"]

    private func recomputeMatches() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.lowercased().split(separator: " ").map(String.init)
        let sourceLowerFilter = (sourceFilter == "All") ? nil : sourceFilter.lowercased()

        var matches: [AutoEQEntry] = []
        matches.reserveCapacity(120)

        for entry in cloudService.entries {
            if let sf = sourceLowerFilter, !entry.sourceLower.contains(sf) {
                continue
            }
            if !tokens.isEmpty && !tokens.allSatisfy({ entry.searchKey.contains($0) }) {
                continue
            }
            matches.append(entry)
            if matches.count >= 120 { break }
        }
        cachedMatches = matches
    }

    var body: some View {
        VStack(spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(YTMTheme.red)
                            .frame(width: 26, height: 26)
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("AutoEQ Cloud Database")
                            .font(.system(size: 14, weight: .bold))
                        Text(cloudService.entries.isEmpty ? "jaakkopasanen/AutoEq" : "\(cloudService.entries.count) headphone & IEM profiles")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                YTMPillIconButton(icon: "arrow.clockwise", help: "Refresh Database") {
                    cloudService.loadIndexIfNeeded(forceRefresh: true)
                }

                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close") {
                    clearPreview()
                    onClose()
                }
            }

            // Search bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("Search headphone or IEM (e.g. HD 800 S, AirPods Pro, Blessing 3)…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(YTMTheme.card(colorScheme))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1))

            // Source filter chips
            HStack(spacing: 6) {
                ForEach(sourceFilters, id: \.self) { src in
                    let isSel = sourceFilter == src
                    Button {
                        sourceFilter = src
                    } label: {
                        Text(src)
                            .font(.system(size: 11, weight: isSel ? .semibold : .medium))
                            .foregroundStyle(isSel ? .white : .primary)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(isSel ? YTMTheme.red : Color.primary.opacity(0.07))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if let err = cloudService.errorMessage {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(YTMTheme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Optional mini frequency response + live audio audition preview card before applying
            if let pv = previewProfile {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isAuditioning ? YTMTheme.green : Color.secondary.opacity(0.45))
                                .frame(width: 6, height: 6)
                            Text(isAuditioning ? "LIVE PREVIEW • \(pv.name)" : "GRAPH ONLY • \(pv.name)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(isAuditioning ? .primary : .secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(String(format: "Preamp %+.1f dB • %d bands", pv.preamp, pv.bands.count))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(YTMTheme.redSoft)
                            .fixedSize()
                        Button {
                            isAuditioning.toggle()
                            dspService.previewProfileOverride = isAuditioning ? pv : nil
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isAuditioning ? "speaker.wave.2.fill" : "speaker.slash")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(isAuditioning ? "Listening" : "Bypass")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(isAuditioning ? YTMTheme.accentForeground : .primary)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(isAuditioning ? YTMTheme.red : Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Toggle live sound preview vs your current EQ")
                        Button {
                            clearPreview()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Stop preview and restore current EQ")
                    }

                    AutoEQMiniCurveView(profile: pv, sampleRate: sampleRate)
                        .frame(height: 82)
                }
                .padding(10)
                .background(YTMTheme.card(colorScheme))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke((isAuditioning ? YTMTheme.green : YTMTheme.red).opacity(0.45), lineWidth: 1)
                )
            }

            // Results list
            if cloudService.isLoadingIndex {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Downloading AutoEQ database index…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let items = cachedMatches
                ScrollView {
                    LazyVStack(spacing: 5) {
                        if items.isEmpty {
                            Text("No headphones found for “\(query)”")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 40)
                        } else {
                            ForEach(items) { entry in
                                autoEQRow(entry)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 620, height: 560)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onAppear {
            isViewVisible = true
            cloudService.loadIndexIfNeeded()
            recomputeMatches()
        }
        .onDisappear {
            isViewVisible = false
            clearPreview()
        }
        .onChange(of: query) { _, _ in recomputeMatches() }
        .onChange(of: sourceFilter) { _, _ in recomputeMatches() }
        .onChange(of: cloudService.entries.count) { _, _ in recomputeMatches() }
    }

    private func autoEQRow(_ entry: AutoEQEntry) -> some View {
        let isDownloading = cloudService.downloadingEntryID == entry.id
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(entry.source)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(YTMTheme.redSoft)
                    Text("•")
                        .foregroundStyle(.secondary)
                    Text(entry.formFactor)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 6)

            if isDownloading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 60)
            } else {
                YTMPillButton(
                    title: previewEntryID == entry.id ? "Stop" : "Preview",
                    icon: previewEntryID == entry.id ? "stop.fill" : "headphones",
                    isAccent: previewEntryID == entry.id,
                    height: 24
                ) {
                    previewEntry(entry)
                }
                YTMPillButton(title: "Slot A", icon: nil, height: 24) {
                    importEntry(entry, into: .a)
                }
                YTMPillButton(title: "Slot B", icon: nil, height: 24) {
                    importEntry(entry, into: .b)
                }
                YTMPillButton(title: "Apply", icon: "arrow.down.circle", isAccent: true, height: 24) {
                    importEntry(entry, into: nil)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(YTMTheme.card(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1)
        )
    }

    private func clearPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewProfile = nil
        previewEntryID = nil
        dspService.previewProfileOverride = nil
    }

    private func previewEntry(_ entry: AutoEQEntry) {
        if previewEntryID == entry.id {
            clearPreview()
            return
        }
        previewTask?.cancel()
        previewTask = Task {
            guard let profile = await cloudService.downloadProfile(for: entry),
                  !Task.isCancelled,
                  isViewVisible else { return }
            withAnimation(.easeInOut(duration: 0.16)) {
                previewProfile = profile
                previewEntryID = entry.id
                isAuditioning = true
            }
            dspService.previewProfileOverride = profile
        }
    }

    private func importEntry(_ entry: AutoEQEntry, into slot: PEQSlot?) {
        previewTask?.cancel()
        previewTask = nil
        Task {
            let profile: PEQProfile
            if previewEntryID == entry.id, let cached = previewProfile {
                profile = cached
            } else if let fetched = await cloudService.downloadProfile(for: entry) {
                profile = fetched
            } else {
                return
            }
            dspService.previewProfileOverride = nil
            previewProfile = nil
            previewEntryID = nil
            if let targetSlot = slot {
                peqStore.switchSlot(targetSlot)
            }
            peqStore.upsertAndActivateImportedProfile(profile)
            let slotLabel = slot.map { " [Slot \($0.rawValue)]" } ?? ""
            onImported("Loaded \(entry.name)\(slotLabel)")
        }
    }
}

private struct AutoEQMiniCurveView: View {
    @Environment(\.colorScheme) private var colorScheme
    let profile: PEQProfile
    let sampleRate: Double

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 8)
            let zeroY = rect.midY
            var zeroLine = Path()
            zeroLine.move(to: CGPoint(x: rect.minX, y: zeroY))
            zeroLine.addLine(to: CGPoint(x: rect.maxX, y: zeroY))
            context.stroke(zeroLine, with: .color((colorScheme == .dark ? Color.white : .black).opacity(0.16)), lineWidth: 1)

            let items = profile.precomputedEnabledBands(sampleRate: sampleRate)
            let table = BiquadFrequencyTable.table140(forSampleRate: sampleRate)
            let maxDB = 15.0

            var line = Path()
            var fill = Path()
            for (i, sample) in table.enumerated() {
                var mag = 0.0
                for (band, c) in items {
                    mag += band.magnitudeDB(coeffs: c, sample: sample)
                }
                let clamped = max(-maxDB, min(maxDB, mag))
                let norm = (maxDB - clamped) / (2.0 * maxDB)
                let pt = CGPoint(x: rect.minX + CGFloat(sample.t) * rect.width, y: rect.minY + CGFloat(norm) * rect.height)
                if i == 0 {
                    line.move(to: pt)
                    fill.move(to: CGPoint(x: pt.x, y: zeroY))
                    fill.addLine(to: pt)
                } else {
                    line.addLine(to: pt)
                    fill.addLine(to: pt)
                }
            }
            fill.addLine(to: CGPoint(x: rect.maxX, y: zeroY))
            fill.closeSubpath()

            context.fill(fill, with: .color(YTMTheme.red.opacity(0.15)))
            context.stroke(line, with: .color(YTMTheme.red), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
    }
}
