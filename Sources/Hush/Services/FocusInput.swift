import AppKit
import Carbon

struct FocusKeyBinding: Codable, Equatable, Sendable {
    var keyCode: UInt16
    var modifiers: UInt
    var keyLabel: String

    static let supportedModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    var displayLabel: String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var symbols = ""
        if flags.contains(.control) { symbols += "⌃" }
        if flags.contains(.option) { symbols += "⌥" }
        if flags.contains(.shift) { symbols += "⇧" }
        if flags.contains(.command) { symbols += "⌘" }
        return symbols + keyLabel
    }

    fileprivate var carbonModifiers: UInt32? {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        guard flags.isSubset(of: Self.supportedModifiers),
              flags.contains(.command) || flags.contains(.control) else { return nil }

        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }
}

@MainActor
final class FocusInput {
    nonisolated static let defaultShortcuts: [FocusShortcut: FocusKeyBinding] = {
        let flags: NSEvent.ModifierFlags = [.control, .option, .command]
        return [
            .toggle: FocusKeyBinding(keyCode: UInt16(kVK_ANSI_F), modifiers: flags.rawValue, keyLabel: "F"),
            .switchStyle: FocusKeyBinding(keyCode: UInt16(kVK_ANSI_M), modifiers: flags.rawValue, keyLabel: "M"),
            .ignoreApp: FocusKeyBinding(keyCode: UInt16(kVK_ANSI_E), modifiers: flags.rawValue, keyLabel: "E"),
            .settings: FocusKeyBinding(keyCode: UInt16(kVK_ANSI_C), modifiers: flags.rawValue, keyLabel: "C")
        ]
    }()

    private let onShortcut: (FocusShortcut) -> Void
    private let onShake: (Bool) -> Void
    private let onPointer: ((CGPoint, NSEvent.EventType) -> Void)?
    private var registrations = Registrations()
    private var pointerEnabled = true
    private var pointerMask: NSEvent.EventTypeMask = []
    private var shortcuts: [FocusShortcut: FocusKeyBinding] = [:]
    private var hotKeyActions: [UInt32: FocusShortcut] = [:]
    private var pressedHotKeys: Set<UInt32> = []
    private var shakeEnabled = false
    private var sensitivity = 0.5
    private var toggleModifier = ShakeModifier.none
    private var peekModifier = ShakeModifier.shift
    private var movementModifier: ShakeModifier?
    private var detector = ShakeDetector()
    private(set) var unavailableShortcuts: Set<FocusShortcut> = []

    init(
        onShortcut: @escaping (FocusShortcut) -> Void,
        onShake: @escaping (Bool) -> Void,
        onPointer: ((CGPoint, NSEvent.EventType) -> Void)? = nil,
        shortcuts: [FocusShortcut: FocusKeyBinding] = FocusInput.defaultShortcuts
    ) {
        self.onShortcut = onShortcut
        self.onShake = onShake
        self.onPointer = onPointer
        installHotKeyHandler()
        updateShortcuts(shortcuts)
        updatePointerMonitoring()
    }

    deinit {
        let registrations = registrations
        Task { @MainActor in registrations.remove() }
    }

    func update(
        shakeEnabled: Bool,
        sensitivity: Double,
        toggleModifier: ShakeModifier,
        peekModifier: ShakeModifier,
        pointerEnabled: Bool = true
    ) {
        let sensitivity = min(max(sensitivity, 0), 1)
        let shakeChanged = self.shakeEnabled != shakeEnabled || self.sensitivity != sensitivity
            || self.toggleModifier != toggleModifier || self.peekModifier != peekModifier
        guard shakeChanged || self.pointerEnabled != pointerEnabled else { return }

        self.shakeEnabled = shakeEnabled
        self.sensitivity = sensitivity
        self.toggleModifier = toggleModifier
        self.peekModifier = peekModifier
        self.pointerEnabled = pointerEnabled
        if shakeChanged {
            detector.resetMovement()
            movementModifier = nil
        }
        updatePointerMonitoring()
    }

    func updateShortcuts(_ shortcuts: [FocusShortcut: FocusKeyBinding]) {
        guard self.shortcuts != shortcuts else { return }

        self.shortcuts = shortcuts
        registrations.removeHotKeys()
        hotKeyActions.removeAll()
        pressedHotKeys.removeAll()
        unavailableShortcuts.removeAll()
        guard registrations.eventHandler != nil else {
            unavailableShortcuts = Set(shortcuts.keys)
            return
        }

        for (index, action) in FocusShortcut.allCases.enumerated() {
            guard let binding = shortcuts[action] else { continue }
            guard let modifiers = binding.carbonModifiers else {
                unavailableShortcuts.insert(action)
                continue
            }

            let id = UInt32(index + 1)
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(binding.keyCode),
                modifiers,
                EventHotKeyID(signature: hotKeySignature, id: id),
                GetApplicationEventTarget(),
                UInt32(kEventHotKeyExclusive),
                &reference
            )
            if status == noErr, let reference {
                registrations.hotKeys.append(reference)
                hotKeyActions[id] = action
            } else {
                unavailableShortcuts.insert(action)
            }
        }
    }

    private func installHotKeyHandler() {
        let context = Unmanaged.passRetained(HotKeyContext(input: self))
        let eventTypes = [
            EventTypeSpec(eventClass: UInt32(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: UInt32(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            handleFocusHotKey,
            eventTypes.count,
            eventTypes,
            context.toOpaque(),
            &registrations.eventHandler
        )
        if status == noErr {
            registrations.hotKeyContext = context
        } else {
            context.release()
        }
    }

    fileprivate func handleHotKey(id: UInt32, isPressed: Bool) -> Bool {
        guard let action = hotKeyActions[id] else { return false }
        if isPressed {
            if pressedHotKeys.insert(id).inserted {
                onShortcut(action)
            }
        } else {
            pressedHotKeys.remove(id)
        }
        return true
    }

    private func updatePointerMonitoring() {
        let needsPointerEvents = pointerEnabled && onPointer != nil
        let needsShakeEvents = shakeEnabled && (toggleModifier != .disabled || peekModifier != .disabled)
        let mask: NSEvent.EventTypeMask
        if needsPointerEvents {
            mask = [
                .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                .leftMouseUp, .rightMouseUp, .otherMouseUp
            ]
        } else {
            mask = needsShakeEvents ? .mouseMoved : []
        }
        if mask != pointerMask {
            registrations.removePointerMonitors()
            pointerMask = mask
        }
        guard !mask.isEmpty else { return }

        if registrations.globalPointerMonitor == nil {
            registrations.globalPointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                MainActor.assumeIsolated { self?.handlePointer(event) }
            }
        }
        if registrations.localPointerMonitor == nil {
            registrations.localPointerMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                MainActor.assumeIsolated { self?.handlePointer(event) }
                return event
            }
        }
    }

    private func handlePointer(_ event: NSEvent) {
        if pointerEnabled {
            onPointer?(event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation, event.type)
        }
        guard shakeEnabled, event.type == .mouseMoved else {
            detector.resetMovement()
            return
        }

        let flags = event.modifierFlags.intersection(FocusKeyBinding.supportedModifiers)
        let modifier: ShakeModifier
        let isPeek: Bool
        if flags == peekModifier.eventFlags {
            modifier = peekModifier
            isPeek = true
        } else if flags == toggleModifier.eventFlags {
            modifier = toggleModifier
            isPeek = false
        } else {
            detector.resetMovement()
            movementModifier = nil
            return
        }

        if movementModifier != modifier {
            detector.resetMovement()
            movementModifier = modifier
        }
        if detector.move(dx: event.deltaX, dy: event.deltaY, at: event.timestamp, sensitivity: sensitivity) {
            onShake(isPeek)
        }
    }
}

private let hotKeySignature: OSType = 0x4855_5348 // HUSH

private func handleFocusHotKey(_: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKey = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey
    )
    guard status == noErr, hotKey.signature == hotKeySignature else { return OSStatus(eventNotHandledErr) }

    let id = hotKey.id
    let isPressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    let context = Unmanaged<HotKeyContext>.fromOpaque(userData).takeUnretainedValue()
    return MainActor.assumeIsolated {
        context.input?.handleHotKey(id: id, isPressed: isPressed) == true ? noErr : OSStatus(eventNotHandledErr)
    }
}

@MainActor
private final class HotKeyContext {
    weak var input: FocusInput?

    init(input: FocusInput) {
        self.input = input
    }
}

// The main actor installs and removes these opaque AppKit and Carbon handles.
private struct Registrations: @unchecked Sendable {
    var hotKeys: [EventHotKeyRef] = []
    var eventHandler: EventHandlerRef?
    var hotKeyContext: Unmanaged<HotKeyContext>?
    var globalPointerMonitor: Any?
    var localPointerMonitor: Any?

    @MainActor
    mutating func removeHotKeys() {
        for hotKey in hotKeys {
            UnregisterEventHotKey(hotKey)
        }
        hotKeys.removeAll()
    }

    @MainActor
    mutating func removePointerMonitors() {
        if let globalPointerMonitor {
            NSEvent.removeMonitor(globalPointerMonitor)
            self.globalPointerMonitor = nil
        }
        if let localPointerMonitor {
            NSEvent.removeMonitor(localPointerMonitor)
            self.localPointerMonitor = nil
        }
    }

    @MainActor
    func remove() {
        var registrations = self
        registrations.removePointerMonitors()
        registrations.removeHotKeys()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        hotKeyContext?.release()
    }
}

private extension ShakeModifier {
    var eventFlags: NSEvent.ModifierFlags? {
        switch self {
        case .none: []
        case .shift: .shift
        case .control: .control
        case .option: .option
        case .command: .command
        case .disabled: nil
        }
    }
}
