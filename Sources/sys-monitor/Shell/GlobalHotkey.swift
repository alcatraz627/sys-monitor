import AppKit
import Carbon.HIToolbox

/// The keys offered for opening the panel from any app.
public enum PanelHotkey: String, CaseIterable, Sendable {
    case optionCommandM = "⌥⌘M", controlOptionM = "⌃⌥M", controlOptionSpace = "⌃⌥Space", none = "None"

    fileprivate var key: (code: Int, modifiers: Int)? {
        switch self {
        case .optionCommandM:     return (kVK_ANSI_M, cmdKey | optionKey)
        case .controlOptionM:     return (kVK_ANSI_M, controlKey | optionKey)
        case .controlOptionSpace: return (kVK_Space, controlKey | optionKey)
        case .none:               return nil
        }
    }
}

/// A single system-wide hotkey that toggles the panel from any
/// app. Uses Carbon's `RegisterEventHotKey` — the one hotkey mechanism that
/// needs NO Accessibility permission (a CGEventTap or a global NSEvent monitor
/// both do), which keeps the app zero-permission for its core function.
@MainActor
final class GlobalHotkey {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let onFire: () -> Void

    init(onFire: @escaping () -> Void) { self.onFire = onFire }

    /// Take the key, letting go of any earlier one. False when macOS refuses,
    /// which is what happens when another app already holds it. Carbon hot-key
    /// events arrive on the main run loop, so firing is already main-thread.
    @discardableResult
    func register(_ choice: PanelHotkey) -> Bool {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        guard let key = choice.key else { return true }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x53_4D_4B_31 /* 'SMK1' */), id: 1)
        return RegisterEventHotKey(UInt32(key.code), UInt32(key.modifiers), id, GetApplicationEventTarget(),
                                   OptionBits(kEventHotKeyExclusive), &hotKeyRef) == noErr
    }

    private func installHandler() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { me.onFire() }   // already on the main thread
            return noErr
        }, 1, &spec, selfPtr, &eventHandler)
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
