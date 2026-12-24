import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct WrappedCardSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let periodLabel: String
    let totalTime: String
    let playCount: Int
    let uniqueArtists: Int
    let streakDays: Int
    let topTracks: [RankedTrackStat]
    let topArtists: [RankedArtistStat]
    let onClose: () -> Void

    @State private var statusMessage: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Auralis Wrapped Card")
                    .font(.system(size: 14.5, weight: .bold))
                Spacer()
                YTMPillIconButton(icon: "xmark", isDestructive: true, help: "Close", action: onClose)
            }

            wrappedCardCanvas
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.32), radius: 18, x: 0, y: 8)

            HStack(spacing: 8) {
                if let msg = statusMessage {
                    Text(msg)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(YTMTheme.green)
                }
                Spacer()
                YTMPillButton(title: "Copy Image", icon: "doc.on.doc", height: 28) {
                    copyCardToClipboard()
                }
                YTMPillButton(title: "Save PNG…", icon: "square.and.arrow.down", isAccent: true, height: 28) {
                    saveCardAsPNG()
                }
            }
        }
        .padding(18)
        .frame(width: 470)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private var wrappedCardCanvas: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.07, blue: 0.11),
                    Color(red: 0.24, green: 0.04, blue: 0.10),
                    Color(red: 0.06, green: 0.06, blue: 0.09)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AURALIS WRAPPED")
                            .font(.system(size: 10.5, weight: .black))
                            .tracking(1.6)
                            .foregroundStyle(YTMTheme.redSoft)
                        Text(periodLabel)
                            .font(.system(size: 24, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(YTMTheme.red)
                }

                // KPI Grid
                HStack(spacing: 10) {
                    wrappedKPI(label: "TIME", value: totalTime)
                    wrappedKPI(label: "PLAYS", value: "\(playCount)")
                    wrappedKPI(label: "ARTISTS", value: "\(uniqueArtists)")
                    wrappedKPI(label: "STREAK", value: "\(streakDays)d")
                }

                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("TOP TRACKS")
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(1.0)
                            .foregroundStyle(.white.opacity(0.6))
                        ForEach(Array(topTracks.prefix(5).enumerated()), id: \.element.id) { idx, t in
                            HStack(spacing: 6) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(idx == 0 ? YTMTheme.redSoft : .white.opacity(0.55))
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 0.5) {
                                    Text(t.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(t.artist)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.white.opacity(0.6))
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 7) {
                        Text("TOP ARTISTS")
                            .font(.system(size: 9.5, weight: .bold))
                            .tracking(1.0)
                            .foregroundStyle(.white.opacity(0.6))
                        ForEach(Array(topArtists.prefix(5).enumerated()), id: \.element.id) { idx, a in
                            HStack(spacing: 6) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(idx == 0 ? YTMTheme.redSoft : .white.opacity(0.55))
                                    .frame(width: 14)
                                Text(a.artist)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text("\(a.playCount)×")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 2)

                HStack {
                    Text("Auralis • Hi-Fi Music Hub")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    Text(Date().formatted(date: .abbreviated, time: .omitted))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(22)
        }
        .frame(width: 430, height: 390)
    }

    private func wrappedKPI(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.55))
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @MainActor
    private func renderCardImage() -> NSImage? {
        let renderer = ImageRenderer(content: wrappedCardCanvas)
        renderer.scale = 2.0
        return renderer.nsImage
    }

    @MainActor
    private func copyCardToClipboard() {
        guard let nsImage = renderCardImage() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([nsImage])
        statusMessage = "Copied PNG!"
    }

    @MainActor
    private func saveCardAsPNG() {
        guard let nsImage = renderCardImage(),
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Auralis-Wrapped-\(periodLabel.replacingOccurrences(of: " ", with: "-")).png"
        if panel.runModal() == .OK, let url = panel.url {
            try? pngData.write(to: url, options: .atomic)
            statusMessage = "Saved PNG!"
        }
    }
}
