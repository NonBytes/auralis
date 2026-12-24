import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct PEQStudioView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var peqStore: PEQStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var dspService: NativeAudioDSPService
    @ObservedObject var autoEQCloud: AutoEQCloudService
    @ObservedObject var abLoop: ABLoopService
    @ObservedObject var testToneGenerator: TestToneGeneratorService
    let onOpenPermissions: () -> Void

    @State private var selectedBandID: UUID? = nil
    @State private var showImportSheet: Bool = false
    @State private var showSaveSheet: Bool = false
    @State private var showCloudSheet: Bool = false
    @State private var showABXSheet: Bool = false
    @State private var showTestToneSheet: Bool = false
    @State private var showProfilePicker: Bool = false
    @State private var showDeviceBindingsPopover: Bool = false
    @State private var showSpatialTuningPopover: Bool = false
    @State private var showAudioScopePopover: Bool = false
    @State private var profileSearchQuery: String = ""
    @State private var importText: String = ""
    @State private var importName: String = "AutoEQ Profile"
    @State private var newProfileName: String = ""
    @State private var statusBanner: String? = nil

    private var isDark: Bool { colorScheme == .dark }

    private var canvasBackground: Color { YTMTheme.canvas(colorScheme) }
    private var cardBackground: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    var body: some View {
        VStack(spacing: 10) {
            headerBar
            engineAndDeviceBar

            // Interactive Frequency Response Graph Card + Isolated Real-Time FFT + A/B Ghost Curve
            PEQFrequencyGraphView(
                profile: $peqStore.activeProfile,
                otherSlotProfile: peqStore.activeSlot == .a ? peqStore.slotBProfile : peqStore.slotAProfile,
                otherSlotLabel: peqStore.activeSlot.other.rawValue,
                isEnabled: peqStore.isEnabled,
                selectedBandID: $selectedBandID,
                meter: dspService.meter,
                showSpectrum: $settings.showSpectrumAnalyzer,
                showGhostCurve: $settings.showABGhostCurve,
                onBandEdited: { peqStore.notifyBandChanged() }
            )
            .frame(height: 215)
            .padding(.horizontal, 14)

            // Parametric Bands Card
            bandsEditorSection
                .padding(.horizontal, 14)

            // Bottom DSP Deck
            bottomDSPStrip
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
        }
        .padding(.top, 12)
        .frame(minWidth: 820, minHeight: 700)
        .background(canvasBackground)
        .tint(YTMTheme.red)
        .overlay(alignment: .bottom) {
            if let banner = statusBanner {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    Text(banner)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(cardBackground)
                        .shadow(color: .black.opacity(isDark ? 0.45 : 0.16), radius: 12, x: 0, y: 4)
                )
                .overlay(
                    Capsule()
                        .stroke(cardBorder, lineWidth: 1)
                )
                .padding(.bottom, 18)
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showImportSheet) { importAutoEQSheet }
        .sheet(isPresented: $showSaveSheet) { saveProfileSheet }
        .sheet(isPresented: $showCloudSheet) {
            AutoEQBrowserView(
                cloudService: autoEQCloud,
                peqStore: peqStore,
                onClose: { showCloudSheet = false },
                onImported: { msg in
                    showCloudSheet = false
                    flashStatus(msg)
                }
            )
        }
        .sheet(isPresented: $showABXSheet) {
            ABXTestView(
                peqStore: peqStore,
                settings: settings,
                onClose: { showABXSheet = false }
            )
        }
        .sheet(isPresented: $showTestToneSheet) {
            TestToneSheetView(
                generator: testToneGenerator,
                onClose: { showTestToneSheet = false }
            )
        }
    }

    // MARK: - Header Bar (YouTube Music Pill Controls)

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Signature A/B PEQ Power Pill
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    peqStore.isEnabled.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(peqStore.isEnabled ? Color.white : Color.secondary.opacity(0.6))
                        .frame(width: 7, height: 7)
                    Text(peqStore.isEnabled ? "PEQ ON" : "PEQ OFF")
                        .font(.system(size: 11.5, weight: .bold))
                }
                .foregroundStyle(peqStore.isEnabled ? .white : .primary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(peqStore.isEnabled ? YTMTheme.red : Color.primary.opacity(0.07))
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            // A/B Instant Compare Switcher (zero-glitch slot toggle, full-capsule hit area)
            HStack(spacing: 2) {
                ForEach(PEQSlot.allCases) { slot in
                    let isSel = peqStore.activeSlot == slot
                    Button {
                        peqStore.switchSlot(slot)
                        selectedBandID = peqStore.activeProfile.bands.first?.id
                    } label: {
                        Text(slot.rawValue)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(isSel ? .white : .primary.opacity(0.75))
                            .frame(width: 26, height: 24)
                            .background(isSel ? YTMTheme.red : Color.clear)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Slot \(slot.rawValue): \(slot == .a ? peqStore.slotAProfile.name : peqStore.slotBProfile.name)")
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())

            YTMPillIconButton(
                icon: "doc.on.doc",
                size: 26,
                help: "Copy Slot \(peqStore.activeSlot.rawValue) → Slot \(peqStore.activeSlot.other.rawValue)"
            ) {
                peqStore.copyActiveSlotToOther()
                flashStatus("Copied \(peqStore.activeSlot.rawValue) → \(peqStore.activeSlot.other.rawValue)")
            }

            // Searchable Profile Picker Popover (handles hundreds of imported presets effortlessly)
            Button {
                profileSearchQuery = ""
                showProfilePicker.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    Text(peqStore.activeProfile.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .frame(maxWidth: 230)
                .background(cardBackground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(cardBorder, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showProfilePicker, arrowEdge: .bottom) {
                searchableProfilePickerPopover
            }

            YTMPillButton(title: "Save", icon: "square.and.arrow.down") {
                newProfileName = peqStore.activeProfile.isBuiltIn ? "\(peqStore.activeProfile.name) Copy" : peqStore.activeProfile.name
                showSaveSheet = true
            }

            if !peqStore.activeProfile.isBuiltIn {
                YTMPillIconButton(icon: "trash", isDestructive: true, help: "Delete Custom Profile") {
                    peqStore.deleteCustomProfile(id: peqStore.activeProfile.id)
                }
            }

            Spacer(minLength: 6)

            YTMPillButton(title: "Cloud EQ", icon: "cloud.fill", isAccent: true) {
                showCloudSheet = true
            }

            YTMPillButton(title: "Folder", icon: "folder.badge.plus") {
                openFolderAndImport()
            }

            YTMPillButton(title: "TXT", icon: "doc.text") {
                importText = NSPasteboard.general.string(forType: .string) ?? ""
                importName = "AutoEQ Profile"
                showImportSheet = true
            }

            YTMPillIconButton(icon: "arrow.up.doc", help: "Copy EqualizerAPO TXT") {
                let txt = peqStore.activeProfile.exportEqualizerAPO()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(txt, forType: .string)
                flashStatus("Copied EqualizerAPO")
            }

            YTMPillButton(title: "Flat", icon: nil) {
                peqStore.resetToFlat()
                flashStatus("Reset to 0 dB")
            }
        }
        .padding(.horizontal, 14)
    }

    // MARK: - Unified CoreAudio Engine + Output Device Card

    private var isProfileFlat: Bool {
        abs(peqStore.activeProfile.preamp) < 0.05 &&
        peqStore.activeProfile.bands.allSatisfy { !$0.enabled || abs($0.gain) < 0.05 }
    }

    private var engineAndDeviceBar: some View {
        let uid = dspService.currentOutputDeviceUID
        let devName = dspService.currentOutputDeviceName
        let currentBinding = peqStore.binding(forDeviceUID: uid)

        return HStack(spacing: 10) {
            // DSP Engine Live Status
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7.5, height: 7.5)
                Text(dspShortLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            if peqStore.isEnabled && isProfileFlat {
                Text("Flat 0 dB")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.14))
                    .clipShape(Capsule())
            }

            Divider().frame(height: 14)

            // Current Output Device Switcher + Auto-Switch Binding
            HStack(spacing: 6) {
                Menu {
                    ForEach(dspService.availableOutputDevices) { dev in
                        Button {
                            _ = dspService.setDefaultOutputDevice(uid: dev.uid)
                        } label: {
                            if dev.uid == uid {
                                Label(dev.name, systemImage: "checkmark")
                            } else {
                                Text(dev.name)
                            }
                        }
                    }
                    if dspService.availableOutputDevices.isEmpty {
                        Text("No output devices found")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "headphones")
                            .font(.system(size: 11))
                            .foregroundStyle(YTMTheme.red)
                        Text(devName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Click to switch macOS Audio Output Device")

                if let binding = currentBinding {
                    Text("→ \(peqStore.profileName(for: binding))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(YTMTheme.redSoft)
                        .lineLimit(1)
                }

                // DSP Audio Scope & Custom Apps / All Mac Audio Picker
                Button {
                    showAudioScopePopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: settings.dspAudioScope.iconName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(audioScopeButtonLabel)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(settings.dspAudioScope == .systemWide || showAudioScopePopover ? .white : .primary)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(
                        settings.dspAudioScope == .systemWide || showAudioScopePopover
                            ? YTMTheme.red
                            : Color.primary.opacity(0.065)
                    )
                    .clipShape(Capsule())
                    .overlay(alignment: .topTrailing) {
                        if settings.dspAudioScope == .selectedApps && !settings.customAudioApps.isEmpty {
                            Circle()
                                .fill(YTMTheme.red)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(cardBackground, lineWidth: 1.5))
                                .offset(x: 1, y: -1)
                        }
                    }
                    .fixedSize()
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showAudioScopePopover, arrowEdge: .bottom) {
                    DSPAudioScopePopoverView(settings: settings, dspService: dspService)
                }
                .help("Choose which macOS apps pass through 64-bit PEQ & Spatial Audio (Custom Apps or All Mac Audio)")
            }

            Spacer(minLength: 4)

            if case .permissionRequired = dspService.status {
                YTMPillButton(title: "Grant Audio Permission", icon: "lock.open", isAccent: true) {
                    onOpenPermissions()
                }
                YTMPillButton(title: "Retry", icon: "arrow.clockwise") {
                    dspService.retryActivation()
                }
            } else {
                YTMToggleChip(
                    title: "Auto-Switch",
                    icon: "arrow.triangle.2.circlepath",
                    isOn: $settings.autoSwitchPEQByDevice
                )

                YTMPillButton(
                    title: currentBinding == nil ? "Bind" : "Update",
                    icon: "link"
                ) {
                    peqStore.bindCurrentState(toDeviceUID: uid, deviceName: devName)
                    let label = peqStore.isEnabled ? peqStore.activeProfile.name : "Bypass"
                    flashStatus("Bound \(devName) → \(label)")
                }
                .disabled(uid.isEmpty)

                if currentBinding != nil {
                    YTMPillIconButton(icon: "link.badge.plus", isDestructive: true, help: "Unbind Device") {
                        peqStore.unbindDevice(uid: uid)
                        flashStatus("Unbound \(devName)")
                    }
                }

                if !peqStore.deviceBindings.isEmpty {
                    Button {
                        showDeviceBindingsPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "list.bullet")
                            Text("\(peqStore.deviceBindings.count)")
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showDeviceBindingsPopover, arrowEdge: .bottom) {
                        deviceBindingsPopover
                    }
                }

                if dspService.status.isHealthyActive {
                    PEQLiveOutputMeterView(meter: dspService.meter)
                        .padding(.leading, 4)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(cardBorder, lineWidth: 1))
        .padding(.horizontal, 14)
    }

    private var audioScopeButtonLabel: String {
        switch settings.dspAudioScope {
        case .systemWide:
            return settings.excludedSystemAudioApps.isEmpty
                ? "All Mac Audio"
                : "All Mac (-\(settings.excludedSystemAudioApps.count))"
        case .selectedApps:
            let extra = settings.customAudioApps.count
            return extra > 0 ? "Apps (3+\(extra))" : "Apps (3)"
        }
    }

    private var dspShortLabel: String {
        switch dspService.status {
        case .bypassed: return "Bypassed"
        case .waitingForPlayback: return "Armed (Play a song)"
        case .active(let sr, _): return "64-bit DSP • \(sr / 1000)kHz"
        case .permissionRequired: return "Permission Needed"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    private var statusColor: Color {
        switch dspService.status {
        case .active: return YTMTheme.green
        case .waitingForPlayback: return .orange
        case .permissionRequired, .error: return YTMTheme.red
        case .bypassed: return .secondary.opacity(0.5)
        }
    }

    private var spatialTuningPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "person.spatialaudio.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    Text("Spatial Audio Tuning")
                        .font(.system(size: 13, weight: .bold))
                }
                Spacer()
                YTMPillButton(title: "Reset", icon: "arrow.counterclockwise", height: 22) {
                    settings.resetSpatialTuning()
                }
                .disabled(!settings.isSpatialTuningCustomized)
                .opacity(settings.isSpatialTuningCustomized ? 1.0 : 0.45)
            }

            Divider().opacity(0.45)

            spatialTuneRow(
                title: "Room Size",
                subtitle: "Tight nearfield ↔ Grand hall",
                value: Binding(
                    get: { settings.spatialRoomSize },
                    set: { settings.spatialRoomSize = round($0 * 20) / 20 }
                ),
                range: 0.5...2.0,
                bipolarCenter: 1.0,
                display: String(format: "%.2fx", settings.spatialRoomSize),
                isModified: abs(settings.spatialRoomSize - 1.0) > 0.02
            )

            spatialTuneRow(
                title: "Stage Width",
                subtitle: "Out-of-head 3D width without extra reverb",
                value: Binding(
                    get: { settings.spatialWidth },
                    set: { settings.spatialWidth = round($0 * 100) / 100 }
                ),
                range: 0.0...1.0,
                bipolarCenter: nil,
                display: "\(Int(round(settings.spatialWidth * 100)))%",
                isModified: abs(settings.spatialWidth - 0.65) > 0.02
            )

            spatialTuneRow(
                title: "Decay / Air",
                subtitle: "Dry studio ↔ Lush ambient tail",
                value: Binding(
                    get: { settings.spatialDecay },
                    set: { settings.spatialDecay = round($0 * 100) / 100 }
                ),
                range: 0.0...1.0,
                bipolarCenter: nil,
                display: "\(Int(round(settings.spatialDecay * 100)))%",
                isModified: abs(settings.spatialDecay - 0.55) > 0.02
            )

            spatialTuneRow(
                title: "Wall Damping",
                subtitle: "Warm wood ↔ Bright airy reflections",
                value: Binding(
                    get: { settings.spatialBrightness },
                    set: { settings.spatialBrightness = round($0 * 100) / 100 }
                ),
                range: 0.0...1.0,
                bipolarCenter: 0.5,
                display: settings.spatialBrightness < 0.42 ? "Warm" : (settings.spatialBrightness > 0.65 ? "Bright" : "Neutral"),
                isModified: abs(settings.spatialBrightness - 0.55) > 0.02
            )

            spatialTuneRow(
                title: "Vocal Focus",
                subtitle: "Keep center vocals crisp & forward",
                value: Binding(
                    get: { settings.spatialVocalFocus },
                    set: { settings.spatialVocalFocus = round($0 * 100) / 100 }
                ),
                range: 0.0...1.0,
                bipolarCenter: nil,
                display: "\(Int(round(settings.spatialVocalFocus * 100)))%",
                isModified: abs(settings.spatialVocalFocus - 0.50) > 0.02
            )
        }
        .padding(14)
        .frame(width: 330)
        .background(canvasBackground)
        .tint(YTMTheme.red)
    }

    private func spatialTuneRow(
        title: String,
        subtitle: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        bipolarCenter: Double?,
        display: String,
        isModified: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(display)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isModified ? YTMTheme.red : .secondary)
                    .frame(width: 54, alignment: .trailing)
            }
            YTMSlimSlider(value: value, range: range, bipolarCenter: bipolarCenter)
        }
    }

    private var deviceBindingsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved Audio Device Profiles")
                .font(.system(size: 12.5, weight: .semibold))

            ForEach(Array(peqStore.deviceBindings.values).sorted(by: { $0.deviceName < $1.deviceName })) { binding in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(binding.deviceName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Text(peqStore.profileName(for: binding))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("Bypass (PEQ OFF)") {
                            peqStore.bindProfile(nil, toDeviceUID: binding.deviceUID, deviceName: binding.deviceName)
                        }
                        Divider()
                        ForEach(peqStore.allProfiles) { p in
                            Button(p.name) {
                                peqStore.bindProfile(p.id, toDeviceUID: binding.deviceUID, deviceName: binding.deviceName)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(peqStore.profileName(for: binding))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Color.primary.opacity(0.07))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)

                    Button {
                        peqStore.unbindDevice(uid: binding.deviceUID)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    // MARK: - Parametric Bands Card

    private var bandsEditorSection: some View {
        VStack(spacing: 0) {
            HStack {
                Text("PARAMETRIC BANDS")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)

                Text("\(peqStore.activeProfile.bands.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())

                Spacer()

                YTMPillButton(title: "ABX Test", icon: "ear.and.waveform", height: 24) {
                    showABXSheet = true
                }

                YTMPillButton(title: "Test Tone", icon: "waveform.path", isAccent: testToneGenerator.isPlaying, height: 24) {
                    showTestToneSheet = true
                }

                YTMPillButton(title: "Auto-Preamp", icon: "wand.and.stars", height: 24) {
                    peqStore.applyAutoPreamp()
                    flashStatus(String(format: "Auto-Preamp: %.1f dB", peqStore.activeProfile.preamp))
                }

                YTMPillButton(title: "Add Band", icon: "plus", isAccent: true, height: 24) {
                    peqStore.addBand()
                    selectedBandID = peqStore.activeProfile.bands.last?.id
                }
                .disabled(peqStore.activeProfile.bands.count >= 20)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            // Column headers
            HStack(spacing: 8) {
                Text("").frame(width: 22)
                Text("#").frame(width: 18)
                Text("Type").frame(width: 96, alignment: .leading)
                Text("Frequency").frame(maxWidth: .infinity, alignment: .leading)
                Text("Gain").frame(maxWidth: .infinity, alignment: .leading)
                Text("Q Factor").frame(width: 146, alignment: .leading)
                Text("").frame(width: 22)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 5)

            Divider().opacity(0.45)

            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(peqStore.activeProfile.bands.enumerated()), id: \.element.id) { index, band in
                        PEQBandRowView(
                            index: index,
                            band: bindingForBand(at: index),
                            isSelected: selectedBandID == band.id,
                            onSelect: { selectedBandID = band.id },
                            onDelete: { peqStore.removeBand(id: band.id) }
                        )
                    }
                }
                .padding(8)
            }
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(cardBorder, lineWidth: 1))
    }

    private func bindingForBand(at index: Int) -> Binding<PEQBand> {
        Binding(
            get: {
                guard peqStore.activeProfile.bands.indices.contains(index) else {
                    return PEQBand(frequency: 1000, gain: 0, q: 1.0)
                }
                return peqStore.activeProfile.bands[index]
            },
            set: { newValue in
                guard peqStore.activeProfile.bands.indices.contains(index) else { return }
                peqStore.activeProfile.bands[index] = newValue
                peqStore.notifyBandChanged()
            }
        )
    }

    // MARK: - Bottom DSP Deck

    private var bottomDSPStrip: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                // Preamp
                HStack(spacing: 8) {
                    Text("Preamp")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .leading)

                    YTMSlimSlider(
                        value: Binding(
                            get: { peqStore.activeProfile.preamp },
                            set: {
                                peqStore.activeProfile.preamp = round($0 * 10) / 10
                                peqStore.notifyBandChanged()
                            }
                        ),
                        range: -15...15,
                        bipolarCenter: 0
                    )
                    .frame(width: 150)

                    Text(String(format: "%+.1f dB", peqStore.activeProfile.preamp))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .frame(width: 58, alignment: .trailing)
                }

                Spacer()

                YTMToggleChip(
                    title: "Loudness Normalization",
                    icon: "waveform.badge.magnifyingglass",
                    isOn: $settings.loudnessNormalizationEnabled
                )

                YTMToggleChip(
                    title: "Audio-Only",
                    icon: "headphones",
                    isOn: $settings.audioOnlyMode
                )
            }

            Divider().opacity(0.4)

            // Row 2: Headphone Crossfeed + L/R Balance + Mono
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Text("Crossfeed")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSegmentedPill(
                        items: CrossfeedMode.allCases.map {
                            YTMSegmentedItem(id: $0, label: $0.displayName, icon: nil)
                        },
                        selection: $settings.crossfeedMode,
                        height: 24
                    )
                    .frame(width: 224)
                }

                Divider().frame(height: 16)

                HStack(spacing: 6) {
                    Text("Balance")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.stereoBalance },
                            set: {
                                let snapped = abs($0) < 0.03 ? 0.0 : round($0 * 100) / 100
                                settings.stereoBalance = snapped
                            }
                        ),
                        range: -1.0...1.0,
                        bipolarCenter: 0
                    )
                    .frame(width: 112)

                    Button {
                        settings.stereoBalance = 0.0
                    } label: {
                        Text(formatBalance(settings.stereoBalance))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(abs(settings.stereoBalance) > 0.005 ? YTMTheme.red : .secondary)
                            .frame(width: 44, height: 22, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Click to center L/R balance")
                }

                Spacer()

                YTMToggleChip(
                    title: "L↔R",
                    icon: "arrow.left.arrow.right",
                    isOn: $settings.channelSwapEnabled
                )

                YTMToggleChip(
                    title: "Mono",
                    icon: "circle.lefthalf.filled",
                    isOn: $settings.monoAudioEnabled
                )
            }

            Divider().opacity(0.4)

            // Row 2b: 64-bit Binaural Spatial Audio (Studio / Cinema / Concert) + Depth
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "person.spatialaudio.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(settings.spatialAudioMode == .off ? .secondary : YTMTheme.red)
                    Text("Spatial")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSegmentedPill(
                        items: SpatialAudioMode.allCases.map {
                            YTMSegmentedItem(id: $0, label: $0.displayName, icon: nil)
                        },
                        selection: $settings.spatialAudioMode,
                        height: 24
                    )
                    .frame(width: 248)
                }

                Divider().frame(height: 16)

                HStack(spacing: 8) {
                    Text("Depth")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.spatialAudioDepth },
                            set: { settings.spatialAudioDepth = round($0 * 100) / 100 }
                        ),
                        range: 0.0...1.0,
                        disabled: settings.spatialAudioMode == .off || settings.monoAudioEnabled
                    )
                    .frame(width: 120)

                    Button {
                        settings.spatialAudioDepth = 0.65
                    } label: {
                        Text("\(Int(round(settings.spatialAudioDepth * 100)))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(settings.spatialAudioMode != .off ? YTMTheme.red : .secondary)
                            .frame(width: 38, height: 20, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Spatial Audio overall depth — click to reset to 65%")
                }

                Button {
                    showSpatialTuningPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Tune")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(showSpatialTuningPopover ? .white : .primary)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(showSpatialTuningPopover ? YTMTheme.red : Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                    .overlay(alignment: .topTrailing) {
                        if settings.isSpatialTuningCustomized {
                            Circle()
                                .fill(YTMTheme.red)
                                .frame(width: 7, height: 7)
                                .overlay(
                                    Circle()
                                        .stroke(cardBackground, lineWidth: 1.5)
                                )
                                .offset(x: 1, y: -1)
                        }
                    }
                    .fixedSize()
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(settings.spatialAudioMode == .off || settings.monoAudioEnabled)
                .opacity((settings.spatialAudioMode == .off || settings.monoAudioEnabled) ? 0.45 : 1.0)
                .popover(isPresented: $showSpatialTuningPopover, arrowEdge: .top) {
                    spatialTuningPopover
                }
                .help("Fine-tune Room Size, Stage Width, Decay, Wall Damping & Vocal Focus")

                Spacer(minLength: 4)

                Text(settings.spatialAudioMode.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Divider().opacity(0.4)

            // Row 3: Quick Tone Overlay (Bass / Treble) + Width + Tube Warmth
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("Bass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.toneBassDB },
                            set: { settings.toneBassDB = abs($0) < 0.2 ? 0.0 : round($0 * 2) / 2 }
                        ),
                        range: -6.0...6.0,
                        bipolarCenter: 0
                    )
                    .frame(width: 82)
                    Button { settings.toneBassDB = 0 } label: {
                        Text(String(format: "%+.1f", settings.toneBassDB))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(abs(settings.toneBassDB) > 0.05 ? YTMTheme.red : .secondary)
                            .frame(width: 34, height: 20, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Quick Bass overlay shelf (105 Hz) — click to reset")
                }

                HStack(spacing: 6) {
                    Text("Treble")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.toneTrebleDB },
                            set: { settings.toneTrebleDB = abs($0) < 0.2 ? 0.0 : round($0 * 2) / 2 }
                        ),
                        range: -6.0...6.0,
                        bipolarCenter: 0
                    )
                    .frame(width: 82)
                    Button { settings.toneTrebleDB = 0 } label: {
                        Text(String(format: "%+.1f", settings.toneTrebleDB))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(abs(settings.toneTrebleDB) > 0.05 ? YTMTheme.red : .secondary)
                            .frame(width: 34, height: 20, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Quick Treble overlay shelf (8.5 kHz) — click to reset")
                }

                Divider().frame(height: 16)

                HStack(spacing: 6) {
                    Text("Width")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.stereoWidth },
                            set: {
                                let snapped = abs($0 - 1.0) < 0.025 ? 1.0 : round($0 * 100) / 100
                                settings.stereoWidth = snapped
                            }
                        ),
                        range: 0.5...1.5,
                        bipolarCenter: 1.0,
                        disabled: settings.monoAudioEnabled
                    )
                    .frame(width: 82)

                    Button {
                        settings.stereoWidth = 1.0
                    } label: {
                        Text("\(Int(round(settings.stereoWidth * 100)))%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(abs(settings.stereoWidth - 1.0) > 0.01 ? YTMTheme.red : .secondary)
                            .frame(width: 36, height: 20, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Click to reset Stereo Width to 100%")
                }

                Divider().frame(height: 16)

                HStack(spacing: 6) {
                    Text("Tube")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.tubeWarmth },
                            set: { settings.tubeWarmth = round($0 * 100) / 100 }
                        ),
                        range: 0.0...1.0
                    )
                    .frame(width: 82)

                    Button {
                        settings.tubeWarmth = 0.0
                    } label: {
                        Text(settings.tubeWarmth < 0.01 ? "Off" : "\(Int(round(settings.tubeWarmth * 100)))%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(settings.tubeWarmth >= 0.01 ? YTMTheme.red : .secondary)
                            .frame(width: 32, height: 20, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Click to turn Tube Warmth off")
                }

                Spacer(minLength: 0)
            }

            Divider().opacity(0.4)

            // Row 4: Playback Speed, Pitch & A-B Section Loop
            HStack(spacing: 10) {
                Text("Speed")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .leading)

                YTMSlimSlider(
                    value: Binding(
                        get: { settings.playbackRate },
                        set: { settings.playbackRate = round($0 * 20) / 20 }
                    ),
                    range: 0.5...2.0
                )
                .frame(width: 110)

                Text(String(format: "%.2fx", settings.playbackRate))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .frame(width: 40, alignment: .trailing)

                HStack(spacing: 4) {
                    ForEach([0.75, 1.0, 1.25, 1.5], id: \.self) { preset in
                        let isSelected = abs(settings.playbackRate - preset) < 0.01
                        Button {
                            settings.playbackRate = preset
                        } label: {
                            Text(String(format: "%.2gx", preset))
                                .font(.system(size: 10.5, weight: isSelected ? .bold : .medium, design: .monospaced))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .padding(.horizontal, 7)
                                .frame(height: 22)
                                .background(isSelected ? YTMTheme.red : Color.primary.opacity(0.07))
                                .clipShape(Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                YTMToggleChip(
                    title: "Pitch",
                    icon: "tuningfork",
                    isOn: $settings.preservesPitch
                )

                Divider().frame(height: 16)

                // A-B Loop Controls
                HStack(spacing: 4) {
                    Text("Loop")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    YTMPillButton(title: "A", icon: nil, isAccent: abLoop.pointA != nil, height: 22) {
                        abLoop.setPointA()
                    }
                    YTMPillButton(title: "B", icon: nil, isAccent: abLoop.isLooping, height: 22) {
                        abLoop.setPointB()
                    }
                    if let label = abLoop.statusLabel {
                        Text(label)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(YTMTheme.red)
                            .lineLimit(1)
                        YTMPillIconButton(icon: "xmark", isDestructive: true, size: 20, help: "Clear A-B Loop") {
                            abLoop.clear()
                        }
                    }
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(cardBorder, lineWidth: 1))
    }

    // MARK: - Sheets

    private var searchableProfilePickerPopover: some View {
        let query = profileSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredBuiltIn = query.isEmpty
            ? PEQProfile.builtInProfiles
            : PEQProfile.builtInProfiles.filter { $0.name.localizedCaseInsensitiveContains(query) }
        let filteredCustom = query.isEmpty
            ? peqStore.customProfiles
            : peqStore.customProfiles.filter { $0.name.localizedCaseInsensitiveContains(query) }

        return VStack(spacing: 10) {
            // Search input
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("Search \(peqStore.allProfiles.count) profiles…", text: $profileSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !profileSearchQuery.isEmpty {
                    Button {
                        profileSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if !filteredCustom.isEmpty {
                        HStack {
                            Text("CUSTOM PROFILES (\(filteredCustom.count))")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 2)

                        ForEach(filteredCustom) { profile in
                            profilePickerRow(profile: profile, allowDelete: true)
                        }
                    }

                    if !filteredBuiltIn.isEmpty {
                        Text("BUILT-IN PRESETS")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.top, filteredCustom.isEmpty ? 2 : 8)

                        ForEach(filteredBuiltIn) { profile in
                            profilePickerRow(profile: profile, allowDelete: false)
                        }
                    }

                    if filteredBuiltIn.isEmpty && filteredCustom.isEmpty {
                        Text("No profiles match “\(query)”")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                }
            }
            .frame(maxHeight: 300)

            Divider().opacity(0.45)

            HStack(spacing: 6) {
                YTMPillButton(title: "Import File…", icon: "doc.badge.plus", height: 24) {
                    showProfilePicker = false
                    openTextFileAndImportDirectly()
                }

                YTMPillButton(title: "Folder…", icon: "folder.badge.plus", isAccent: true, height: 24) {
                    showProfilePicker = false
                    openFolderAndImport()
                }

                Spacer()

                if !peqStore.customProfiles.isEmpty {
                    Button("Clear") {
                        peqStore.clearAllCustomProfiles()
                        flashStatus("Cleared custom profiles")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(width: 310)
    }

    private func profilePickerRow(profile: PEQProfile, allowDelete: Bool) -> some View {
        let isActive = peqStore.activeProfile.id == profile.id
        return HStack(spacing: 8) {
            Button {
                peqStore.selectProfile(profile)
                selectedBandID = profile.bands.first?.id
                showProfilePicker = false
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "waveform")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isActive ? YTMTheme.red : .secondary)
                    Text(profile.name)
                        .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(profile.bands.count)b")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if allowDelete {
                Button {
                    peqStore.deleteCustomProfile(id: profile.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("Delete Profile")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isActive ? YTMTheme.red.opacity(0.10) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var importAutoEQSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Import AutoEQ / EqualizerAPO Profile")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                YTMPillButton(title: "Choose Folder…", icon: "folder.badge.plus") {
                    showImportSheet = false
                    openFolderAndImport()
                }
                YTMPillButton(title: "Choose .txt…", icon: "doc.text") {
                    openTextFile()
                }
            }

            Text("Paste ParametricEQ text from AutoEQ, Oratory1990, or squig.link:")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            YTMTextField(placeholder: "Profile Name (e.g. Sennheiser HD 800 S)", text: $importName)

            TextEditor(text: $importText)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(height: 180)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))

            HStack {
                Spacer()
                YTMPillButton(title: "Cancel", icon: nil) { showImportSheet = false }
                YTMPillButton(title: "Import & Apply", icon: "checkmark", isAccent: true) {
                    let name = importName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if peqStore.importEqualizerAPO(importText, name: name.isEmpty ? "Imported AutoEQ" : name) {
                        showImportSheet = false
                        flashStatus("Imported \(peqStore.activeProfile.bands.count) bands")
                    } else {
                        flashStatus("Invalid EqualizerAPO format")
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 480)
        .background(canvasBackground)
        .tint(YTMTheme.red)
    }

    private var saveProfileSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save PEQ Profile")
                .font(.system(size: 15, weight: .semibold))

            YTMTextField(placeholder: "Profile name (e.g. HD 800 S, AirPods Pro)", text: $newProfileName)

            HStack {
                Spacer()
                YTMPillButton(title: "Cancel", icon: nil) { showSaveSheet = false }
                YTMPillButton(title: "Save", icon: "checkmark", isAccent: true) {
                    peqStore.saveAsCustomProfile(name: newProfileName)
                    showSaveSheet = false
                    flashStatus("Saved profile")
                }
                .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 350)
        .background(canvasBackground)
        .tint(YTMTheme.red)
    }

    private func openTextFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            importText = content
            importName = url.deletingPathExtension().lastPathComponent
        }
    }

    private func openTextFileAndImportDirectly() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import PEQ File"
        panel.message = "Select one or more AutoEQ / EqualizerAPO .txt preset files."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var count = 0
        for url in panel.urls {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            if peqStore.importEqualizerAPO(content, name: name) {
                count += 1
            }
        }
        if count > 0 {
            flashStatus(count == 1 ? "Imported \(peqStore.activeProfile.name)" : "Imported \(count) PEQ files")
        } else {
            flashStatus("Invalid EqualizerAPO format")
        }
    }

    private func openFolderAndImport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import PEQ Folder"
        panel.message = "Select a folder containing AutoEQ / EqualizerAPO .txt preset files (subfolders included)."
        if panel.runModal() == .OK, let folderURL = panel.url {
            flashStatus("Importing PEQ folder…")
            Task {
                let result = await peqStore.importEqualizerAPOFolderAsync(at: folderURL)
                let total = result.imported + result.updated
                if total > 0 {
                    if result.updated > 0 {
                        flashStatus("Imported \(result.imported), updated \(result.updated) profiles")
                    } else {
                        flashStatus("Imported \(result.imported) PEQ profiles")
                    }
                } else {
                    flashStatus("No valid EqualizerAPO .txt files found")
                }
            }
        }
    }

    private func formatBalance(_ val: Double) -> String {
        if abs(val) < 0.01 { return "C" }
        let pct = Int(round(abs(val) * 100))
        return val < 0 ? "L \(pct)%" : "R \(pct)%"
    }

    private func flashStatus(_ msg: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            statusBanner = msg
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            withAnimation(.easeOut(duration: 0.22)) {
                if statusBanner == msg { statusBanner = nil }
            }
        }
    }
}

// MARK: - Styled Parametric Band Row

private struct PEQBandRowView: View {
    let index: Int
    @Binding var band: PEQBand
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            // Custom circular crimson enable toggle
            Button {
                band.enabled.toggle()
                onSelect()
            } label: {
                ZStack {
                    Circle()
                        .fill(band.enabled ? YTMTheme.red : Color.primary.opacity(0.12))
                        .frame(width: 16, height: 16)
                    if band.enabled {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 22, height: 22)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)

            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(isSelected ? YTMTheme.red : .secondary)
                .frame(width: 18)

            // Custom clean Filter Type Menu pill
            Menu {
                ForEach(PEQFilterType.allCases) { type in
                    Button {
                        band.type = type
                        onSelect()
                    } label: {
                        if band.type == type {
                            Label(type.displayName, systemImage: "checkmark")
                        } else {
                            Text(type.displayName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(band.type.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 9)
                .frame(width: 96, height: 24)
                .background(Color.primary.opacity(0.065))
                .clipShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)

            // Frequency (Log slider)
            HStack(spacing: 6) {
                YTMSlimSlider(
                    value: Binding(
                        get: { log10(max(20, min(20_000, band.frequency))) },
                        set: {
                            let hz = pow(10.0, $0)
                            band.frequency = hz < 100 ? round(hz) : (hz < 1000 ? round(hz / 5) * 5 : round(hz / 10) * 10)
                        }
                    ),
                    range: log10(20.0)...log10(20_000.0),
                    onEditStart: onSelect
                )

                Text(formatFreq(band.frequency))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 52, alignment: .trailing)
            }
            .frame(maxWidth: .infinity)

            // Gain (Center-zero bipolar slider)
            HStack(spacing: 6) {
                YTMSlimSlider(
                    value: Binding(
                        get: { band.gain },
                        set: { band.gain = round($0 * 10) / 10 }
                    ),
                    range: -15...15,
                    bipolarCenter: 0,
                    disabled: !band.type.usesGain,
                    onEditStart: onSelect
                )

                Text(band.type.usesGain ? String(format: "%+.1f", band.gain) : "—")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(band.type.usesGain && abs(band.gain) > 0.05 ? .primary : .secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            .frame(maxWidth: .infinity)

            // Q Factor
            HStack(spacing: 6) {
                YTMSlimSlider(
                    value: Binding(
                        get: { log10(max(0.1, min(18.0, band.q))) },
                        set: { band.q = round(pow(10.0, $0) * 100) / 100 }
                    ),
                    range: log10(0.1)...log10(18.0),
                    onEditStart: onSelect
                )

                Text(String(format: "%.2f", band.q))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 36, alignment: .trailing)
            }
            .frame(width: 146)

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(isHovering ? 0.08 : 0.0))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(width: 22)
            .help("Remove Band")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? YTMTheme.red.opacity(0.08) : (isHovering ? Color.primary.opacity(0.04) : Color.clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(YTMTheme.red)
                    .frame(width: 3, height: 18)
                    .offset(x: 1)
            }
        }
        .opacity(band.enabled ? 1.0 : 0.52)
        .onHover { isHovering = $0 }
        .onTapGesture { onSelect() }
    }

    private func formatFreq(_ hz: Double) -> String {
        if hz >= 1000 {
            return String(format: "%.1fk", hz / 1000.0)
        }
        return String(format: "%.0f Hz", hz)
    }
}

// MARK: - Isolated 22 Hz Output Level + Limiter Gain Reduction + Clip LED Meter

private struct PEQLiveOutputMeterView: View {
    @ObservedObject var meter: DSPMeterState

    var body: some View {
        HStack(spacing: 7) {
            // Stereo Output Level
            HStack(spacing: 4) {
                Text("OUT")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                VStack(spacing: 2.5) {
                    meterBar(level: meter.levelL)
                    meterBar(level: meter.levelR)
                }
                .frame(width: 56)
            }

            // Limiter Gain Reduction (GR) + Clipping LED
            HStack(spacing: 3) {
                Text("GR")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(meter.gainReductionDB > 0.3 ? .orange : .secondary)

                GeometryReader { geo in
                    let norm = CGFloat(min(max(meter.gainReductionDB / 12.0, 0), 1))
                    ZStack(alignment: .trailing) {
                        Capsule().fill(Color.primary.opacity(0.10))
                        Capsule()
                            .fill(meter.gainReductionDB > 4.0 ? YTMTheme.red : Color.orange)
                            .frame(width: geo.size.width * norm)
                    }
                }
                .frame(width: 30, height: 5)

                Circle()
                    .fill(meter.isClipping ? YTMTheme.red : Color.primary.opacity(0.12))
                    .frame(width: 6.5, height: 6.5)
                    .help(meter.isClipping ? "Peak Limiter Engaged (Clipping prevented — lower Preamp)" : "No Clipping")
            }
        }
    }

    private func meterBar(level: Float) -> some View {
        let clamped = CGFloat(min(max(level, 0), 1))
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [YTMTheme.green, clamped > 0.85 ? YTMTheme.red : YTMTheme.green],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: 3.5)
    }
}

// MARK: - Isolated 22 Hz RTA Spectrum Canvas Layer (zero EQ-curve redraw during playback)

private struct PEQSpectrumCanvasView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var meter: DSPMeterState
    let plotRect: CGRect

    var body: some View {
        Canvas { context, _ in
            let bins = meter.spectrumBins
            let count = bins.count
            guard count >= 2 else { return }

            var fillPath = Path()
            var strokePath = Path()
            let stepX = plotRect.width / CGFloat(count - 1)
            let scaleY = plotRect.height * 0.92

            // Stream points directly without allocating a temporary [CGPoint] array 22x/sec
            let firstLevel = CGFloat(min(max(bins[0], 0), 1))
            var prev = CGPoint(x: plotRect.minX, y: plotRect.maxY - firstLevel * scaleY)
            strokePath.move(to: prev)
            fillPath.move(to: CGPoint(x: prev.x, y: plotRect.maxY))
            fillPath.addLine(to: prev)

            for i in 1..<count {
                let xPos = plotRect.minX + CGFloat(i) * stepX
                let level = CGFloat(min(max(bins[i], 0), 1))
                let curr = CGPoint(x: xPos, y: plotRect.maxY - level * scaleY)
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                strokePath.addQuadCurve(to: mid, control: prev)
                fillPath.addQuadCurve(to: mid, control: prev)
                prev = curr
            }
            strokePath.addLine(to: prev)
            fillPath.addLine(to: prev)
            fillPath.addLine(to: CGPoint(x: prev.x, y: plotRect.maxY))
            fillPath.closeSubpath()

            let baseColor: Color = colorScheme == .dark ? Color.white : Color(red: 0.25, green: 0.25, blue: 0.30)
            let grad = Gradient(colors: [
                YTMTheme.redSoft.opacity(colorScheme == .dark ? 0.28 : 0.20),
                baseColor.opacity(colorScheme == .dark ? 0.08 : 0.05)
            ])
            context.fill(
                fillPath,
                with: .linearGradient(grad, startPoint: CGPoint(x: plotRect.midX, y: plotRect.minY), endPoint: CGPoint(x: plotRect.midX, y: plotRect.maxY))
            )
            context.stroke(
                strokePath,
                with: .color(baseColor.opacity(colorScheme == .dark ? 0.26 : 0.22)),
                style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
            )
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Interactive Frequency Response Canvas (20 Hz - 20 kHz)

private struct PEQFrequencyGraphView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var profile: PEQProfile
    let otherSlotProfile: PEQProfile
    let otherSlotLabel: String
    let isEnabled: Bool
    @Binding var selectedBandID: UUID?
    let meter: DSPMeterState
    @Binding var showSpectrum: Bool
    @Binding var showGhostCurve: Bool
    let onBandEdited: () -> Void

    private let maxDB = 18.0

    private let gridFreqs: [(Double, String)] = [
        (30, "30"), (60, "60"), (125, "125"), (250, "250"),
        (500, "500"), (1000, "1k"), (2000, "2k"), (4000, "4k"),
        (8000, "8k"), (16000, "16k")
    ]
    private let gridDBs: [Double] = [-12, -6, 0, 6, 12]

    var body: some View {
        GeometryReader { geo in
            let plotRect = CGRect(
                x: 34,
                y: 12,
                width: max(10, geo.size.width - 48),
                height: max(10, geo.size.height - 32)
            )

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(YTMTheme.card(colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1)
                    )

                // Layer 1: Live RTA Spectrum (updates independently at 22 Hz ONLY when enabled)
                if showSpectrum {
                    PEQSpectrumCanvasView(meter: meter, plotRect: plotRect)
                }

                // Layer 2: Static Grid + A/B Ghost Curve + EQ Curves (0 Hz during idle playback; redraws ONLY on EQ edits)
                Canvas { context, _ in
                    drawGrid(in: context, rect: plotRect)
                    if showGhostCurve {
                        drawGhostSlotCurve(in: context, rect: plotRect)
                    }
                    drawSelectedBandCurve(in: context, rect: plotRect)
                    drawEQCurves(in: context, rect: plotRect)
                }
                .allowsHitTesting(false)

                // Subtle A/B Ghost & RTA Spectrum toggle pills in top-right corner of graph
                VStack {
                    HStack(spacing: 5) {
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showGhostCurve.toggle()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(showGhostCurve ? Color.cyan : Color.secondary.opacity(0.6))
                                    .frame(width: 5.5, height: 5.5)
                                Text("Slot \(otherSlotLabel)")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            }
                            .foregroundStyle(showGhostCurve ? .primary : .secondary)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(showGhostCurve ? Color.cyan.opacity(0.18) : Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Overlay Slot \(otherSlotLabel) (\(otherSlotProfile.name)) dashed ghost curve")

                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showSpectrum.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.system(size: 9, weight: .bold))
                                Text("RTA")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            }
                            .foregroundStyle(showSpectrum ? .white : .secondary)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(showSpectrum ? YTMTheme.red.opacity(0.85) : Color.primary.opacity(0.08))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Toggle Real-Time FFT Spectrum Analyzer")
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 10)
                    Spacer()
                }

                // Draggable band control handles placed directly on the EQ shape
                ForEach(Array(profile.bands.enumerated()), id: \.element.id) { idx, band in
                    let pt = point(freq: band.frequency, db: band.type.usesGain ? band.gain : 0, in: plotRect)
                    let isSel = selectedBandID == band.id

                    ZStack {
                        Circle()
                            .fill(
                                band.enabled
                                    ? (isSel ? YTMTheme.red : (colorScheme == .dark ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.14)))
                                    : Color.gray.opacity(0.45)
                            )
                            .frame(width: isSel ? 20 : 16, height: isSel ? 20 : 16)
                            .overlay(
                                Circle()
                                    .stroke(isSel ? Color.white : Color.clear, lineWidth: 1.5)
                            )
                            .shadow(color: .black.opacity(0.28), radius: 3, x: 0, y: 1)

                        Text("\(idx + 1)")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(isSel ? .white : (colorScheme == .dark ? .black : .white))
                    }
                    .position(pt)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                selectedBandID = band.id
                                let newFreq = freq(forX: value.location.x, in: plotRect)
                                let newDB = db(forY: value.location.y, in: plotRect)
                                if profile.bands.indices.contains(idx) {
                                    profile.bands[idx].frequency = min(max(round(newFreq), 20), 20_000)
                                    if profile.bands[idx].type.usesGain {
                                        profile.bands[idx].gain = min(max(round(newDB * 10) / 10, -15), 15)
                                    }
                                    onBandEdited()
                                }
                            }
                    )
                }
            }
        }
    }

    private func x(forFreq f: Double, in rect: CGRect) -> CGFloat {
        let t = (log10(max(BiquadFrequencyTable.minFreq, min(BiquadFrequencyTable.maxFreq, f))) - BiquadFrequencyTable.minLog) / BiquadFrequencyTable.logSpan
        return rect.minX + CGFloat(t) * rect.width
    }

    private func freq(forX xPos: CGFloat, in rect: CGRect) -> Double {
        let t = Double(min(max((xPos - rect.minX) / rect.width, 0), 1))
        return pow(10.0, BiquadFrequencyTable.minLog + t * BiquadFrequencyTable.logSpan)
    }

    private func y(forDB dbVal: Double, in rect: CGRect) -> CGFloat {
        let clamped = max(-maxDB, min(maxDB, dbVal))
        let norm = (maxDB - clamped) / (2.0 * maxDB)
        return rect.minY + CGFloat(norm) * rect.height
    }

    private func db(forY yPos: CGFloat, in rect: CGRect) -> Double {
        let norm = Double(min(max((yPos - rect.minY) / rect.height, 0), 1))
        return maxDB - norm * (2.0 * maxDB)
    }

    private func point(freq f: Double, db d: Double, in rect: CGRect) -> CGPoint {
        CGPoint(x: x(forFreq: f, in: rect), y: y(forDB: d, in: rect))
    }

    private func drawGrid(in context: GraphicsContext, rect: CGRect) {
        let gridColor: Color = colorScheme == .dark ? .white : .black
        for (f, label) in gridFreqs {
            let xPos = x(forFreq: f, in: rect)
            var p = Path()
            p.move(to: CGPoint(x: xPos, y: rect.minY))
            p.addLine(to: CGPoint(x: xPos, y: rect.maxY))
            context.stroke(p, with: .color(gridColor.opacity(0.06)), lineWidth: 1)

            let text = Text(label).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(gridColor.opacity(0.45))
            context.draw(text, at: CGPoint(x: xPos, y: rect.maxY + 10))
        }

        for d in gridDBs {
            let yPos = y(forDB: d, in: rect)
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: yPos))
            p.addLine(to: CGPoint(x: rect.maxX, y: yPos))
            let opacity = (d == 0) ? 0.22 : 0.06
            context.stroke(p, with: .color(gridColor.opacity(opacity)), lineWidth: 1)

            let label = d == 0 ? "0" : String(format: "%+.0f", d)
            let text = Text(label).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(gridColor.opacity(0.45))
            context.draw(text, at: CGPoint(x: 16, y: yPos))
        }
    }

    private func drawGhostSlotCurve(in context: GraphicsContext, rect: CGRect) {
        let bandCoeffs = otherSlotProfile.precomputedCoefficients(sampleRate: 48_000)
        guard !bandCoeffs.isEmpty else { return }

        var ghostPath = Path()
        for (i, sample) in BiquadFrequencyTable.standard180.enumerated() {
            var mag = 0.0
            for c in bandCoeffs {
                mag += c.magnitudeDB(cos1: sample.cos1, sin1: sample.sin1, cos2: sample.cos2, sin2: sample.sin2)
            }
            let pt = CGPoint(x: rect.minX + CGFloat(sample.t) * rect.width, y: y(forDB: mag, in: rect))
            if i == 0 { ghostPath.move(to: pt) } else { ghostPath.addLine(to: pt) }
        }
        let ghostColor = colorScheme == .dark ? Color.cyan.opacity(0.65) : Color.teal.opacity(0.70)
        context.stroke(ghostPath, with: .color(ghostColor), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
    }

    private func drawSelectedBandCurve(in context: GraphicsContext, rect: CGRect) {
        guard let selID = selectedBandID,
              let band = profile.bands.first(where: { $0.id == selID }),
              band.enabled else { return }

        let coeffs = band.coefficients(sampleRate: 48_000)
        var path = Path()
        for (i, sample) in BiquadFrequencyTable.standard140.enumerated() {
            let mag = coeffs.magnitudeDB(cos1: sample.cos1, sin1: sample.sin1, cos2: sample.cos2, sin2: sample.sin2)
            let pt = CGPoint(x: rect.minX + CGFloat(sample.t) * rect.width, y: y(forDB: mag, in: rect))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        context.stroke(path, with: .color(YTMTheme.redSoft.opacity(0.5)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
    }

    private func drawEQCurves(in context: GraphicsContext, rect: CGRect) {
        let zeroY = y(forDB: 0, in: rect)

        // Precompute biquad coefficients ONCE per band; reuse shared static trig table (zero trig calls per frame)
        let bandCoeffs = profile.precomputedCoefficients(sampleRate: 48_000)

        var eqLine = Path()
        var eqFill = Path()
        var totalLine = Path()
        let showPreampCurve = abs(profile.preamp) >= 0.1

        for (i, sample) in BiquadFrequencyTable.standard180.enumerated() {
            var eqMag = 0.0
            for c in bandCoeffs {
                eqMag += c.magnitudeDB(cos1: sample.cos1, sin1: sample.sin1, cos2: sample.cos2, sin2: sample.sin2)
            }

            let xPos = rect.minX + CGFloat(sample.t) * rect.width
            let pt = CGPoint(x: xPos, y: y(forDB: eqMag, in: rect))
            if i == 0 {
                eqLine.move(to: pt)
                eqFill.move(to: CGPoint(x: pt.x, y: zeroY))
                eqFill.addLine(to: pt)
            } else {
                eqLine.addLine(to: pt)
                eqFill.addLine(to: pt)
            }

            if showPreampCurve {
                let totPt = CGPoint(x: xPos, y: y(forDB: eqMag + profile.preamp, in: rect))
                if i == 0 { totalLine.move(to: totPt) } else { totalLine.addLine(to: totPt) }
            }
        }
        eqFill.addLine(to: CGPoint(x: rect.maxX, y: zeroY))
        eqFill.closeSubpath()

        let accent = isEnabled ? YTMTheme.red : Color.gray
        context.fill(eqFill, with: .color(accent.opacity(isEnabled ? 0.14 : 0.06)))
        if showPreampCurve {
            context.stroke(totalLine, with: .color(accent.opacity(0.32)), style: StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
        }
        context.stroke(eqLine, with: .color(accent), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
    }
}

// MARK: - DSP Audio Scope & Custom macOS App Picker Popover

private struct DSPAudioScopePopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: AppSettings
    let dspService: NativeAudioDSPService

    @State private var apps: [DiscoverableAudioApp] = []
    @State private var searchText: String = ""

    private var isSystemWide: Bool { settings.dspAudioScope == .systemWide }

    private var filteredApps: [DiscoverableAudioApp] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.bundleID.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: settings.dspAudioScope.iconName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(YTMTheme.red)
                Text("DSP Audio Routing")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                YTMPillIconButton(icon: "arrow.clockwise", size: 22, help: "Refresh Running Apps") {
                    reloadApps()
                }
            }

            YTMSegmentedPill(
                items: DSPAudioScope.allCases.map {
                    YTMSegmentedItem(id: $0, label: $0.displayName, icon: $0.iconName)
                },
                selection: $settings.dspAudioScope,
                height: 28
            )

            Text(settings.dspAudioScope.subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

            if !isSystemWide {
                // Built-in 3-App Hub badge strip
                HStack(spacing: 6) {
                    Text("BUILT-IN:")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                    ForEach(["YT Music", "Spotify", "Apple Music"], id: \.self) { label in
                        Text(label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(YTMTheme.red)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(YTMTheme.red.opacity(0.11))
                            .clipShape(Capsule())
                    }
                    Spacer(minLength: 0)
                }
            }

            // Search filter
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField(isSystemWide ? "Filter apps to exclude…" : "Filter apps to add…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.065))
            .clipShape(Capsule())

            Text(isSystemWide ? "EXCLUDE APPS (BYPASS PEQ / SPATIAL)" : "ADD OTHER MAC APPS TO 64-BIT DSP")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)

            ScrollView {
                LazyVStack(spacing: 4) {
                    if filteredApps.isEmpty {
                        Text("No matching apps found")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                    } else {
                        ForEach(filteredApps) { app in
                            appRow(app)
                        }
                    }
                }
            }
            .frame(maxHeight: 250)

            Divider().opacity(0.45)

            HStack(spacing: 8) {
                YTMPillButton(title: "Choose App…", icon: "plus.app", isAccent: !isSystemWide, height: 24) {
                    chooseAppFromFinder()
                }

                Spacer()

                if isSystemWide && !settings.excludedSystemAudioApps.isEmpty {
                    Button("Clear Exclusions") {
                        settings.excludedSystemAudioApps.removeAll()
                        reloadApps()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                } else if !isSystemWide && !settings.customAudioApps.isEmpty {
                    Button("Clear Custom") {
                        settings.customAudioApps.removeAll()
                        reloadApps()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        .background(YTMTheme.canvas(colorScheme))
        .tint(YTMTheme.red)
        .onAppear { reloadApps() }
        .onChange(of: settings.dspAudioScope) { _, _ in reloadApps() }
    }

    private func appRow(_ app: DiscoverableAudioApp) -> some View {
        let isChecked = isSystemWide
            ? settings.isExcludedSystemApp(app.bundleID)
            : settings.isCustomAudioApp(app.bundleID)

        return Button {
            if isSystemWide {
                settings.toggleExcludedSystemApp(bundleID: app.bundleID, name: app.name)
            } else {
                settings.toggleCustomAudioApp(bundleID: app.bundleID, name: app.name)
            }
        } label: {
            HStack(spacing: 9) {
                appIcon(for: app)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 11.5, weight: isChecked ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if app.isPlayingAudio {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(YTMTheme.green)
                                    .frame(width: 5.5, height: 5.5)
                                Text("Audio")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(YTMTheme.green)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(YTMTheme.green.opacity(0.12))
                            .clipShape(Capsule())
                        }
                    }
                    Text(app.bundleID)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                ZStack {
                    Circle()
                        .fill(isChecked ? (isSystemWide ? Color.orange : YTMTheme.red) : Color.primary.opacity(0.10))
                        .frame(width: 18, height: 18)
                    if isChecked {
                        Image(systemName: isSystemWide ? "minus" : "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isChecked
                    ? (isSystemWide ? Color.orange.opacity(0.10) : YTMTheme.red.opacity(0.09))
                    : Color.primary.opacity(0.035)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func appIcon(for app: DiscoverableAudioApp) -> some View {
        if let url = app.appURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "app.fill")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
    }

    private func reloadApps() {
        apps = dspService.discoverAvailableAudioApps(includeCoreMusicApps: isSystemWide)
    }

    private func chooseAppFromFinder() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = isSystemWide ? "Exclude App" : "Add App"
        panel.message = isSystemWide
            ? "Choose a macOS app to bypass 64-bit DSP in All Mac Audio mode."
            : "Choose a macOS app (e.g. Chrome, Safari, TIDAL, VLC, IINA) to route through 64-bit PEQ & Spatial Audio."
        if panel.runModal() == .OK, let url = panel.url,
           let bundle = Bundle(url: url),
           let bid = bundle.bundleIdentifier,
           bid != Bundle.main.bundleIdentifier {
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            if isSystemWide {
                if !settings.isExcludedSystemApp(bid) {
                    settings.toggleExcludedSystemApp(bundleID: bid, name: name)
                }
            } else {
                if !settings.isCustomAudioApp(bid) {
                    settings.toggleCustomAudioApp(bundleID: bid, name: name)
                }
            }
            reloadApps()
        }
    }
}
