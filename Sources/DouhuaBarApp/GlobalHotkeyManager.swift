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
    private var itemHotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var itemCanonicalIDByRawID: [UInt32: String] = [:]
    private var registeredItemHotkeys: [String: ShortcutKeyCombo] = [:]
    private var nextDynamicID: UInt32 = 1000
    private var eventHandlerRef: EventHandlerRef?
    private var handlers: [HotkeySlot: @MainActor () -> Void] = [:]
    private var itemHotkeyHandler: (@MainActor (String) -> Void)?
    private var recordingSuspensionTokens = Set<UUID>()
    private(set) var failedSlots: Set<HotkeySlot> = []
    private(set) var failedItemCanonicalIDs: Set<String> = []

    private nonisolated let signature: OSType = 0x44484252 // 'DHBR'

    init() {
        installHandlerIfNeeded()
    }

    func beginRecordingSuspension() -> UUID {
        let token = UUID()
        let wasEmpty = recordingSuspensionTokens.isEmpty
        recordingSuspensionTokens.insert(token)
        if wasEmpty {
            for (_, ref) in hotKeyRefs {
                UnregisterEventHotKey(ref)
            }
            hotKeyRefs.removeAll()
            for (_, ref) in itemHotKeyRefs {
                UnregisterEventHotKey(ref)
            }
            itemHotKeyRefs.removeAll()
            itemCanonicalIDByRawID.removeAll()
        }
        return token
    }

    func endRecordingSuspension(_ token: UUID) {
        guard recordingSuspensionTokens.remove(token) != nil else { return }
        guard recordingSuspensionTokens.isEmpty else { return }
        installHandlerIfNeeded()
        let savedSlots = registeredCombos
        registeredCombos.removeAll()
        for (slot, combo) in savedSlots {
            register(slot: slot, combo: combo)
        }
        let savedItems = registeredItemHotkeys
        registeredItemHotkeys.removeAll()
        if let handler = itemHotkeyHandler {
            updateItemHotkeys(savedItems, onTrigger: handler)
        }
    }

    func updateItemHotkeys(
        _ bindings: [String: ShortcutKeyCombo],
        onTrigger: @escaping @MainActor (String) -> Void
    ) {
        installHandlerIfNeeded()
        itemHotkeyHandler = onTrigger
        let filtered = bindings.filter { !$0.value.isDisabled }
        if filtered == registeredItemHotkeys && (!recordingSuspensionTokens.isEmpty || !itemHotKeyRefs.isEmpty || filtered.isEmpty) {
            return
        }
        for (_, ref) in itemHotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        itemHotKeyRefs.removeAll()
        itemCanonicalIDByRawID.removeAll()
        failedItemCanonicalIDs.removeAll()
        registeredItemHotkeys = filtered

        guard recordingSuspensionTokens.isEmpty else { return }

        for canonicalID in filtered.keys.sorted() {
            guard let combo = filtered[canonicalID] else { continue }
            let rawID = nextDynamicID
            nextDynamicID &+= 1
            if nextDynamicID < 1000 { nextDynamicID = 1000 }
            let hotKeyID = EventHotKeyID(signature: signature, id: rawID)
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
                itemHotKeyRefs[rawID] = ref
                itemCanonicalIDByRawID[rawID] = canonicalID
            } else {
                failedItemCanonicalIDs.insert(canonicalID)
            }
        }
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
        recordingSuspensionTokens.removeAll()
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        registeredCombos.removeAll()
        for (_, ref) in itemHotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        itemHotKeyRefs.removeAll()
        itemCanonicalIDByRawID.removeAll()
        registeredItemHotkeys.removeAll()
        failedSlots.removeAll()
        failedItemCanonicalIDs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func register(slot: HotkeySlot, combo: ShortcutKeyCombo) {
        if registeredCombos[slot] == combo && (!recordingSuspensionTokens.isEmpty || combo.isDisabled || hotKeyRefs[slot] != nil) {
            return
        }
        failedSlots.remove(slot)
        if let existing = hotKeyRefs[slot] {
            UnregisterEventHotKey(existing)
            hotKeyRefs.removeValue(forKey: slot)
        }
        registeredCombos[slot] = combo

        guard recordingSuspensionTokens.isEmpty, !combo.isDisabled else { return }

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
        if let slot = HotkeySlot(rawValue: slotRawValue) {
            handlers[slot]?()
        } else if let canonicalID = itemCanonicalIDByRawID[slotRawValue] {
            itemHotkeyHandler?(canonicalID)
        }
    }
}
