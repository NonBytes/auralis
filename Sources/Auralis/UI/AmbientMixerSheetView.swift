import AppKit
import SwiftUI

@MainActor
final class AmbientMixerWindowController: NSWindowController {
    private let makeView: () -> AmbientMixerView

    init(ambientService: AmbientSoundService) {
        let panel = EscClosablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 486),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        var closeAction: (() -> Void) = {}
        self.makeView = {
            AmbientMixerView(ambientService: ambientService, onClose: { closeAction() })
        }
        super.init(window: panel)
        panel.onEscapeClose = { [weak self] in self?.hide() }
        closeAction = { [weak self] in self?.hide() }

        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(
                x: screen.midX - panel.frame.width * 0.5,
                y: screen.midY - panel.frame.height * 0.5
            ))
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func toggle() {
        if window?.isVisible == true { hide() } else { show() }
    }

    func show() {
        guard let window else { return }
        if window.contentViewController == nil {
            window.setContentViewControllerPreservingFrame(NSHostingController(rootView: makeView()))
        }
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        window?.orderOut(nil)
        window?.setContentViewControllerPreservingFrame(nil)
    }
}

struct AmbientMixerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var ambientService: AmbientSoundService
    let onClose: () -> Void

    @State private var newPresetName: String = ""
    @State private var showSavePresetRow: Bool = false

    private var isDark: Bool { colorScheme == .dark }
    private var cardBg: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    var body: some View {
        VStack(spacing: 12) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "cloud.rain.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                Text("Ambient Soundscapes")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button {
                    ambientService.togglePlayPause()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: ambientService.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(ambientService.isPlaying ? "On" : "Play")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(ambientService.isPlaying ? .white : .primary)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(ambientService.isPlaying ? YTMTheme.red : Color.primary.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ambientService.isPlaying ? "Pause Ambient Soundscapes" : "Play Ambient Soundscapes")

                YTMPillIconButton(icon: "xmark", isDestructive: true, size: 24, help: "Close", action: onClose)
            }

            // Quick Scenes (2x2 grid)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AmbientScene.presets) { scene in
                    Button {
                        ambientService.applyScene(scene)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: scene.icon)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                            Text(scene.name)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(cardBorder, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Apply \(scene.name) ambient scene")
                }
            }

            // 6 Procedural Channels
            VStack(spacing: 9) {
                ForEach(AmbientChannel.allCases) { ch in
                    let val = ambientService.level(for: ch)
                    HStack(spacing: 9) {
                        Image(systemName: ch.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(val > 0.01 ? YTMTheme.red : .secondary)
                            .frame(width: 18)

                        Text(ch.displayName)
                            .font(.system(size: 11.5, weight: val > 0.01 ? .semibold : .medium))
                            .foregroundStyle(val > 0.01 ? .primary : .secondary)
                            .frame(width: 82, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { ambientService.level(for: ch) },
                                set: { ambientService.setLevel($0, for: ch) }
                            ),
                            in: 0.0...1.0
                        )
                        .accessibilityLabel("\(ch.displayName) ambient volume")

                        Text("\(Int(round(val * 100)))%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(val > 0.01 ? .primary : .secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
            .padding(12)
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))

            // Master Volume + Stop All
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("Master")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Slider(value: $ambientService.masterVolume, in: 0.0...1.0)
                    .accessibilityLabel("Ambient master volume")
                Button("Save Mix") {
                    newPresetName = ""
                    showSavePresetRow.toggle()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ambientService.activeCount > 0 ? .primary : .secondary)
                .buttonStyle(.plain)
                .disabled(ambientService.activeCount == 0)

                Button("Clear") {
                    ambientService.stopAll()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ambientService.activeCount > 0 ? YTMTheme.red : .secondary)
                .buttonStyle(.plain)
                .disabled(ambientService.activeCount == 0)
            }
            .padding(.horizontal, 4)

            if showSavePresetRow {
                HStack(spacing: 6) {
                    TextField("Preset name (e.g. Late Coding)", text: $newPresetName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .onSubmit { savePreset() }
                    Button("Save") { savePreset() }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(cardBg)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(cardBorder, lineWidth: 1))
            }

            if !ambientService.customPresets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ambientService.customPresets) { preset in
                            HStack(spacing: 4) {
                                Button(preset.name) {
                                    ambientService.applyCustomPreset(preset)
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .buttonStyle(.plain)

                                Button {
                                    ambientService.deleteCustomPreset(id: preset.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Delete \(preset.name) ambient preset")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(cardBg)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(cardBorder, lineWidth: 1))
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 380, height: 486)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
    }

    private func savePreset() {
        if ambientService.saveCurrentAsPreset(name: newPresetName) != nil {
            newPresetName = ""
            showSavePresetRow = false
        }
    }
}
