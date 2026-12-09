import AppKit
import Carbon
import VadicCore

enum AnnotationShortcut: UInt32, CaseIterable, Sendable {
    case toggleMode = 1
    case copyDraft
    case pasteDraft

    fileprivate static let signature: OSType = 0x56616463 // 'Vadc'
    static let modifiers: NSEvent.ModifierFlags = [.control, .shift]

    var keyEquivalent: String {
        switch self {
        case .toggleMode: "a"
        case .copyDraft: "c"
        case .pasteDraft: "v"
        }
    }

    fileprivate var keyCode: UInt32 {
        switch self {
        case .toggleMode: UInt32(kVK_ANSI_A)
        case .copyDraft: UInt32(kVK_ANSI_C)
        case .pasteDraft: UInt32(kVK_ANSI_V)
        }
    }
}

/// Push-to-talk on a single modifier. Any other key pressed while holding means the modifier
/// was used for a shortcut, so the recording is interrupted instead of transcribed.
@MainActor
final class Hotkey {
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    var onInterrupt: () -> Void = {}
    var onAnnotationShortcut: (AnnotationShortcut) -> Void = { _ in }

    var registeredShortcuts: Set<AnnotationShortcut> { Set(shortcuts.keys) }

    private let key: HotkeyKey
    private var monitors: [Any] = []
    private var isDown = false
    private var shortcutHandler: EventHandlerRef?
    private var shortcuts: [AnnotationShortcut: EventHotKeyRef] = [:]

    init(key: HotkeyKey) {
        self.key = key
    }

    func start() {
        stop()
        let flags: (NSEvent) -> Void = { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlags(event) }
        }
        let keyDown: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.handleKeyDown() }
        }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags),
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { flags($0); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keyDown),
        ].compactMap { $0 }
        registerAnnotationShortcuts()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isDown = false
        for shortcut in shortcuts.values { UnregisterEventHotKey(shortcut) }
        shortcuts.removeAll()
        if let shortcutHandler { RemoveEventHandler(shortcutHandler) }
        shortcutHandler = nil
    }

    private func registerAnnotationShortcuts() {
        let target = GetEventDispatcherTarget()
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == AnnotationShortcut.signature,
                  let shortcut = AnnotationShortcut(rawValue: identifier.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let hotkey = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { hotkey.handleShortcut(shortcut, pressed: pressed) }
            return noErr
        }, events.count, events, context, &shortcutHandler)
        guard handlerStatus == noErr else { return }

        // Register with macOS so the foreground app does not receive these key chords.
        for shortcut in AnnotationShortcut.allCases {
            let identifier = EventHotKeyID(signature: AnnotationShortcut.signature, id: shortcut.rawValue)
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(shortcut.keyCode, UInt32(controlKey | shiftKey), identifier,
                                             target, UInt32(kEventHotKeyExclusive), &reference)
            if status == noErr, let reference { shortcuts[shortcut] = reference }
        }
    }

    private func handleShortcut(_ shortcut: AnnotationShortcut, pressed: Bool) {
        if pressed {
            // A right Control push-to-talk can also be the modifier of this shortcut.
            handleKeyDown()
        } else {
            // Handle once on release so a held key cannot repeat a paste or switch back.
            onAnnotationShortcut(shortcut)
        }
    }

    private func handleFlags(_ event: NSEvent) {
        guard event.keyCode == key.keyCode else { return }
        // Device-dependent bits tell the right modifier from the left one.
        let pressed = event.modifierFlags.rawValue & key.deviceMask != 0
        if pressed, !isDown {
            isDown = true
            onPress()
        } else if !pressed, isDown {
            isDown = false
            onRelease()
        }
    }

    private func handleKeyDown() {
        if isDown { onInterrupt() }
    }
}

private extension HotkeyKey {
    var keyCode: UInt16 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .rightControl: 62
        case .fn: 63
        }
    }

    var deviceMask: UInt {
        switch self {
        case .rightOption: 0x40 // NX_DEVICERALTKEYMASK
        case .rightCommand: 0x10 // NX_DEVICERCMDKEYMASK
        case .rightControl: 0x2000 // NX_DEVICERCTLKEYMASK
        case .fn: NSEvent.ModifierFlags.function.rawValue
        }
    }
}
