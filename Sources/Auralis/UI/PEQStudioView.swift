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
    @State private var showRenameSheet: Bool = false
    @State private var showCloudSheet: Bool = false
    @State private var showABXSheet: Bool = false
    @State private var showTestToneSheet: Bool = false
    @State private var showFIRSheet: Bool = false
    @State private var showMatcherSheet: Bool = false
    @State private var showMSEBSheet: Bool = false
    @State private var showScopeSheet: Bool = false
    @State private var showShareSheet: Bool = false
    @State private var showSnapshotPopover: Bool = false
    @State private var snapshotLabelText: String = ""
    @State private var showProfilePicker: Bool = false
    @State private var showDeviceBindingsPopover: Bool = false
    @State private var showSpatialTuningPopover: Bool = false
    @State private var showAudioScopePopover: Bool = false
    @State private var profileSearchQuery: String = ""
    @State private var importText: String = ""
    @State private var importName: String = "AutoEQ Profile"
    @State private var newProfileName: String = ""
    @State private var renameProfileText: String = ""
    @State private var statusBanner: String? = nil
    @State private var isDropTargeted: Bool = false
    @State private var bindingsTab: Int = 0 // 0 = Devices, 1 = Per-App
    @State private var discoveredExternalApps: [DiscoverableAudioApp] = []
    @State private var showPreampEditor: Bool = false
    @State private var preampInputText: String = ""

    private var showBluetoothHeadTrackingInfo: Bool {
        guard case .active = dspService.status else { return false }
        return dspService.isBluetoothOutputActive
    }

    private var isDark: Bool { colorScheme == .dark }

    private var canvasBackground: Color { YTMTheme.canvas(colorScheme) }
    private var cardBackground: Color { YTMTheme.card(colorScheme) }
    private var cardBorder: Color { YTMTheme.cardBorder(colorScheme) }

    var body: some View {
        VStack(spacing: 10) {
            headerBar
            engineAndDeviceBar

            if showBluetoothHeadTrackingInfo {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.blue)
                    Text("Bluetooth output: If using AirPods Spatialize Stereo, set it to Fixed or Off in Control Center to avoid brief crackle at song start.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.blue.opacity(isDark ? 0.12 : 0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.blue.opacity(0.24), lineWidth: 1)
                )
                .padding(.horizontal, 14)
            }

            if settings.peqStudioMode == .simple {
                SimpleEQView(
                    peqStore: peqStore,
                    settings: settings,
                    dspService: dspService,
                    onFlashStatus: { flashStatus($0) },
                    onSwitchToPro: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            settings.peqStudioMode = .pro
                        }
                    }
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            } else {
                // Interactive Frequency Response Graph Card + Isolated Real-Time FFT + A/B Ghost Curve
                PEQFrequencyGraphView(
                    profile: $peqStore.activeProfile,
                    otherSlotProfile: peqStore.profile(for: peqStore.activeSlot.other),
                    otherSlotLabel: peqStore.activeSlot.other.rawValue,
                    isEnabled: peqStore.isEnabled,
                    soloBandID: peqStore.soloBandID,
                    sampleRate: dspService.liveSampleRate,
                    selectedBandID: $selectedBandID,
                    meter: dspService.meter,
                    showSpectrum: $settings.showSpectrumAnalyzer,
                    showPreEQSpectrum: $settings.showPreEQSpectrum,
                    showPeakHold: $settings.showSpectrumPeakHold,
                    showGhostCurve: $settings.showABGhostCurve,
                    showTargetCurve: $settings.showTargetCurve,
                    showPhaseCurve: $settings.showPhaseResponse,
                    onAddBand: { freq, db in
                        guard peqStore.activeProfile.bands.count < 20 else { return }
                        peqStore.addBand(type: .peaking, frequency: freq, gain: db, q: 1.0)
                        selectedBandID = peqStore.activeProfile.bands.last?.id
                        flashStatus(String(format: "Added band %.0f Hz (%+.1f dB)", freq, db))
                    },
                    onBeginEdit: { peqStore.recordUndoCheckpoint() },
                    onBandEdited: { peqStore.notifyBandChanged() }
                )
                .frame(height: 230)
                .padding(.horizontal, 14)

                // Parametric Bands Card
                bandsEditorSection
                    .padding(.horizontal, 14)

                // Bottom DSP Deck
                bottomDSPStrip
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .padding(.top, 12)
        .frame(minWidth: 900, minHeight: 720)
        .background(canvasBackground)
        .tint(YTMTheme.red)
        // Keyboard Undo / Redo (⌘Z / ⇧⌘Z)
        .background(
            Group {
                Button("") {
                    if peqStore.undo() { flashStatus("Undo") }
                }
                .keyboardShortcut("z", modifiers: .command)
                .hidden()

                Button("") {
                    if peqStore.redo() { flashStatus("Redo") }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .hidden()
            }
        )
        // Drag & Drop EqualizerAPO .txt files directly onto PEQ Studio
        .onDrop(of: [.fileURL, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(YTMTheme.red, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(YTMTheme.red.opacity(0.08))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(YTMTheme.red)
                            Text("Drop EqualizerAPO / AutoEQ .txt to Import")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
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
        .sheet(isPresented: $showRenameSheet) { renameProfileSheet }
        .sheet(isPresented: $showCloudSheet) {
            AutoEQBrowserView(
                cloudService: autoEQCloud,
                peqStore: peqStore,
                dspService: dspService,
                sampleRate: dspService.liveSampleRate,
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
                dspService: dspService,
                onClose: { showABXSheet = false }
            )
        }
        .sheet(isPresented: $showTestToneSheet) {
            TestToneSheetView(
                generator: testToneGenerator,
                peqStore: peqStore,
                onClose: { showTestToneSheet = false }
            )
        }
        .sheet(isPresented: $showFIRSheet) {
            FIRConvolutionSheetView(
                settings: settings,
                peqStore: peqStore,
                dspService: dspService,
                onClose: { showFIRSheet = false }
            )
        }
        .sheet(isPresented: $showMatcherSheet) {
            AutoEQMatcherSheetView(
                peqStore: peqStore,
                sampleRate: dspService.liveSampleRate,
                onClose: { showMatcherSheet = false },
                onApplied: { msg in
                    showMatcherSheet = false
                    flashStatus(msg)
                }
            )
        }
        .sheet(isPresented: $showMSEBSheet) {
            MSEBSheetView(
                settings: settings,
                onClose: { showMSEBSheet = false }
            )
        }
        .sheet(isPresented: $showScopeSheet) {
            ProVisualizerSheetView(
                settings: settings,
                dspService: dspService,
                meter: dspService.meter,
                onClose: { showScopeSheet = false }
            )
        }
        .sheet(isPresented: $showShareSheet) {
            PEQShareSheetView(
                peqStore: peqStore,
                onClose: { showShareSheet = false },
                onImported: { msg in
                    showShareSheet = false
                    flashStatus(msg)
                }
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
                    Text(peqStore.isEnabled ? (settings.peqStudioMode == .simple ? "EQ ON" : "PEQ ON") : (settings.peqStudioMode == .simple ? "EQ OFF" : "PEQ OFF"))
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

            // Simple / Pro Mode Switcher
            HStack(spacing: 2) {
                ForEach(PEQStudioMode.allCases) { mode in
                    let isSel = settings.peqStudioMode == mode
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            settings.peqStudioMode = mode
                        }
                    } label: {
                        Text(mode.displayName)
                            .font(.system(size: 11, weight: isSel ? .bold : .medium))
                            .foregroundStyle(isSel ? .white : .primary.opacity(0.75))
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(isSel ? YTMTheme.red : Color.clear)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(mode == .simple ? "Simple 10-band EQ & 1-click presets" : "Full 20-band Parametric EQ Studio")
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.07))
            .clipShape(Capsule())

            if settings.peqStudioMode == .simple {
                // Undo / Redo stay handy in Simple mode too
                HStack(spacing: 2) {
                    YTMPillIconButton(icon: "arrow.uturn.backward", size: 26, help: "Undo (⌘Z)") {
                        if peqStore.undo() { flashStatus("Undo") }
                    }
                    .disabled(!peqStore.canUndo)
                    .opacity(peqStore.canUndo ? 1.0 : 0.35)

                    YTMPillIconButton(icon: "arrow.uturn.forward", size: 26, help: "Redo (⇧⌘Z)") {
                        if peqStore.redo() { flashStatus("Redo") }
                    }
                    .disabled(!peqStore.canRedo)
                    .opacity(peqStore.canRedo ? 1.0 : 0.35)
                }

                Spacer(minLength: 4)

                YTMPillButton(title: "Save…", icon: "square.and.arrow.down") {
                    newProfileName = peqStore.activeProfile.isBuiltIn ? "\(peqStore.activeProfile.name) Custom" : peqStore.activeProfile.name
                    showSaveSheet = true
                }

                YTMPillButton(title: "Headphone EQ", icon: "cloud.fill", isAccent: true) {
                    showCloudSheet = true
                }
            } else {
            // A/B/C Instant Compare Switcher (zero-glitch slot toggle, full-capsule hit area)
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
                            .frame(width: 24, height: 24)
                            .background(isSel ? YTMTheme.red : Color.clear)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Slot \(slot.rawValue): \(peqStore.profile(for: slot).name)")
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

            // Equal-Loudness A/B Matching Toggle
            Button {
                settings.abEqualLoudnessMatch.toggle()
                flashStatus(settings.abEqualLoudnessMatch ? "Equal-Loudness A/B Match ON" : "Equal-Loudness Match OFF")
            } label: {
                Text("EQ-L")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(settings.abEqualLoudnessMatch ? .white : .secondary)
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                    .background(settings.abEqualLoudnessMatch ? YTMTheme.red.opacity(0.85) : Color.primary.opacity(0.07))
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Equal-Loudness Match: compensate perceived volume when switching Slot A ↔ B")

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
                    if peqStore.isActiveProfileModified {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .help("Built-in preset has unsaved edits")
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .frame(maxWidth: 215)
                .background(cardBackground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(cardBorder, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showProfilePicker, arrowEdge: .bottom) {
                searchableProfilePickerPopover
            }

            // Undo / Redo buttons
            HStack(spacing: 2) {
                YTMPillIconButton(icon: "arrow.uturn.backward", size: 26, help: "Undo (⌘Z)") {
                    if peqStore.undo() { flashStatus("Undo") }
                }
                .disabled(!peqStore.canUndo)
                .opacity(peqStore.canUndo ? 1.0 : 0.35)

                YTMPillIconButton(icon: "arrow.uturn.forward", size: 26, help: "Redo (⇧⌘Z)") {
                    if peqStore.redo() { flashStatus("Redo") }
                }
                .disabled(!peqStore.canRedo)
                .opacity(peqStore.canRedo ? 1.0 : 0.35)
            }

            // Compact Profile Actions Menu (Save, Duplicate, Rename, Export .txt, Copy, Revert, Delete)
            Menu {
                Button {
                    newProfileName = peqStore.activeProfile.isBuiltIn ? "\(peqStore.activeProfile.name) Copy" : peqStore.activeProfile.name
                    showSaveSheet = true
                } label: {
                    Label("Save As New Profile…", systemImage: "square.and.arrow.down")
                }

                Button {
                    let dup = peqStore.duplicateActiveProfile()
                    flashStatus("Duplicated → \(dup.name)")
                } label: {
                    Label("Duplicate Profile", systemImage: "plus.square.on.square")
                }

                if !peqStore.activeProfile.isBuiltIn {
                    Button {
                        renameProfileText = peqStore.activeProfile.name
                        showRenameSheet = true
                    } label: {
                        Label("Rename Profile…", systemImage: "pencil")
                    }
                }

                if peqStore.isActiveProfileModified {
                    Button {
                        peqStore.restoreBuiltInPreset()
                        flashStatus("Restored built-in preset")
                    } label: {
                        Label("Revert Built-in Changes", systemImage: "arrow.counterclockwise")
                    }
                }

                Divider()

                Button {
                    let txt = peqStore.activeProfile.exportEqualizerAPO()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(txt, forType: .string)
                    flashStatus("Copied EqualizerAPO")
                } label: {
                    Label("Copy EqualizerAPO TXT", systemImage: "doc.on.clipboard")
                }

                Button {
                    exportProfileToFile()
                } label: {
                    Label("Export Profile to .txt…", systemImage: "square.and.arrow.up")
                }

                if !peqStore.activeProfile.isBuiltIn {
                    Divider()
                    Button(role: .destructive) {
                        let affected = peqStore.deleteCustomProfile(id: peqStore.activeProfile.id)
                        if affected.isEmpty {
                            flashStatus("Deleted profile")
                        } else {
                            flashStatus("Deleted (unbound: \(affected.joined(separator: ", ")))")
                        }
                    } label: {
                        Label("Delete Profile", systemImage: "trash")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11.5, weight: .bold))
                }
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.07))
                .clipShape(Circle())
                .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("Profile Actions (Save, Duplicate, Rename, Export .txt, Delete)")

            Spacer(minLength: 4)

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

            YTMPillButton(title: "Flat", icon: nil) {
                peqStore.resetToFlat()
                flashStatus("Reset to 0 dB")
            }
            } // end Pro header controls

            YTMPillIconButton(icon: "questionmark.circle", size: 26, help: "PEQ Studio & Audio Guide (EN / TH)") {
                PEQGuideWindowController.shared.showAndFocus()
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

                Button {
                    showDeviceBindingsPopover.toggle()
                } label: {
                    let totalBindings = peqStore.deviceBindings.count + peqStore.appBindings.count
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet")
                        Text(totalBindings > 0 ? "\(totalBindings)" : "Bindings")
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
                .help("Manage per-device and per-app auto-switch PEQ profiles")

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
                scrollStep: 0.05,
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
        scrollStep: Double? = nil,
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
            YTMSlimSlider(value: value, range: range, bipolarCenter: bipolarCenter, scrollStep: scrollStep)
        }
    }

    private var deviceBindingsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            YTMSegmentedPill(
                items: [
                    YTMSegmentedItem(id: 0, label: "Devices (\(peqStore.deviceBindings.count))", icon: "headphones"),
                    YTMSegmentedItem(id: 1, label: "Per-App (\(peqStore.appBindings.count))", icon: "app.badge")
                ],
                selection: $bindingsTab,
                height: 26
            )

            if bindingsTab == 0 {
                if peqStore.deviceBindings.isEmpty {
                    Text("Click Bind on the device bar to link an output device to a PEQ profile automatically.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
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
            } else {
                Text("Automatically switch PEQ profile when switching music source:")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                ForEach(MusicSource.allCases) { source in
                    let binding = peqStore.appBinding(for: source)
                    HStack(spacing: 8) {
                        Image(systemName: source.iconName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(YTMTheme.red)
                            .frame(width: 18)
                        Text(source.displayName)
                            .font(.system(size: 11.5, weight: .semibold))
                        Spacer()
                        Menu {
                            Button("No Override (Keep Current)") {
                                peqStore.unbindSource(source)
                            }
                            Button("Bypass (PEQ OFF)") {
                                peqStore.bindProfile(nil, toSource: source)
                            }
                            Divider()
                            ForEach(peqStore.allProfiles) { p in
                                Button(p.name) {
                                    peqStore.bindProfile(p.id, toSource: source)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(binding.map { peqStore.profileName(for: $0.profileID, fallbackName: $0.profileName) } ?? "Keep Current")
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(binding != nil ? YTMTheme.red.opacity(0.12) : Color.primary.opacity(0.07))
                            .clipShape(Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                    }
                }

                Divider().opacity(0.45)

                HStack {
                    Text("EXTERNAL MAC APPS")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        if discoveredExternalApps.isEmpty {
                            Text("No external apps running")
                        } else {
                            ForEach(discoveredExternalApps) { app in
                                Button(app.name) {
                                    peqStore.bindProfile(peqStore.activeProfile.id, toExternalBundleID: app.bundleID, appName: app.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                            Text("Add App")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(YTMTheme.red.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                }

                if peqStore.externalAppBindings.isEmpty {
                    Text("Bind Chrome, VLC, TIDAL, etc. to auto-switch EQ when playing audio.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(peqStore.externalAppBindings) { ext in
                        HStack(spacing: 6) {
                            Text(ext.appName)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                            Menu {
                                Button("Bypass (PEQ OFF)") {
                                    peqStore.bindProfile(nil, toExternalBundleID: ext.sourceID, appName: ext.appName)
                                }
                                Divider()
                                ForEach(peqStore.allProfiles) { p in
                                    Button(p.name) {
                                        peqStore.bindProfile(p.id, toExternalBundleID: ext.sourceID, appName: ext.appName)
                                    }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(peqStore.profileName(for: ext.profileID, fallbackName: ext.profileName))
                                        .lineLimit(1)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5))
                                }
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(YTMTheme.red.opacity(0.12))
                                .clipShape(Capsule())
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)

                            Button {
                                peqStore.unbindAppID(ext.sourceID)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear {
            if bindingsTab == 1 {
                discoveredExternalApps = dspService.discoverAvailableAudioApps(includeCoreMusicApps: false)
            }
        }
        .onChange(of: bindingsTab) { _, newTab in
            if newTab == 1 {
                discoveredExternalApps = dspService.discoverAvailableAudioApps(includeCoreMusicApps: false)
            }
        }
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

                if peqStore.soloBandID != nil {
                    YTMPillButton(title: "Clear Solo", icon: "headphones.circle.fill", isAccent: true, height: 24) {
                        peqStore.clearSolo()
                    }
                }

                YTMPillButton(title: "ABX Test", icon: "ear.and.waveform", height: 24) {
                    showABXSheet = true
                }

                YTMPillButton(title: "Test Tone", icon: "waveform.path", isAccent: testToneGenerator.isPlaying, height: 24) {
                    showTestToneSheet = true
                }

                YTMPillButton(
                    title: "FIR",
                    icon: "waveform.path.badge.plus",
                    isAccent: settings.firConvolutionEnabled && dspService.firMetadata != nil,
                    height: 24
                ) {
                    showFIRSheet = true
                }
                .help("Linear-Phase FIR / Impulse Response (.wav) Convolution")

                YTMPillButton(title: "Match", icon: "wand.and.rays", height: 24) {
                    showMatcherSheet = true
                }
                .help("Auto-EQ Curve Matcher (fit peaking filters from FR measurement CSV/TXT)")

                YTMPillButton(
                    title: "MSEB",
                    icon: "slider.vertical.3",
                    isAccent: settings.msebEnabled && !settings.msebSettings.isNeutral,
                    height: 24
                ) {
                    showMSEBSheet = true
                }
                .help("HiBy-style MSEB (MageSound Eight-Ball) perceptual sound character tuner")

                YTMPillButton(title: "Scope", icon: "scope", height: 24) {
                    showScopeSheet = true
                }
                .help("Vectorscope (Goniometer), Waterfall Spectrogram & Safe L/R Balance Test")

                YTMPillIconButton(icon: "qrcode", size: 24, help: "Share / Import EQ Profile (QR & auralis://eq link)") {
                    showShareSheet = true
                }

                YTMPillIconButton(icon: "clock.arrow.circlepath", size: 24, help: "PEQ Snapshot History (1-click rollback)") {
                    snapshotLabelText = peqStore.activeProfile.name
                    showSnapshotPopover.toggle()
                }
                .popover(isPresented: $showSnapshotPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("PEQ Snapshot History")
                            .font(.system(size: 12.5, weight: .bold))
                        HStack(spacing: 6) {
                            TextField("Snapshot label", text: $snapshotLabelText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 190)
                            YTMPillButton(title: "Save", icon: "plus", isAccent: true, height: 24) {
                                peqStore.saveSnapshot(label: snapshotLabelText)
                                flashStatus("Saved PEQ snapshot")
                                snapshotLabelText = peqStore.activeProfile.name
                            }
                        }
                        if peqStore.snapshots.isEmpty {
                            Text("No snapshots yet. Auralis also saves one automatically before backup restores.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        } else {
                            ScrollView {
                                VStack(spacing: 5) {
                                    ForEach(peqStore.snapshots) { snap in
                                        HStack(spacing: 6) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(snap.label)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .lineLimit(1)
                                                Text(snap.createdAt, style: .relative)
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Button("Restore") {
                                                peqStore.restoreSnapshot(snap)
                                                showSnapshotPopover = false
                                                flashStatus("Restored: \(snap.label)")
                                            }
                                            .buttonStyle(.plain)
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(YTMTheme.red)
                                            Button {
                                                peqStore.deleteSnapshot(id: snap.id)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color.primary.opacity(0.05))
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                }
                            }
                            .frame(maxHeight: 200)
                        }
                    }
                    .padding(12)
                    .frame(width: 290)
                }

                YTMPillButton(title: "Auto-Preamp", icon: "wand.and.stars", height: 24) {
                    peqStore.applyAutoPreamp(sampleRate: dspService.liveSampleRate)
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
                Text("S").frame(width: 20)
                Text("#").frame(width: 16)
                Text("Ch").frame(width: 32)
                Text("Type").frame(width: 108, alignment: .leading)
                Text("Frequency").frame(maxWidth: .infinity, alignment: .leading)
                Text("Gain").frame(maxWidth: .infinity, alignment: .leading)
                Text("Q Factor").frame(width: 148, alignment: .leading)
                Text("D").frame(width: 22)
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
                            isSoloed: peqStore.soloBandID == band.id,
                            onSelect: { selectedBandID = band.id },
                            onBeginEdit: { peqStore.recordUndoCheckpoint() },
                            onToggleSolo: { peqStore.toggleSolo(bandID: band.id) },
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
            HStack(spacing: 10) {
                // Preamp (click value to type exact dB, double-click to reset to 0) + cached headroom warning
                let overshoot = peqStore.isEnabled ? peqStore.headroomOvershootDB(sampleRate: dspService.liveSampleRate) : 0
                HStack(spacing: 8) {
                    Text("Preamp")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()

                    YTMSlimSlider(
                        value: Binding(
                            get: { peqStore.activeProfile.preamp },
                            set: {
                                peqStore.activeProfile.preamp = round($0 * 10) / 10
                                peqStore.notifyBandChanged()
                            }
                        ),
                        range: -15...15,
                        bipolarCenter: 0,
                        onEditStart: { peqStore.recordUndoCheckpoint() }
                    )
                    .frame(minWidth: 96, idealWidth: 136, maxWidth: 146)

                    Button {
                        preampInputText = String(format: "%.1f", peqStore.activeProfile.preamp)
                        showPreampEditor = true
                    } label: {
                        Text(String(format: "%+.1f dB", peqStore.activeProfile.preamp))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .foregroundStyle(overshoot > 0.25 ? Color.orange : .primary)
                            .padding(.horizontal, 7)
                            .frame(minWidth: 66, alignment: .trailing)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .popover(isPresented: $showPreampEditor, arrowEdge: .top) {
                        numericEditPopover(title: "Preamp (dB)", text: $preampInputText, unit: "dB") { val in
                            peqStore.recordUndoCheckpoint(force: true)
                            peqStore.activeProfile.preamp = min(max(round(val * 10) / 10, -15), 15)
                            peqStore.notifyBandChanged()
                            showPreampEditor = false
                        }
                    }
                    .help("Click to type exact Preamp dB")

                    if overshoot > 0.25 {
                        Button {
                            peqStore.applyAutoPreamp(sampleRate: dspService.liveSampleRate)
                            flashStatus(String(format: "Auto-Preamp: %.1f dB", peqStore.activeProfile.preamp))
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9))
                                Text(String(format: "+%.1f dB peak", overshoot))
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .frame(height: 21)
                            .background(Color.orange.opacity(0.14))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Peak exceeds 0 dB — click to apply recommended Auto-Preamp")
                    }
                }

                Spacer(minLength: 6)

                YTMToggleChip(
                    title: "Loudness Normalization",
                    icon: "waveform.badge.magnifyingglass",
                    isOn: $settings.loudnessNormalizationEnabled
                )
                .fixedSize(horizontal: true, vertical: false)

                YTMToggleChip(
                    title: "Audio-Only",
                    icon: "headphones",
                    isOn: $settings.audioOnlyMode
                )
                .fixedSize(horizontal: true, vertical: false)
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

            // Row 2a: Audiophile Mastering Toolkit (Sub-Bass Mono Maker + Polarity Invert + TPDF Dither)
            HStack(spacing: 12) {
                YTMToggleChip(
                    title: "Mono Maker",
                    icon: "waveform.and.magnifyingglass",
                    isOn: $settings.monoMakerEnabled
                )

                if settings.monoMakerEnabled {
                    HStack(spacing: 6) {
                        YTMSlimSlider(
                            value: $settings.monoMakerCutoffHz,
                            range: 60...150,
                            accentColor: YTMTheme.red
                        )
                        .frame(width: 82)
                        Text("\(Int(round(settings.monoMakerCutoffHz))) Hz")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 46, alignment: .trailing)
                    }
                    .help("Sums stereo bass below cutoff into mono while keeping highs wide")
                }

                Divider().frame(height: 16)

                Button {
                    settings.polarityInvertMode = settings.polarityInvertMode.next
                } label: {
                    HStack(spacing: 4) {
                        Text(settings.polarityInvertMode == .off ? "Ø Off" : settings.polarityInvertMode.shortLabel)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(settings.polarityInvertMode == .off ? Color.primary : Color.white)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(settings.polarityInvertMode == .off ? Color.primary.opacity(0.065) : YTMTheme.red)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Cycle 180° polarity invert (Off → L+R → L → R)")

                Spacer()

                HStack(spacing: 6) {
                    Text("AA")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    YTMSegmentedPill(
                        items: AntialiasingFilterMode.allCases.map {
                            YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                        },
                        selection: $settings.aaFilterMode,
                        height: 24
                    )
                    .frame(width: 176)
                    .help(settings.aaFilterMode.description)
                }

                HStack(spacing: 6) {
                    Text("Dither")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    YTMSegmentedPill(
                        items: TPDFDitherMode.allCases.map {
                            YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                        },
                        selection: $settings.tpdfDitherMode,
                        height: 24
                    )
                    .frame(width: 156)
                    .help("Triangular PDF dither before output (reduces low-level quantization distortion)")
                }
            }

            Divider().opacity(0.4)

            // Row 2c: ISO 226 Equal-Loudness Contour + Limiter Ceiling + De-Esser + Sub-Bass Exciter
            HStack(spacing: 12) {
                YTMToggleChip(
                    title: "ISO 226",
                    icon: "ear.badge.waveform",
                    isOn: $settings.iso226Enabled
                )
                .help("ISO 226 (Fletcher-Munson) equal-loudness compensation for low-volume listening")

                if settings.iso226Enabled {
                    YTMToggleChip(
                        title: "Auto",
                        icon: "speaker.wave.2",
                        isOn: $settings.iso226VolumeLinked
                    )
                    .help("Automatically link ISO 226 contour to playback volume (quiet = fuller bass & treble, loud = flat)")

                    if settings.iso226VolumeLinked {
                        Text("\(Int(round(dspService.effectiveISO226Phon)))p")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(YTMTheme.red)
                            .frame(width: 28, alignment: .trailing)
                            .help("Live volume-linked listening contour level")
                    } else {
                        HStack(spacing: 4) {
                            YTMSlimSlider(
                                value: $settings.iso226LevelPhon,
                                range: ISO226LoudnessContour.minPhon...ISO226LoudnessContour.maxPhon,
                                accentColor: YTMTheme.red
                            )
                            .frame(width: 54)
                            Text("\(Int(round(settings.iso226LevelPhon)))p")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, alignment: .trailing)
                        }
                        .help("Listening level in phon (83p = flat reference, 45p = quiet late-night contour)")
                    }
                }

                Divider().frame(height: 16)

                HStack(spacing: 4) {
                    Text("De-Ess")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.deEsserAmount },
                            set: { settings.deEsserAmount = round($0 * 100) / 100 }
                        ),
                        range: 0.0...1.0
                    )
                    .frame(width: 52)
                    Button { settings.deEsserAmount = 0.0 } label: {
                        Text(settings.deEsserAmount < 0.01 ? "Off" : "\(Int(round(settings.deEsserAmount * 100)))%")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(settings.deEsserAmount >= 0.01 ? YTMTheme.red : .secondary)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .buttonStyle(.plain)
                    .help("Dynamic ~6.5 kHz split-band de-esser — click to turn off")
                }

                Divider().frame(height: 16)

                HStack(spacing: 4) {
                    Text("Sub Exc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.subBassExciterAmount },
                            set: { settings.subBassExciterAmount = round($0 * 100) / 100 }
                        ),
                        range: 0.0...1.0
                    )
                    .frame(width: 52)
                    Button { settings.subBassExciterAmount = 0.0 } label: {
                        Text(settings.subBassExciterAmount < 0.01 ? "Off" : "\(Int(round(settings.subBassExciterAmount * 100)))%")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(settings.subBassExciterAmount >= 0.01 ? YTMTheme.red : .secondary)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .buttonStyle(.plain)
                    .help("Psychoacoustic sub-bass harmonic exciter (<95 Hz → warm 95–260 Hz harmonics)")
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Text("Ceiling")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    YTMSegmentedPill(
                        items: LimiterCeilingMode.allCases.map {
                            YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                        },
                        selection: $settings.limiterCeilingMode,
                        height: 24
                    )
                    .frame(width: 168)
                    .help(settings.limiterCeilingMode.description)
                }
            }

            Divider().opacity(0.4)

            // Row 2d: Tilt EQ + 3-Band Stereo Imager + Transient Shaper + LUFS Target
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Text("Tilt")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    YTMSlimSlider(
                        value: Binding(
                            get: { settings.tiltEQDB },
                            set: { settings.tiltEQDB = abs($0) < 0.2 ? 0.0 : round($0 * 2) / 2 }
                        ),
                        range: -6.0...6.0,
                        bipolarCenter: 0
                    )
                    .frame(width: 64)
                    Button { settings.tiltEQDB = 0 } label: {
                        Text(String(format: "%+.1f", settings.tiltEQDB))
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(abs(settings.tiltEQDB) > 0.05 ? YTMTheme.red : .secondary)
                            .frame(width: 30, alignment: .trailing)
                    }
                    .buttonStyle(.plain)
                    .help("Single-knob spectral Tilt EQ (-6 warm ↔ +6 bright) — click to reset")
                }

                Divider().frame(height: 16)

                HStack(spacing: 5) {
                    Text("Imager")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("L").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                    YTMSlimSlider(value: $settings.imagerLowWidth, range: 0.0...2.0, bipolarCenter: 1.0).frame(width: 40)
                    Text("M").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                    YTMSlimSlider(value: $settings.imagerMidWidth, range: 0.0...2.0, bipolarCenter: 1.0).frame(width: 40)
                    Text("H").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                    YTMSlimSlider(value: $settings.imagerHighWidth, range: 0.0...2.0, bipolarCenter: 1.0).frame(width: 40)
                    Button("1×") {
                        settings.imagerLowWidth = 1.0
                        settings.imagerMidWidth = 1.0
                        settings.imagerHighWidth = 1.0
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .help("Reset 3-band stereo imager widths to 100%")
                }

                Divider().frame(height: 16)

                HStack(spacing: 5) {
                    Text("Trans")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("A").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                    YTMSlimSlider(value: $settings.transientAttack, range: -1.0...1.0, bipolarCenter: 0).frame(width: 40)
                    Text("S").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                    YTMSlimSlider(value: $settings.transientSustain, range: -1.0...1.0, bipolarCenter: 0).frame(width: 40)
                    Button("0") {
                        settings.transientAttack = 0
                        settings.transientSustain = 0
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .help("Reset Transient Shaper Attack & Sustain")
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Text("LUFS")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    YTMSegmentedPill(
                        items: LoudnessTargetLUFS.allCases.map {
                            YTMSegmentedItem(id: $0, label: $0.label, icon: nil)
                        },
                        selection: $settings.loudnessTargetLUFS,
                        height: 22
                    )
                    .frame(width: 152)
                    .help(settings.loudnessTargetLUFS.description)
                }
            }

            Divider().opacity(0.4)

            // Row 2e: Manual Listening Room & Ergonomics Condition (Zero-Telemetry)
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: settings.roomCondition.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(settings.roomCondition == .neutral ? .secondary : YTMTheme.red)
                    Text("Room")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                YTMSegmentedPill(
                    items: RoomCondition.allCases.map {
                        YTMSegmentedItem(id: $0, label: $0.shortLabel, icon: nil)
                    },
                    selection: $settings.roomCondition,
                    height: 23
                )
                .frame(width: 310)
                .help(settings.roomCondition.summary)

                Text(settings.roomCondition.summary)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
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

    private var renameProfileSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename PEQ Profile")
                .font(.system(size: 15, weight: .semibold))

            YTMTextField(placeholder: "New profile name", text: $renameProfileText)

            HStack {
                Spacer()
                YTMPillButton(title: "Cancel", icon: nil) { showRenameSheet = false }
                YTMPillButton(title: "Rename", icon: "checkmark", isAccent: true) {
                    if peqStore.renameCustomProfile(id: peqStore.activeProfile.id, newName: renameProfileText) {
                        flashStatus("Renamed profile")
                    }
                    showRenameSheet = false
                }
                .disabled(renameProfileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 350)
        .background(canvasBackground)
        .tint(YTMTheme.red)
    }

    private func exportProfileToFile() {
        let safeName = peqStore.activeProfile.name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(safeName) ParametricEQ.txt"
        panel.title = "Export EqualizerAPO Profile"
        if panel.runModal() == .OK, let url = panel.url {
            let txt = peqStore.activeProfile.exportEqualizerAPO()
            do {
                try txt.write(to: url, atomically: true, encoding: .utf8)
                flashStatus("Exported \(url.lastPathComponent)")
            } catch {
                flashStatus("Export failed: \(error.localizedDescription)")
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url = url, url.pathExtension.lowercased() == "txt",
                          let content = try? String(contentsOf: url, encoding: .utf8) else { return }
                    let name = url.deletingPathExtension().lastPathComponent
                        .replacingOccurrences(of: " ParametricEQ", with: "", options: .caseInsensitive)
                    Task { @MainActor in
                        if peqStore.importEqualizerAPO(content, name: name) {
                            flashStatus("Imported \(name)")
                        } else {
                            flashStatus("Invalid EqualizerAPO format")
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text = text else { return }
                    Task { @MainActor in
                        if peqStore.importEqualizerAPO(text, name: "Dropped AutoEQ") {
                            flashStatus("Imported dropped EQ text")
                        }
                    }
                }
            }
        }
        return handled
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

// MARK: - Shared Numeric Direct-Input Popover

private func numericEditPopover(
    title: String,
    text: Binding<String>,
    unit: String,
    onCommit: @escaping (Double) -> Void
) -> some View {
    NumericEditPopoverView(title: title, text: text, unit: unit, onCommit: onCommit)
}

private struct NumericEditPopoverView: View {
    let title: String
    @Binding var text: String
    let unit: String
    let onCommit: (Double) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField("Value", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 96)
                    .focused($isFocused)
                    .onSubmit { commit() }
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                YTMPillButton(title: "Set", icon: nil, isAccent: true, height: 24) {
                    commit()
                }
            }
        }
        .padding(12)
        .onAppear { isFocused = true }
    }

    private func commit() {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if let val = Double(cleaned) {
            onCommit(val)
        }
    }
}

// MARK: - Styled Parametric Band Row

private struct PEQBandRowView: View {
    let index: Int
    @Binding var band: PEQBand
    let isSelected: Bool
    let isSoloed: Bool
    let onSelect: () -> Void
    let onBeginEdit: () -> Void
    let onToggleSolo: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false
    @State private var showFreqEditor = false
    @State private var showGainEditor = false
    @State private var showQEditor = false
    @State private var showDynEditor = false
    @State private var editBuffer = ""

    var body: some View {
        HStack(spacing: 8) {
            // Custom circular crimson enable toggle
            Button {
                onBeginEdit()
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

            // Solo Band Audition (S)
            Button {
                onSelect()
                onToggleSolo()
            } label: {
                Text("S")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isSoloed ? .black : .secondary)
                    .frame(width: 20, height: 20)
                    .background(isSoloed ? Color.yellow : Color.primary.opacity(0.06))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Solo Band (audition \(formatFreq(band.frequency)) band-pass)")

            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(isSelected ? YTMTheme.red : .secondary)
                .frame(width: 16)

            // Per-Channel (L+R / L / R) compact cycle pill
            Button {
                onBeginEdit()
                band.channel = band.channel.next
                onSelect()
            } label: {
                Text(band.channel.shortLabel)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(band.channel == .stereo ? Color.secondary : Color.white)
                    .frame(width: 32, height: 20)
                    .background(channelBackgroundColor)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Channel routing: \(band.channel.displayName) — click to cycle L+R / L / R")

            // Filter Type Menu pill + Slope selector for LPF/HPF
            HStack(spacing: 3) {
                Menu {
                    ForEach(PEQFilterType.allCases) { type in
                        Button {
                            onBeginEdit()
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
                    HStack(spacing: 3) {
                        Text(band.type.supportsSlope ? band.type.shortCode : band.type.displayName)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background(Color.primary.opacity(0.065))
                    .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                if band.type.supportsSlope {
                    Menu {
                        ForEach(PEQBand.validSlopes, id: \.self) { sl in
                            Button {
                                onBeginEdit()
                                band.slope = sl
                                onSelect()
                            } label: {
                                if band.slope == sl {
                                    Label("\(sl) dB/oct", systemImage: "checkmark")
                                } else {
                                    Text("\(sl) dB/oct")
                                }
                            }
                        }
                    } label: {
                        Text("\(band.slope)")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .frame(width: 26, height: 24)
                            .background(YTMTheme.red.opacity(0.16))
                            .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help("Filter slope (\(band.slope) dB/oct)")
                }
            }
            .frame(width: 108)

            // Frequency (Log slider + clickable exact numeric input)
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
                    onEditStart: { onBeginEdit(); onSelect() }
                )

                Button {
                    editBuffer = String(format: "%.0f", band.frequency)
                    showFreqEditor = true
                } label: {
                    Text(formatFreq(band.frequency))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .frame(width: 50, alignment: .trailing)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(isHovering ? 0.06 : 0.0))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showFreqEditor, arrowEdge: .bottom) {
                    numericEditPopover(title: "Frequency (20–20000 Hz)", text: $editBuffer, unit: "Hz") { val in
                        onBeginEdit()
                        band.frequency = min(max(val, 20), 20_000)
                        showFreqEditor = false
                    }
                }
                .help("Click to type exact Frequency (Hz)")
            }
            .frame(maxWidth: .infinity)

            // Gain (Center-zero bipolar slider + click to type + double-click reset)
            HStack(spacing: 6) {
                YTMSlimSlider(
                    value: Binding(
                        get: { band.gain },
                        set: { band.gain = round($0 * 10) / 10 }
                    ),
                    range: -15...15,
                    bipolarCenter: 0,
                    disabled: !band.type.usesGain,
                    onEditStart: { onBeginEdit(); onSelect() }
                )

                Button {
                    guard band.type.usesGain else { return }
                    editBuffer = String(format: "%.1f", band.gain)
                    showGainEditor = true
                } label: {
                    Text(band.type.usesGain ? String(format: "%+.1f", band.gain) : "—")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(band.type.usesGain && abs(band.gain) > 0.05 ? .primary : .secondary)
                        .frame(width: 42, alignment: .trailing)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(isHovering && band.type.usesGain ? 0.06 : 0.0))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .onTapGesture(count: 2) {
                    guard band.type.usesGain else { return }
                    onBeginEdit()
                    band.gain = 0.0
                }
                .popover(isPresented: $showGainEditor, arrowEdge: .bottom) {
                    numericEditPopover(title: "Gain (-15 to +15 dB)", text: $editBuffer, unit: "dB") { val in
                        onBeginEdit()
                        band.gain = min(max(round(val * 10) / 10, -15), 15)
                        showGainEditor = false
                    }
                }
                .help("Click to type Gain • Double-click to reset 0.0 dB")
            }
            .frame(maxWidth: .infinity)

            // Q Factor (click to type + double-click reset to 1.0)
            HStack(spacing: 6) {
                YTMSlimSlider(
                    value: Binding(
                        get: { log10(max(0.1, min(18.0, band.q))) },
                        set: { band.q = round(pow(10.0, $0) * 100) / 100 }
                    ),
                    range: log10(0.1)...log10(18.0),
                    onEditStart: { onBeginEdit(); onSelect() }
                )

                Button {
                    editBuffer = String(format: "%.2f", band.q)
                    showQEditor = true
                } label: {
                    Text(String(format: "%.2f", band.q))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .frame(width: 38, alignment: .trailing)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(isHovering ? 0.06 : 0.0))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .onTapGesture(count: 2) {
                    onBeginEdit()
                    band.q = 1.0
                }
                .popover(isPresented: $showQEditor, arrowEdge: .bottom) {
                    numericEditPopover(title: "Q Factor (0.1–18.0)", text: $editBuffer, unit: "Q") { val in
                        onBeginEdit()
                        band.q = min(max(round(val * 100) / 100, 0.1), 18.0)
                        showQEditor = false
                    }
                }
                .help("Click to type Q • Double-click to reset 1.00")
            }
            .frame(width: 148)

            // Dynamic EQ (D) popover toggle
            Button {
                guard band.type.usesGain else { return }
                showDynEditor = true
            } label: {
                Text("D")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(band.isDynamic ? .white : (band.type.usesGain ? .secondary : .secondary.opacity(0.3)))
                    .frame(width: 20, height: 20)
                    .background(band.isDynamic ? Color.teal : Color.primary.opacity(band.type.usesGain ? 0.06 : 0.02))
                    .clipShape(Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!band.type.usesGain)
            .popover(isPresented: $showDynEditor, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Dynamic EQ • Band \(index + 1)")
                            .font(.system(size: 12, weight: .bold))
                        Spacer()
                        Button("Off") {
                            onBeginEdit()
                            band.dynamicRangeDB = 0.0
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(YTMTheme.red)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Range")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%+.1f dB", band.dynamicRangeDB))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(band.isDynamic ? .teal : .secondary)
                        }
                        YTMSlimSlider(
                            value: Binding(
                                get: { band.dynamicRangeDB },
                                set: { band.dynamicRangeDB = abs($0) < 0.2 ? 0.0 : round($0 * 2) / 2 }
                            ),
                            range: -12...12,
                            bipolarCenter: 0,
                            onEditStart: onBeginEdit
                        )
                        Text("Negative = compress loud peaks • Positive = expand")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Threshold")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.0f dBFS", band.dynamicThresholdDB))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        YTMSlimSlider(
                            value: Binding(
                                get: { band.dynamicThresholdDB },
                                set: { band.dynamicThresholdDB = round($0) }
                            ),
                            range: -48...0,
                            onEditStart: onBeginEdit
                        )
                    }
                }
                .padding(12)
                .frame(width: 240)
            }
            .help(band.isDynamic ? String(format: "Dynamic EQ: %+.1f dB @ %.0f dBFS", band.dynamicRangeDB, band.dynamicThresholdDB) : "Configure Dynamic EQ for this band")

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
                .fill(isSoloed ? Color.yellow.opacity(0.10) : (isSelected ? YTMTheme.red.opacity(0.08) : (isHovering ? Color.primary.opacity(0.04) : Color.clear)))
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .leading) {
            if isSelected || isSoloed {
                Capsule()
                    .fill(isSoloed ? Color.yellow : YTMTheme.red)
                    .frame(width: 3, height: 18)
                    .offset(x: 1)
            }
        }
        .opacity(band.enabled ? 1.0 : 0.52)
        .onHover { isHovering = $0 }
        .onTapGesture { onSelect() }
    }

    private var channelBackgroundColor: Color {
        switch band.channel {
        case .left: return .blue
        case .right: return .orange
        case .mid: return .green
        case .side: return .purple
        case .stereo: return Color.primary.opacity(0.065)
        }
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

// MARK: - Isolated 22 Hz RTA Spectrum Canvas Layer (Post-EQ, Pre-EQ & Peak Hold)

private struct PEQSpectrumCanvasView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var meter: DSPMeterState
    let plotRect: CGRect
    let showPreEQ: Bool
    let showPeakHold: Bool

    var body: some View {
        Canvas { context, _ in
            // Optional Pre-EQ reference spectrum (drawn softly behind Post-EQ)
            if showPreEQ && meter.preSpectrumBins.count >= 2 {
                let prePath = buildSmoothPath(bins: meter.preSpectrumBins, fill: false)
                context.stroke(
                    prePath,
                    with: .color(Color.cyan.opacity(colorScheme == .dark ? 0.30 : 0.38)),
                    style: StrokeStyle(lineWidth: 1.0, dash: [3, 3])
                )
            }

            let bins = meter.spectrumBins
            let count = bins.count
            guard count >= 2 else { return }

            let fillPath = buildSmoothPath(bins: bins, fill: true)
            let strokePath = buildSmoothPath(bins: bins, fill: false)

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

            // Peak Hold thin crisp line
            if showPeakHold && meter.peakHoldBins.count >= 2 && meter.peakHoldBins.contains(where: { $0 > 0.02 }) {
                let peakPath = buildSmoothPath(bins: meter.peakHoldBins, fill: false)
                context.stroke(
                    peakPath,
                    with: .color(YTMTheme.redSoft.opacity(colorScheme == .dark ? 0.55 : 0.65)),
                    style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .allowsHitTesting(false)
    }

    private func buildSmoothPath(bins: [Float], fill: Bool) -> Path {
        let count = bins.count
        var path = Path()
        let stepX = plotRect.width / CGFloat(count - 1)
        let scaleY = plotRect.height * 0.92
        let firstLevel = CGFloat(min(max(bins[0], 0), 1))
        var prev = CGPoint(x: plotRect.minX, y: plotRect.maxY - firstLevel * scaleY)
        if fill {
            path.move(to: CGPoint(x: prev.x, y: plotRect.maxY))
            path.addLine(to: prev)
        } else {
            path.move(to: prev)
        }
        for i in 1..<count {
            let xPos = plotRect.minX + CGFloat(i) * stepX
            let level = CGFloat(min(max(bins[i], 0), 1))
            let curr = CGPoint(x: xPos, y: plotRect.maxY - level * scaleY)
            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
            path.addQuadCurve(to: mid, control: prev)
            prev = curr
        }
        path.addLine(to: prev)
        if fill {
            path.addLine(to: CGPoint(x: prev.x, y: plotRect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Lightweight Scroll Wheel Helper for Adjusting Band Q on the Graph

private struct GraphScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollCatcherNSView {
        let v = ScrollCatcherNSView()
        v.onScroll = onScroll
        return v
    }

    func updateNSView(_ nsView: ScrollCatcherNSView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollCatcherNSView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil && monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self = self,
                          let win = self.window,
                          event.window === win else { return event }
                    let loc = self.convert(event.locationInWindow, from: nil)
                    guard self.bounds.contains(loc), abs(event.scrollingDeltaY) > 0.01 else {
                        return event
                    }
                    self.onScroll?(event.scrollingDeltaY)
                    return nil
                }
            } else if window == nil, let mon = monitor {
                NSEvent.removeMonitor(mon)
                monitor = nil
            }
        }

        deinit {
            if let mon = monitor { NSEvent.removeMonitor(mon) }
        }
    }
}

// MARK: - Isolated Hover Hz/dB Readout & Double-Click Layer

private struct GraphHoverReadoutLayer: View {
    let plotRect: CGRect
    let containerSize: CGSize
    let sampleRate: Double
    let maxDB: Double
    let onAddBand: (Double, Double) -> Void

    @State private var hoverPoint: CGPoint? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .padding(EdgeInsets(
                    top: plotRect.minY,
                    leading: plotRect.minX,
                    bottom: max(0, containerSize.height - plotRect.maxY),
                    trailing: max(0, containerSize.width - plotRect.maxX)
                ))
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        hoverPoint = CGPoint(x: loc.x + plotRect.minX, y: loc.y + plotRect.minY)
                    case .ended:
                        hoverPoint = nil
                    }
                }
                .onTapGesture(count: 2) { loc in
                    let f = min(max(round(freq(forX: loc.x + plotRect.minX)), 20), 20_000)
                    let d = min(max(round(db(forY: loc.y + plotRect.minY) * 10) / 10, -15), 15)
                    onAddBand(f, d)
                }

            if let hp = hoverPoint, plotRect.contains(hp) {
                let hFreq = freq(forX: hp.x)
                let hDB = db(forY: hp.y)
                Text(String(format: "%@  %+.1f dB", hFreq >= 1000 ? String(format: "%.2f kHz", hFreq / 1000) : String(format: "%.0f Hz", hFreq), hDB))
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .frame(height: 19)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(Capsule())
                    .padding(.top, 8)
                    .padding(.leading, 40)
                    .allowsHitTesting(false)
            } else {
                Text("\(Int(round(sampleRate / 1000)))kHz")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.75))
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .padding(.top, 8)
                    .padding(.leading, 40)
                    .allowsHitTesting(false)
            }
        }
    }

    private func freq(forX xPos: CGFloat) -> Double {
        let t = Double(min(max((xPos - plotRect.minX) / plotRect.width, 0), 1))
        return pow(10.0, BiquadFrequencyTable.minLog + t * BiquadFrequencyTable.logSpan)
    }

    private func db(forY yPos: CGFloat) -> Double {
        let norm = Double(min(max((yPos - plotRect.minY) / plotRect.height, 0), 1))
        return maxDB - norm * (2.0 * maxDB)
    }
}

// MARK: - Interactive Frequency Response Canvas (20 Hz - 20 kHz)

private struct PEQFrequencyGraphView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var profile: PEQProfile
    let otherSlotProfile: PEQProfile
    let otherSlotLabel: String
    let isEnabled: Bool
    let soloBandID: UUID?
    let sampleRate: Double
    @Binding var selectedBandID: UUID?
    let meter: DSPMeterState
    @Binding var showSpectrum: Bool
    @Binding var showPreEQSpectrum: Bool
    @Binding var showPeakHold: Bool
    @Binding var showGhostCurve: Bool
    @Binding var showTargetCurve: Bool
    @Binding var showPhaseCurve: Bool
    let onAddBand: (Double, Double) -> Void
    let onBeginEdit: () -> Void
    let onBandEdited: () -> Void

    @State private var optionDragStartQ: Double? = nil
    @State private var draggingBandID: UUID? = nil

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

                // Layer 1: Live RTA Spectrum (Post-EQ + optional Pre-EQ + Peak Hold)
                if showSpectrum {
                    PEQSpectrumCanvasView(
                        meter: meter,
                        plotRect: plotRect,
                        showPreEQ: showPreEQSpectrum,
                        showPeakHold: showPeakHold
                    )
                }

                // Layer 2: Static Grid + Target + Ghost + Phase + EQ Curves (uses real DAC sampleRate)
                Canvas { context, _ in
                    drawGrid(in: context, rect: plotRect)
                    if showTargetCurve {
                        drawHarmanTargetCurve(in: context, rect: plotRect)
                    }
                    if showGhostCurve {
                        drawGhostSlotCurve(in: context, rect: plotRect)
                    }
                    if showPhaseCurve {
                        drawPhaseCurve(in: context, rect: plotRect)
                    }
                    drawSelectedBandCurve(in: context, rect: plotRect)
                    drawEQCurves(in: context, rect: plotRect)
                }
                .allowsHitTesting(false)

                // Isolated hover readout + double-click empty space to add band (zero curve redraw on mouse move)
                GraphHoverReadoutLayer(
                    plotRect: plotRect,
                    containerSize: geo.size,
                    sampleRate: sampleRate,
                    maxDB: maxDB,
                    onAddBand: onAddBand
                )

                // Scroll-wheel Q adjustment on selected band while hovering over graph
                GraphScrollWheelCatcher { deltaY in
                    guard let selID = selectedBandID,
                          let idx = profile.bands.firstIndex(where: { $0.id == selID }) else { return }
                    onBeginEdit()
                    let factor = deltaY > 0 ? 1.08 : 0.925
                    profile.bands[idx].q = min(max(round(profile.bands[idx].q * factor * 100) / 100, 0.1), 18.0)
                    onBandEdited()
                }
                .allowsHitTesting(false)

                // Top bar: Right compact overlay pills (hover readout is isolated above)
                VStack {
                    HStack(spacing: 4) {
                        Spacer()

                        graphPill(label: "Harman", active: showTargetCurve, tint: .purple) {
                            showTargetCurve.toggle()
                        }
                        .help("Overlay approximate Harman Over-Ear target curve")

                        graphPill(label: "Phase", active: showPhaseCurve, tint: .mint) {
                            showPhaseCurve.toggle()
                        }
                        .help("Overlay phase response curve (±180°)")

                        graphPill(label: "Slot \(otherSlotLabel)", active: showGhostCurve, tint: .cyan) {
                            showGhostCurve.toggle()
                        }
                        .help("Overlay Slot \(otherSlotLabel) (\(otherSlotProfile.name)) ghost curve")

                        if showSpectrum {
                            graphPill(label: "Pre", active: showPreEQSpectrum, tint: .cyan) {
                                showPreEQSpectrum.toggle()
                            }
                            .help("Show Pre-EQ input spectrum behind Post-EQ")

                            graphPill(label: "Peak", active: showPeakHold, tint: YTMTheme.redSoft) {
                                showPeakHold.toggle()
                            }
                            .help("Show spectrum Peak Hold line")
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showSpectrum.toggle()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("RTA")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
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
                    .padding(.leading, 40)
                    .padding(.trailing, 10)
                    Spacer()
                }

                // Draggable band control handles (L=blue, R=orange, Stereo=red/white; ⌥-drag adjusts Q)
                ForEach(Array(profile.bands.enumerated()), id: \.element.id) { idx, band in
                    let pt = point(freq: band.frequency, db: band.type.usesGain ? band.gain : 0, in: plotRect)
                    let isSel = selectedBandID == band.id
                    let isSolo = soloBandID == band.id
                    let nodeFill = graphNodeFillColor(band: band, isSel: isSel, isSolo: isSolo)

                    ZStack {
                        Circle()
                            .fill(nodeFill)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .stroke(isSel || isSolo ? Color.white : Color.clear, lineWidth: 1.5)
                            )
                            .shadow(color: .black.opacity(0.28), radius: 3, x: 0, y: 1)

                        Text("\(idx + 1)")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(isSolo ? .black : (isSel || band.channel != .stereo ? .white : (colorScheme == .dark ? .black : .white)))
                    }
                    .scaleEffect(isSel || isSolo ? 1.0 : 0.8)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
                    .position(pt)
                    .help("Band \(idx + 1): Drag = Freq/Gain • ⌥-Drag or Scroll = Q")
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("peqGraphPlot"))
                            .onChanged { value in
                                if selectedBandID != band.id { selectedBandID = band.id }
                                guard profile.bands.indices.contains(idx) else { return }
                                if draggingBandID != band.id {
                                    draggingBandID = band.id
                                    onBeginEdit()
                                }
                                if NSEvent.modifierFlags.contains(.option) {
                                    let baseQ = optionDragStartQ ?? profile.bands[idx].q
                                    if optionDragStartQ == nil { optionDragStartQ = baseQ }
                                    let delta = -value.translation.height / 70.0
                                    profile.bands[idx].q = min(max(round(baseQ * pow(2.0, delta) * 100) / 100, 0.1), 18.0)
                                    onBandEdited()
                                } else {
                                    optionDragStartQ = nil
                                    let newFreq = freq(forX: value.location.x, in: plotRect)
                                    let newDB = db(forY: value.location.y, in: plotRect)
                                    profile.bands[idx].frequency = min(max(round(newFreq), 20), 20_000)
                                    if profile.bands[idx].type.usesGain {
                                        profile.bands[idx].gain = min(max(round(newDB * 10) / 10, -15), 15)
                                    }
                                    onBandEdited()
                                }
                            }
                            .onEnded { _ in
                                draggingBandID = nil
                                optionDragStartQ = nil
                            }
                    )
                }
            }
            .coordinateSpace(name: "peqGraphPlot")
        }
    }

    private func graphPill(label: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { action() }
        } label: {
            HStack(spacing: 3) {
                Circle()
                    .fill(active ? tint : Color.secondary.opacity(0.55))
                    .frame(width: 5, height: 5)
                Text(label)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 6.5)
            .frame(height: 19)
            .background(active ? tint.opacity(0.18) : Color.primary.opacity(0.08))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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

    private func drawHarmanTargetCurve(in context: GraphicsContext, rect: CGRect) {
        let table = BiquadFrequencyTable.table140(forSampleRate: sampleRate)
        var path = Path()
        for (i, sample) in table.enumerated() {
            let dbVal = HarmanTargetCurve.db(at: sample.freq)
            let pt = CGPoint(x: rect.minX + CGFloat(sample.t) * rect.width, y: y(forDB: dbVal, in: rect))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        context.stroke(path, with: .color(Color.purple.opacity(0.50)), style: StrokeStyle(lineWidth: 1.3, dash: [3, 4]))
    }

    private func drawPhaseCurve(in context: GraphicsContext, rect: CGRect) {
        let items = profile.precomputedEnabledBands(sampleRate: sampleRate)
        guard !items.isEmpty else { return }
        let table = BiquadFrequencyTable.table140(forSampleRate: sampleRate)
        var path = Path()
        for (i, sample) in table.enumerated() {
            var deg = 0.0
            for (band, c) in items {
                deg += band.phaseDegrees(coeffs: c, sample: sample)
            }
            // Wrap total phase into -180...+180 and map linearly into plot height
            let wrapped = ((deg + 180.0).truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0) - 180.0
            let norm = (180.0 - wrapped) / 360.0
            let pt = CGPoint(x: rect.minX + CGFloat(sample.t) * rect.width, y: rect.minY + CGFloat(norm) * rect.height)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        context.stroke(path, with: .color(Color.mint.opacity(0.42)), style: StrokeStyle(lineWidth: 1.0, dash: [2, 3]))
    }

    private func drawGhostSlotCurve(in context: GraphicsContext, rect: CGRect) {
        let items = otherSlotProfile.precomputedEnabledBands(sampleRate: sampleRate)
        guard !items.isEmpty else { return }
        let table = BiquadFrequencyTable.table180(forSampleRate: sampleRate)

        var ghostPath = Path()
        for (i, sample) in table.enumerated() {
            var mag = 0.0
            for (band, c) in items {
                mag += band.magnitudeDB(coeffs: c, sample: sample)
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

        let coeffs = band.coefficients(sampleRate: sampleRate)
        let table = BiquadFrequencyTable.table140(forSampleRate: sampleRate)
        var path = Path()
        for (i, sample) in table.enumerated() {
            let mag = band.magnitudeDB(coeffs: coeffs, sample: sample)
            let pt = CGPoint(x: rect.minX + CGFloat(sample.t) * rect.width, y: y(forDB: mag, in: rect))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        let strokeColor = channelColor(band.channel) ?? YTMTheme.redSoft
        context.stroke(path, with: .color(strokeColor.opacity(0.55)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
    }

    private func channelColor(_ ch: PEQChannel) -> Color? {
        switch ch {
        case .left: return .blue
        case .right: return .orange
        case .mid: return .green
        case .side: return .purple
        case .stereo: return nil
        }
    }

    private func graphNodeFillColor(band: PEQBand, isSel: Bool, isSolo: Bool) -> Color {
        if !band.enabled { return Color.gray.opacity(0.45) }
        if isSolo { return Color.yellow }
        if let cc = channelColor(band.channel) { return cc }
        if isSel { return YTMTheme.red }
        return colorScheme == .dark ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.14)
    }

    private func drawEQCurves(in context: GraphicsContext, rect: CGRect) {
        let zeroY = y(forDB: 0, in: rect)
        let items = profile.precomputedEnabledBands(sampleRate: sampleRate)
        let hasLR = items.contains { $0.band.channel == .left || $0.band.channel == .right }
        let hasMid = items.contains { $0.band.channel == .mid }
        let hasSide = items.contains { $0.band.channel == .side }
        let table = BiquadFrequencyTable.table180(forSampleRate: sampleRate)

        var eqLine = Path()
        var eqLineR = Path()
        var eqLineMid = Path()
        var eqLineSide = Path()
        var eqFill = Path()
        var totalLine = Path()
        let showPreampCurve = abs(profile.preamp) >= 0.1

        for (i, sample) in table.enumerated() {
            var magL = 0.0
            var magR = 0.0
            var magM = 0.0
            var magS = 0.0
            for (band, c) in items {
                let m = band.magnitudeDB(coeffs: c, sample: sample)
                switch band.channel {
                case .stereo: magL += m; magR += m
                case .left: magL += m
                case .right: magR += m
                case .mid: magM += m
                case .side: magS += m
                }
            }

            let xPos = rect.minX + CGFloat(sample.t) * rect.width
            let ptL = CGPoint(x: xPos, y: y(forDB: magL, in: rect))
            if i == 0 {
                eqLine.move(to: ptL)
                eqFill.move(to: CGPoint(x: ptL.x, y: zeroY))
                eqFill.addLine(to: ptL)
                if hasLR { eqLineR.move(to: CGPoint(x: xPos, y: y(forDB: magR, in: rect))) }
                if hasMid { eqLineMid.move(to: CGPoint(x: xPos, y: y(forDB: magM, in: rect))) }
                if hasSide { eqLineSide.move(to: CGPoint(x: xPos, y: y(forDB: magS, in: rect))) }
            } else {
                eqLine.addLine(to: ptL)
                eqFill.addLine(to: ptL)
                if hasLR { eqLineR.addLine(to: CGPoint(x: xPos, y: y(forDB: magR, in: rect))) }
                if hasMid { eqLineMid.addLine(to: CGPoint(x: xPos, y: y(forDB: magM, in: rect))) }
                if hasSide { eqLineSide.addLine(to: CGPoint(x: xPos, y: y(forDB: magS, in: rect))) }
            }

            if showPreampCurve {
                let peak = max(magL, magR) + max(0.0, magM) + max(0.0, magS)
                let totPt = CGPoint(x: xPos, y: y(forDB: peak + profile.preamp, in: rect))
                if i == 0 { totalLine.move(to: totPt) } else { totalLine.addLine(to: totPt) }
            }
        }
        eqFill.addLine(to: CGPoint(x: rect.maxX, y: zeroY))
        eqFill.closeSubpath()

        let accent = isEnabled ? (hasLR ? Color.blue : YTMTheme.red) : Color.gray
        context.fill(eqFill, with: .color(accent.opacity(isEnabled ? 0.14 : 0.06)))
        if showPreampCurve {
            context.stroke(totalLine, with: .color((isEnabled ? YTMTheme.red : Color.gray).opacity(0.32)), style: StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
        }
        context.stroke(eqLine, with: .color(accent), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
        if hasLR {
            context.stroke(eqLineR, with: .color(isEnabled ? Color.orange : Color.gray), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
        if hasMid {
            context.stroke(eqLineMid, with: .color(isEnabled ? Color.green : Color.gray), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        if hasSide {
            context.stroke(eqLineSide, with: .color(isEnabled ? Color.purple : Color.gray), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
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
