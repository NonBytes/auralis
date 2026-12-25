import SwiftUI
import AppKit
import CoreText
import CoreImage
import CoreImage.CIFilterBuiltins
import os.lock

/// Renders macOS shortcut strings (e.g. "⇧⌘E", "⌃⌥→ / ⌃⌥←") as evenly spaced individual keycaps.
struct ShortcutKeycapsView: View {
    let combo: String

    private static let modifierChars: Set<Character> = ["⌘", "⇧", "⌥", "⌃"]

    private static func tokenize(_ segment: String) -> [String] {
        var tokens: [String] = []
        var rest = ""
        for ch in segment {
            if modifierChars.contains(ch) {
                if !rest.isEmpty {
                    tokens.append(rest)
                    rest = ""
                }
                tokens.append(String(ch))
            } else {
                rest.append(ch)
            }
        }
        if !rest.isEmpty {
            tokens.append(rest)
        }
        return tokens
    }

    var body: some View {
        let groups = combo.components(separatedBy: " / ")
        HStack(spacing: 4) {
            ForEach(Array(groups.enumerated()), id: \.offset) { gIdx, group in
                if gIdx > 0 {
                    Text("/")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.7))
                        .padding(.horizontal, 1)
                }
                HStack(spacing: 3) {
                    ForEach(Array(Self.tokenize(group).enumerated()), id: \.offset) { _, token in
                        Text(token)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.80))
                            .padding(.horizontal, token.count > 1 ? 6 : 4.5)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Color.primary.opacity(0.065))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                            )
                    }
                }
            }
        }
        .fixedSize()
    }
}

/// Shared 96×96 CoreImage Gaussian-blur cache for ambient album artwork backdrops.
/// Eliminates expensive full-window Retina live `.blur(radius: ...)` passes across
/// External Deck, Cinema Mode, Lyrics Window, Mini Player, and Menu Bar Popover.
enum AmbientBackdropCache {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let cache: NSCache<NSNumber, NSImage> = {
        let c = NSCache<NSNumber, NSImage>()
        c.countLimit = 32
        return c
    }()

    static func blurredImage(for source: NSImage, radius: Double = 12.0) -> NSImage {
        let keyValue = UInt(bitPattern: ObjectIdentifier(source)) ^ UInt(bitPattern: Int(radius * 100))
        let key = NSNumber(value: keyValue)
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return source
        }
        let targetSide: CGFloat = 96
        let ci = CIImage(cgImage: cg)
        let sx = targetSide / max(ci.extent.width, 1)
        let sy = targetSide / max(ci.extent.height, 1)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let blurred = scaled
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: CGRect(x: 0, y: 0, width: targetSide, height: targetSide))

        guard let outCG = ciContext.createCGImage(blurred, from: blurred.extent) else {
            return source
        }
        let img = NSImage(cgImage: outCG, size: NSSize(width: targetSide, height: targetSide))
        cache.setObject(img, forKey: key)
        return img
    }
}

extension NSWindow {
    /// Brings this window to the front and activates Auralis reliably on macOS 14+.
    @MainActor
    func bringToFrontAndFocus(forceFront: Bool = false) {
        if isMiniaturized {
            deminiaturize(nil)
        }
        NSApp.activate()
        if forceFront {
            orderFrontRegardless()
        }
        makeKeyAndOrderFront(nil)
        if !NSApp.isActive {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
        }
    }

    /// Mounts or unmounts a SwiftUI contentViewController without letting SwiftUI resize or jump the window frame.
    @MainActor
    func setContentViewControllerPreservingFrame(_ controller: NSViewController?) {
        let savedFrame = frame
        contentViewController = controller
        if frame != savedFrame {
            setFrame(savedFrame, display: false)
        }
    }

    @MainActor
    fileprivate func handleEscapeKeyPress(
        closeOnEscapeWhileEditing: Bool,
        onEscapeClose: (() -> Void)?
    ) -> Bool {
        // Never intercept Esc when a sheet, alert, or popover child window is presented
        if attachedSheet != nil { return false }
        if childWindows?.contains(where: { $0.isVisible }) == true { return false }

        // If typing in a text field, first Esc exits editing (unless explicitly configured to close immediately)
        if !closeOnEscapeWhileEditing, firstResponder is NSTextView {
            makeFirstResponder(nil)
            return true
        }

        // In native macOS fullscreen, exit fullscreen cleanly rather than ordering out a fullscreen space
        if styleMask.contains(.fullScreen) {
            toggleFullScreen(nil)
            return true
        }

        if let onEscapeClose {
            onEscapeClose()
        } else {
            performClose(nil)
        }
        return true
    }
}

/// Secondary NSWindow that closes cleanly on Esc while respecting sheets, popovers, text fields, and fullscreen.
final class EscClosableWindow: NSWindow {
    var onEscapeClose: (() -> Void)?
    var closeOnEscapeWhileEditing: Bool = false

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           handleEscapeKeyPress(closeOnEscapeWhileEditing: closeOnEscapeWhileEditing, onEscapeClose: onEscapeClose) {
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        _ = handleEscapeKeyPress(closeOnEscapeWhileEditing: closeOnEscapeWhileEditing, onEscapeClose: onEscapeClose)
    }
}

/// Secondary NSPanel that can receive key focus (even when borderless) and closes cleanly on Esc.
final class EscClosablePanel: NSPanel {
    var onEscapeClose: (() -> Void)?
    var closeOnEscapeWhileEditing: Bool = false

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           handleEscapeKeyPress(closeOnEscapeWhileEditing: closeOnEscapeWhileEditing, onEscapeClose: onEscapeClose) {
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        _ = handleEscapeKeyPress(closeOnEscapeWhileEditing: closeOnEscapeWhileEditing, onEscapeClose: onEscapeClose)
    }
}

enum AppFonts {
    private static var didRegister = false
    private(set) static var hasNotoSansThai = false

    /// Registers bundled variable fonts (Noto Sans Thai, SIL OFL-1.1) for this app process.
    @MainActor
    static func registerBundledFonts() {
        guard !didRegister else { return }
        didRegister = true
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Fonts/NotoSansThai.ttf"),
              FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        var err: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err)
        hasNotoSansThai = ok || (NSFont(name: "NotoSansThai-Regular", size: 12) != nil)
    }

    static func thai(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard hasNotoSansThai else { return .system(size: size, weight: weight) }
        return Font.custom("Noto Sans Thai", size: size).weight(weight)
    }

    static func ui(size: CGFloat, weight: Font.Weight = .regular, forText text: String) -> Font {
        if hasNotoSansThai && text.containsThai {
            return Font.custom("Noto Sans Thai", size: size).weight(weight)
        }
        return .system(size: size, weight: weight)
    }
}

extension String {
    var containsThai: Bool {
        unicodeScalars.contains { (0x0E00...0x0E7F).contains($0.value) }
    }
}

enum YTMTheme {
    private static var accentLock = os_unfair_lock()
    private static var _accent: AppAccentColor = .crimson

    static var red: Color {
        let rgb = currentAccent.rgb
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    static var redSoft: Color {
        let rgb = currentAccent.softRGB
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    static let green = Color(red: 0.16, green: 0.82, blue: 0.45)

    static var nsRed: NSColor {
        let rgb = currentAccent.rgb
        return NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
    }

    /// WCAG-compliant foreground color on top of `YTMTheme.red` (black on bright accents like Amber).
    static var accentForeground: Color {
        let rgb = currentAccent.rgb
        let lum = 0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
        return lum > 0.55 ? .black : .white
    }

    private static var currentAccent: AppAccentColor {
        os_unfair_lock_lock(&accentLock)
        let val = _accent
        os_unfair_lock_unlock(&accentLock)
        return val
    }

    static func applyAccent(_ accent: AppAccentColor) {
        os_unfair_lock_lock(&accentLock)
        _accent = accent
        os_unfair_lock_unlock(&accentLock)
    }

    static func nsWindowBackground(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(calibratedRed: 0.012, green: 0.012, blue: 0.012, alpha: 1.0)
            : NSColor(calibratedRed: 0.973, green: 0.973, blue: 0.980, alpha: 1.0)
    }

    static var artworkPlaceholderGradient: LinearGradient {
        LinearGradient(
            colors: [red, Color(red: 0.25, green: 0.03, blue: 0.08)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.04, green: 0.04, blue: 0.045)
            : Color(red: 0.965, green: 0.965, blue: 0.972)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.095, green: 0.095, blue: 0.105)
            : Color.white
    }

    static func cardBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.075)
    }
}

struct YTMTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced: Bool = false

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 12.5))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.primary.opacity(0.11), lineWidth: 1)
            )
    }
}

// MARK: - Custom Capsule Pill Button

struct YTMPillButton: View {
    let title: String
    let icon: String?
    var isAccent: Bool = false
    var accentColor: Color = YTMTheme.red
    var accentForeground: Color = YTMTheme.accentForeground
    var height: CGFloat = 26
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isAccent ? .semibold : .medium))
            }
            .foregroundStyle(isAccent ? accentForeground : .primary)
            .padding(.horizontal, 11)
            .frame(height: height)
            .background(
                isAccent
                    ? accentColor.opacity(hovering ? 0.86 : 1.0)
                    : Color.primary.opacity(hovering ? 0.12 : 0.065)
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct YTMPillIconButton: View {
    let icon: String
    var isDestructive: Bool = false
    var isActive: Bool = false
    var size: CGFloat = 26
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(
                    isActive
                        ? .white
                        : (isDestructive && hovering ? YTMTheme.red : .primary.opacity(0.8))
                )
                .frame(width: size, height: size)
                .background(
                    isActive
                        ? YTMTheme.red
                        : Color.primary.opacity(hovering ? 0.13 : 0.07)
                )
                .clipShape(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
    }
}

struct YTMToggleChip: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool
    var accentColor: Color = YTMTheme.red
    var accentForeground: Color = YTMTheme.accentForeground

    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                isOn.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isOn ? .semibold : .medium))
            }
            .foregroundStyle(isOn ? accentForeground : .primary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(
                isOn
                    ? accentColor
                    : Color.primary.opacity(hovering ? 0.12 : 0.065)
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Custom Crimson Toggle Switch

struct YTMSwitch: View {
    @Binding var isOn: Bool
    var compact: Bool = false

    var body: some View {
        let w: CGFloat = compact ? 30 : 36
        let h: CGFloat = compact ? 17 : 20
        let knob: CGFloat = compact ? 13 : 16

        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? YTMTheme.red : Color.primary.opacity(0.16))
                    .frame(width: w, height: h)

                Circle()
                    .fill(Color.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
                    .padding(2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Custom Slim YouTube Music Slider

struct YTMSlimSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var bipolarCenter: Double? = nil
    var disabled: Bool = false
    var accentColor: Color = YTMTheme.red
    var scrollStep: Double? = nil
    var onEditStart: (() -> Void)? = nil

    @State private var isHovering = false
    @State private var isDragging = false

    private let knobSize: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let span = max(range.upperBound - range.lowerBound, 1e-6)
            let norm = min(max((value - range.lowerBound) / span, 0), 1)
            let knobRadius = knobSize * 0.5
            let usableWidth = max(geo.size.width - knobSize, 0)
            let knobX = knobRadius + CGFloat(norm) * usableWidth

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.13))
                    .frame(height: 4)

                if let center = bipolarCenter {
                    let centerNorm = min(max((center - range.lowerBound) / span, 0), 1)
                    let centerX = knobRadius + CGFloat(centerNorm) * usableWidth
                    let startX = min(centerX, knobX)
                    let width = abs(knobX - centerX)
                    Capsule()
                        .fill(disabled ? Color.secondary.opacity(0.35) : accentColor)
                        .frame(width: max(0, width), height: 4)
                        .offset(x: startX)
                } else {
                    Capsule()
                        .fill(disabled ? Color.secondary.opacity(0.35) : accentColor)
                        .frame(width: max(0, knobX), height: 4)
                }

                Circle()
                    .fill(disabled ? Color.secondary.opacity(0.5) : Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .overlay(
                        Circle()
                            .stroke(disabled ? Color.clear : accentColor.opacity(0.85), lineWidth: 1.5)
                    )
                    .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
                    .scaleEffect((!disabled && (isDragging || isHovering)) ? 1.12 : 1.0)
                    .animation(.easeOut(duration: 0.1), value: isDragging || isHovering)
                    .offset(x: knobX - knobRadius)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .overlay(
                SliderDragCatcher(
                    range: range,
                    currentValue: value,
                    knobInset: knobRadius,
                    disabled: disabled,
                    allowScrollWheel: true,
                    scrollStep: scrollStep,
                    onEditStart: onEditStart,
                    onValueChanged: { value = $0 },
                    onDraggingChanged: { isDragging = $0 },
                    onHoverChanged: { isHovering = $0 }
                )
            )
        }
        .frame(height: 20)
        .opacity(disabled ? 0.35 : 1.0)
    }
}

/// Native AppKit mouse-event overlay for sliders & scrubbers so dragging stays 100% responsive
/// inside SwiftUI popovers, sheets, and background windows without layout/gesture fights.
enum SliderDragAxis {
    case horizontal
    case vertical
}

struct SliderDragCatcher: NSViewRepresentable {
    let range: ClosedRange<Double>
    var currentValue: Double = 0
    var knobInset: CGFloat = 6
    var axis: SliderDragAxis = .horizontal
    var disabled: Bool = false
    var allowScrollWheel: Bool = false
    var scrollStep: Double? = nil
    var onEditStart: (() -> Void)? = nil
    let onValueChanged: (Double) -> Void
    var onDragEnded: ((Double) -> Void)? = nil
    var onDraggingChanged: ((Bool) -> Void)? = nil
    var onHoverChanged: ((Bool) -> Void)? = nil
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> SliderDragCatcherView {
        let view = SliderDragCatcherView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: SliderDragCatcherView, context: Context) {
        update(nsView)
    }

    private func update(_ view: SliderDragCatcherView) {
        view.range = range
        view.syncCurrentValue(currentValue)
        view.knobInset = knobInset
        view.axis = axis
        view.isDisabled = disabled
        view.allowScrollWheel = allowScrollWheel
        view.scrollStep = scrollStep
        view.onEditStart = onEditStart
        view.onValueChanged = onValueChanged
        view.onDragEnded = onDragEnded
        view.onDraggingChanged = onDraggingChanged
        view.onHoverChanged = onHoverChanged
        view.onDoubleClick = onDoubleClick
    }
}

final class SliderDragCatcherView: NSView {
    var range: ClosedRange<Double> = 0...1
    var knobInset: CGFloat = 6
    var axis: SliderDragAxis = .horizontal
    var isDisabled: Bool = false {
        didSet {
            if isDisabled && isDragging {
                endDrag()
            }
        }
    }
    var allowScrollWheel: Bool = false
    var scrollStep: Double? = nil
    var onEditStart: (() -> Void)?
    var onValueChanged: ((Double) -> Void)?
    var onDragEnded: ((Double) -> Void)?
    var onDraggingChanged: ((Bool) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onDoubleClick: (() -> Void)?

    private var currentValue: Double = 0
    private var scrollAnchor: Double = 0
    private var lastScrollTime: TimeInterval = 0
    private var hasActiveScrollEdit: Bool = false
    private var isDragging = false
    private var trackingAreaRef: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func syncCurrentValue(_ val: Double) {
        currentValue = val
        // Preserve unrounded scrollAnchor during active scrolling so rounded bindings never stall.
        if CACurrentMediaTime() - lastScrollTime > 0.35 {
            scrollAnchor = val
            hasActiveScrollEdit = false
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isDisabled ? nil : super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isDisabled else { return }
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isDisabled else { return }
        if event.clickCount == 2, let onDoubleClick = onDoubleClick {
            onDoubleClick()
            scrollAnchor = currentValue
            hasActiveScrollEdit = false
            return
        }
        isDragging = true
        onDraggingChanged?(true)
        onEditStart?()
        let val = value(for: event)
        scrollAnchor = val
        onValueChanged?(val)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, !isDisabled else { return }
        let val = value(for: event)
        scrollAnchor = val
        onValueChanged?(val)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        let finalValue = value(for: event)
        if !isDisabled {
            scrollAnchor = finalValue
            onValueChanged?(finalValue)
            onDragEnded?(finalValue)
        }
        endDrag()
    }

    override func scrollWheel(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        guard allowScrollWheel,
              !isDisabled,
              !isDragging,
              bounds.contains(loc),
              event.momentumPhase.isEmpty else {
            super.scrollWheel(with: event)
            return
        }

        let span = max(range.upperBound - range.lowerBound, 1e-6)
        let fineMultiplier = event.modifierFlags.contains(.option) ? 0.25 : 1.0
        let delta: Double

        if event.hasPreciseScrollingDeltas {
            let primary = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                ? (event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY)
                : (event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX)
            guard abs(primary) > 0.01 else { return }
            delta = Double(primary) * (span / 260.0) * fineMultiplier
        } else {
            let primary = abs(event.deltaY) >= abs(event.deltaX)
                ? (event.isDirectionInvertedFromDevice ? -event.deltaY : event.deltaY)
                : (event.isDirectionInvertedFromDevice ? event.deltaX : -event.deltaX)
            guard abs(primary) > 0.001 else { return }
            let stepSize = scrollStep ?? (span * 0.025)
            let sign: Double = primary > 0 ? 1.0 : -1.0
            let accel = abs(primary) > 1.5 ? 2.0 : 1.0
            delta = sign * stepSize * accel * fineMultiplier
        }

        let now = CACurrentMediaTime()
        if event.phase == .began || now - lastScrollTime > 0.35 {
            scrollAnchor = currentValue
            hasActiveScrollEdit = false
        }
        lastScrollTime = now

        if !hasActiveScrollEdit {
            hasActiveScrollEdit = true
            onEditStart?()
        }

        let next = min(max(scrollAnchor + delta, range.lowerBound), range.upperBound)
        scrollAnchor = next
        onValueChanged?(next)

        if event.phase == .ended || event.phase == .cancelled {
            hasActiveScrollEdit = false
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            if isDragging { endDrag() }
            hasActiveScrollEdit = false
            onHoverChanged?(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func endDrag() {
        isDragging = false
        onDraggingChanged?(false)
    }

    private func value(for event: NSEvent) -> Double {
        let loc = convert(event.locationInWindow, from: nil)
        let t: Double
        switch axis {
        case .horizontal:
            let usable = max(bounds.width - knobInset * 2, 1)
            t = min(max(Double((loc.x - knobInset) / usable), 0), 1)
        case .vertical:
            let usable = max(bounds.height - knobInset * 2, 1)
            t = min(max(Double((loc.y - knobInset) / usable), 0), 1)
        }
        let span = max(range.upperBound - range.lowerBound, 1e-6)
        return range.lowerBound + t * span
    }
}

// MARK: - Card, Section Header & Setting Row

struct YTMCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var padding: CGFloat = 12
    var fillHeight: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
            if fillHeight {
                Spacer(minLength: 0)
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
        .background(YTMTheme.card(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(YTMTheme.cardBorder(colorScheme), lineWidth: 1)
        )
    }
}

struct YTMSectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .tracking(0.7)
            .padding(.leading, 4)
            .padding(.bottom, 4)
    }
}

struct YTMSettingToggleRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn ? YTMTheme.red.opacity(0.14) : Color.primary.opacity(0.06))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isOn ? YTMTheme.red : .secondary)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                if let sub = subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            YTMSwitch(isOn: $isOn)
        }
        .padding(.vertical, 5)
    }
}

// MARK: - Segmented Pill Switcher

struct YTMSegmentedItem<ID: Hashable>: Identifiable {
    let id: ID
    let label: String
    let icon: String?
}

struct YTMSegmentedPill<ID: Hashable>: View {
    let items: [YTMSegmentedItem<ID>]
    @Binding var selection: ID
    var height: CGFloat = 28

    @State private var lastTapTime: Date = .distantPast

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                let isSelected = selection == item.id
                Button {
                    let now = Date()
                    let isRapidClick = now.timeIntervalSince(lastTapTime) < 0.32
                    lastTapTime = now
                    if isRapidClick {
                        var tx = Transaction(animation: nil)
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            selection = item.id
                        }
                    } else {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                            selection = item.id
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let icon = item.icon {
                            Image(systemName: icon)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(item.label)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? .white : .primary.opacity(0.8))
                    .frame(maxWidth: .infinity)
                    .frame(height: height - 4)
                    .background(isSelected ? YTMTheme.red : Color.clear)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.07))
        .clipShape(Capsule())
    }
}

// MARK: - Isolated High-Frequency Scrubber Bar (only re-renders this tiny bar on playback ticks)

struct YTMScrubberBar: View {
    @ObservedObject var clock: PlaybackClock
    var barHeight: CGFloat = 4
    var trackColor: Color = Color.primary.opacity(0.14)
    var fillColor: Color = YTMTheme.red
    var timeColor: Color = .secondary
    var showKnobOnScrub: Bool = false
    var centerActionTitle: String? = nil
    var onCenterAction: (() -> Void)? = nil
    let onSeek: (Double) -> Void

    @State private var isScrubbing: Bool = false
    @State private var scrubRatio: Double = 0

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let ratio = isScrubbing ? scrubRatio : clock.progress
                let fillWidth = max(0, geo.size.width * ratio)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(trackColor)
                        .frame(height: barHeight)

                    Capsule()
                        .fill(fillColor)
                        .frame(width: fillWidth, height: barHeight)

                    if showKnobOnScrub && isScrubbing {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(fillColor, lineWidth: 1.5))
                            .offset(x: max(0, min(geo.size.width - 10, fillWidth - 5)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .overlay(
                    SliderDragCatcher(
                        range: 0...1,
                        knobInset: 0,
                        disabled: clock.duration <= 0,
                        onValueChanged: { ratio in
                            scrubRatio = ratio
                        },
                        onDragEnded: { finalRatio in
                            let target = finalRatio * clock.duration
                            clock.currentTime = target
                            onSeek(target)
                        },
                        onDraggingChanged: { dragging in
                            isScrubbing = dragging
                        }
                    )
                )
            }
            .frame(height: max(14, barHeight + 10))

            HStack {
                Text(PlaybackState.formatTime(isScrubbing ? scrubRatio * clock.duration : clock.currentTime))
                Spacer()
                if let title = centerActionTitle, let action = onCenterAction {
                    Button(title, action: action)
                        .buttonStyle(.plain)
                        .foregroundStyle(timeColor)
                    Spacer()
                }
                Text(PlaybackState.formatTime(clock.duration))
            }
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(timeColor)
        }
    }
}
