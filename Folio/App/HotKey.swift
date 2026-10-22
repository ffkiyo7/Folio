import AppKit
import Carbon.HIToolbox

/// A key with modifiers, as Carbon's hot key API takes it. Stored as "keyCode:modifiers:key".
struct KeyCombo: Equatable {
    var keyCode: UInt32
    /// Carbon modifier flags (cmdKey, optionKey, controlKey, shiftKey).
    var modifiers: UInt32
    /// What the key shows in Settings ("Space", "K", "F5").
    var key: String

    static let storageKey = "hotKey"
    static let `default` = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), key: "Space")

    /// The stored combo; nil when the shortcut is turned off.
    static var current: KeyCombo? {
        guard let raw = UserDefaults.standard.string(forKey: storageKey) else { return .default }
        return KeyCombo(raw)
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    init?(_ raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let code = UInt32(parts[0]), let mods = UInt32(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: mods, key: parts[2])
    }

    var rawValue: String { "\(keyCode):\(modifiers):\(key)" }

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + " " + key
    }

    /// From a key press in the recorder. Needs ⌘, ⌥ or ⌃ unless it is a function key.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        let code = Int(event.keyCode)
        let named = Self.names[code]
        let isFunctionKey = named?.hasPrefix("F") == true && named != "F"
        guard mods & UInt32(cmdKey | optionKey | controlKey) != 0 || isFunctionKey else { return nil }
        let key = named ?? (event.charactersIgnoringModifiers ?? "").uppercased()
        guard !key.isEmpty else { return nil }
        self.init(keyCode: UInt32(code), modifiers: mods, key: key)
    }

    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]
}

/// One system-wide shortcut through Carbon `RegisterEventHotKey`; pressing it runs `handler` on the main thread.
final class HotKey {
    static let shared = HotKey()

    var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var installed = false

    /// Registers `combo` in place of the previous one; nil unregisters. Returns false if the system refused it
    /// (another app holds the same shortcut).
    @discardableResult
    func register(_ combo: KeyCombo?) -> Bool {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        guard let combo else { return true }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x464F4C49), id: 1) // "FOLI"
        return RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    /// Registers the shortcut stored in Settings.
    func registerStored() {
        register(KeyCombo.current)
    }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyCallback, 1, &spec, nil, nil)
    }

    fileprivate func fire() { handler?() }
}

private nonisolated func hotKeyCallback(_ next: EventHandlerCallRef?, _ event: EventRef?, _ data: UnsafeMutableRawPointer?) -> OSStatus {
    DispatchQueue.main.async {
        MainActor.assumeIsolated { HotKey.shared.fire() }
    }
    return noErr
}
