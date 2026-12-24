import SwiftUI

struct AutoEQBrowserView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var cloudService: AutoEQCloudService
    let peqStore: PEQStore

    let onClose: () -> Void
    let onImported: (String) -> Void

    @State private var query: String = ""
    @State private var sourceFilter: String = "All"
    @State private var cachedMatches: [AutoEQEntry] = []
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

                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close", action: onClose)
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
        .frame(width: 580, height: 500)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onAppear {
            cloudService.loadIndexIfNeeded()
            recomputeMatches()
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

    private func importEntry(_ entry: AutoEQEntry, into slot: PEQSlot?) {
        Task {
            guard let profile = await cloudService.downloadProfile(for: entry) else { return }
            if let targetSlot = slot {
                peqStore.switchSlot(targetSlot)
            }
            peqStore.upsertAndActivateImportedProfile(profile)
            let slotLabel = slot.map { " [Slot \($0.rawValue)]" } ?? ""
            onImported("Loaded \(entry.name)\(slotLabel)")
        }
    }
}
