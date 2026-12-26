import AppKit
import Carbon
import DouhuaBarCore

enum HotkeySlot: UInt32, CaseIterable {
    case commandBar = 1
    case toggleHidden = 2
    case toggleFloatingBar = 3
    case toggleOrganize = 4
    case toggleFocusMode = 5
}

/// Registers system-wide Carbon hotkeys without requiring Input Monitoring permissions.
@MainActor
final class GlobalHotkeyManager {
    private var hotKeyRefs: [HotkeySlot: EventHotKeyRef] = [:]
    private var registeredCombos: [HotkeySlot: ShortcutKeyCombo] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private var handlers: [HotkeySlot: @MainActor () -> Void] = [:]
    private(set) var failedSlots: Set<HotkeySlot> = []

    private nonisolated let signature: OSType = 0x44484252 // 'DHBR'

    init() {
        installHandlerIfNeeded()
    }

    func updateShortcuts(
        commandBar: ShortcutKeyCombo,
        toggleHidden: ShortcutKeyCombo,
        toggleFloatingBar: ShortcutKeyCombo,
        toggleOrganize: ShortcutKeyCombo,
        toggleFocusMode: ShortcutKeyCombo,
        onCommandBar: @escaping @MainActor () -> Void,
        onToggleHidden: @escaping @MainActor () -> Void,
        onToggleFloatingBar: @escaping @MainActor () -> Void,
        onToggleOrganize: @escaping @MainActor () -> Void,
        onToggleFocusMode: @escaping @MainActor () -> Void
    ) {
        installHandlerIfNeeded()
        handlers[.commandBar] = onCommandBar
        handlers[.toggleHidden] = onToggleHidden
        handlers[.toggleFloatingBar] = onToggleFloatingBar
        handlers[.toggleOrganize] = onToggleOrganize
        handlers[.toggleFocusMode] = onToggleFocusMode

        register(slot: .commandBar, combo: commandBar)
        register(slot: .toggleHidden, combo: toggleHidden)
        register(slot: .toggleFloatingBar, combo: toggleFloatingBar)
        register(slot: .toggleOrganize, combo: toggleOrganize)
        register(slot: .toggleFocusMode, combo: toggleFocusMode)
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        registeredCombos.removeAll()
        failedSlots.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func register(slot: HotkeySlot, combo: ShortcutKeyCombo) {
        if registeredCombos[slot] == combo && (combo.isDisabled || hotKeyRefs[slot] != nil) {
            return
        }
        failedSlots.remove(slot)
        if let existing = hotKeyRefs[slot] {
            UnregisterEventHotKey(existing)
            hotKeyRefs.removeValue(forKey: slot)
        }
        registeredCombos[slot] = combo

        guard !combo.isDisabled else { return }

        let hotKeyID = EventHotKeyID(signature: signature, id: slot.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[slot] = ref
        } else {
            failedSlots.insert(slot)
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef, let userData else { return noErr }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr else { return noErr }

            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            guard hotKeyID.signature == manager.signature else { return noErr }
            let rawID = hotKeyID.id
            Task { @MainActor in
                manager.dispatch(slotRawValue: rawID)
            }
            return noErr
        }

        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &handlerRef
        )
        if status == noErr {
            self.eventHandlerRef = handlerRef
        }
    }

    private func dispatch(slotRawValue: UInt32) {
        guard let slot = HotkeySlot(rawValue: slotRawValue) else { return }
        handlers[slot]?()
    }
}
