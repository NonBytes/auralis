import AppKit
import Carbon.HIToolbox
import Combine

/// Registers customizable system-wide global keyboard shortcuts via Carbon RegisterEventHotKey
/// (works across all macOS apps without requiring Accessibility permission).
@MainActor
final class GlobalHotKeyService {
    enum HotKeyAction: UInt32, CaseIterable {
        case playPause = 1
        case nextTrack = 2
        case previousTrack = 3
        case toggleMiniPlayer = 4
        case toggleMainWindow = 5
        case togglePEQ = 6
        case switchPEQSlot = 7
        case toggleAmbientMixer = 8
        case toggleDesktopLyrics = 9
        case toggleDuck = 10

        func binding(from map: GlobalHotKeyMap) -> GlobalHotKeyBinding {
            switch self {
            case .playPause: return map.playPause
            case .nextTrack: return map.nextTrack
            case .previousTrack: return map.previousTrack
            case .toggleMiniPlayer: return map.toggleMiniPlayer
            case .toggleMainWindow: return map.toggleMainWindow
            case .togglePEQ: return map.togglePEQ
            case .switchPEQSlot: return map.switchPEQSlot
            case .toggleAmbientMixer: return map.toggleAmbientMixer
            case .toggleDesktopLyrics: return map.toggleDesktopLyrics
            case .toggleDuck: return map.toggleDuck
            }
        }
    }

    private static let signature: OSType = 0x59544D44 // 'YTMD'
    private static weak var activeInstance: GlobalHotKeyService?

    private let settings: AppSettings
    private let onAction: (HotKeyAction) -> Void
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var cancellables = Set<AnyCancellable>()

    init(settings: AppSettings, onAction: @escaping (HotKeyAction) -> Void) {
        self.settings = settings
        self.onAction = onAction
        Self.activeInstance = self

        installEventHandler()
        applyBindings(enabled: settings.globalShortcutsEnabled, map: settings.globalHotKeys)

        Publishers.CombineLatest(settings.$globalShortcutsEnabled, settings.$globalHotKeys)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, map in
                self?.applyBindings(enabled: enabled, map: map)
            }
            .store(in: &cancellables)
    }

    deinit {
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installEventHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, _ in
            guard let event = event else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr,
                  let action = HotKeyAction(rawValue: hotKeyID.id) else {
                return noErr
            }
            Task { @MainActor in
                GlobalHotKeyService.activeInstance?.onAction(action)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }

    private func applyBindings(enabled: Bool, map: GlobalHotKeyMap) {
        unregisterAll()
        guard enabled else { return }

        for action in HotKeyAction.allCases {
            let binding = action.binding(from: map)
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            let status = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref = ref {
                hotKeyRefs.append(ref)
            }
        }
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
