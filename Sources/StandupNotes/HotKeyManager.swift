import AppKit
import Carbon.HIToolbox

/// C callback for Carbon hot-key events. Must be a free function (no captures)
/// so it can bridge to an `EventHandlerUPP`.
private func standupHotKeyCallback(
    _ next: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    HotKeyManager.shared.handleHotKey()
    return noErr
}

/// Registers a single system-wide hot key via Carbon's `RegisterEventHotKey`,
/// which works for background/agent apps without Accessibility permissions.
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var handlerInstalled = false

    /// Invoked on the main thread when the hot key fires.
    var onTrigger: (() -> Void)?

    private let signature: OSType = 0x53554E54 // 'SUNT'

    func handleHotKey() {
        onTrigger?()
    }

    /// (Re)register the hot key. A no-op if no modifier is present (a modifier is
    /// required for a usable global shortcut).
    func update(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        installHandlerIfNeeded()

        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }

        let carbonModifiers = Self.carbonModifiers(from: modifiers)
        guard carbonModifiers != 0 else { return }

        let hotKeyID = EventHotKeyID(signature: signature, id: 1)
        RegisterEventHotKey(
            UInt32(keyCode),
            carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef)
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            standupHotKeyCallback,
            1,
            &spec,
            nil,
            &eventHandler)
        handlerInstalled = true
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        return modifiers
    }
}
