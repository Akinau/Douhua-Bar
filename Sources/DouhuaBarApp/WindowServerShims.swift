import AppKit
import CoreGraphics
import Darwin

/// Identifies synthetic mouse/keyboard events synthesized by Douhua Bar so global event monitors
/// (hover, scroll, empty-area click, clock bridge) ignore them and never self-trigger.
enum SyntheticEventTag {
    /// FourCC `'DHUA'`
    nonisolated static let userData: Int64 = 0x44485541

    nonisolated static func tag(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: userData)
    }

    nonisolated static func isDouhuaSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == userData
    }

    static func isDouhuaSynthetic(_ event: NSEvent) -> Bool {
        event.cgEvent.map { isDouhuaSynthetic($0) } ?? false
    }
}

/// Safe dynamic loader for SkyLight / CoreGraphics / HIServices / HIToolbox helpers.
/// Falls back cleanly to public APIs whenever private symbols are unavailable.
enum WindowServerBridge {
    private typealias CGSMainConnectionIDFn = @convention(c) () -> Int32
    private typealias CGSGetWindowCountFn = @convention(c) (Int32, Int32, UnsafeMutablePointer<Int32>) -> CGError
    private typealias CGSGetProcessMenuBarWindowListFn = @convention(c) (
        Int32,
        Int32,
        Int32,
        UnsafeMutablePointer<UInt32>,
        UnsafeMutablePointer<Int32>
    ) -> CGError
    private typealias GetProcessForPIDFn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private typealias CGSEventIsAppUnresponsiveFn = @convention(c) (Int32, UnsafeRawPointer) -> Bool
    private typealias CGEventSetWindowLocationFn = @convention(c) (CGEvent, CGPoint) -> Void
    private typealias SLEventPostToPidFn = @convention(c) (pid_t, CGEvent) -> CGError
    private typealias CGSSetWindowTagsFn = @convention(c) (Int32, UInt32, UnsafePointer<Int32>, Int32) -> CGError
    private typealias CGSCopyActiveMenuBarDisplayIdentifierFn = @convention(c) (Int32) -> Unmanaged<CFString>?
    private typealias HIMenuBarRequestVisibilityFn = @convention(c) (Bool, Double) -> Void

    private struct ResolvedSymbols: @unchecked Sendable {
        let mainConnectionID: CGSMainConnectionIDFn?
        let getWindowCount: CGSGetWindowCountFn?
        let getProcessMenuBarWindowList: CGSGetProcessMenuBarWindowListFn?
        let getProcessForPID: GetProcessForPIDFn?
        let eventIsAppUnresponsive: CGSEventIsAppUnresponsiveFn?
        let setWindowLocation: CGEventSetWindowLocationFn?
        let slEventPostToPid: SLEventPostToPidFn?
        let setWindowTags: CGSSetWindowTagsFn?
        let copyActiveMenuBarDisplayIdentifier: CGSCopyActiveMenuBarDisplayIdentifierFn?
        let hiMenuBarRequestVisibility: HIMenuBarRequestVisibilityFn?

        var isAvailable: Bool {
            mainConnectionID != nil && getWindowCount != nil && getProcessMenuBarWindowList != nil
        }
    }

    private static let symbols: ResolvedSymbols = {
        let skyLightHandle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        let hiServicesHandle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_LAZY)
        let hiToolboxHandle = dlopen("/System/Library/Frameworks/Carbon.framework/Frameworks/HIToolbox.framework/HIToolbox", RTLD_LAZY)
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT

        func resolveSymbol<T>(_ names: [String], handles: [UnsafeMutableRawPointer?], as type: T.Type) -> T? {
            for name in names {
                for handle in handles {
                    if let handle, let sym = dlsym(handle, name) {
                        return unsafeBitCast(sym, to: T.self)
                    }
                }
                if let sym = dlsym(defaultHandle, name) {
                    return unsafeBitCast(sym, to: T.self)
                }
            }
            return nil
        }

        let allHandles = [skyLightHandle, hiServicesHandle, hiToolboxHandle]
        return ResolvedSymbols(
            mainConnectionID: resolveSymbol(["CGSMainConnectionID", "SLSMainConnectionID"], handles: allHandles, as: CGSMainConnectionIDFn.self),
            getWindowCount: resolveSymbol(["CGSGetWindowCount", "SLSGetWindowCount"], handles: allHandles, as: CGSGetWindowCountFn.self),
            getProcessMenuBarWindowList: resolveSymbol(["CGSGetProcessMenuBarWindowList", "SLSGetProcessMenuBarWindowList"], handles: allHandles, as: CGSGetProcessMenuBarWindowListFn.self),
            getProcessForPID: resolveSymbol(["GetProcessForPID", "_GetProcessForPID"], handles: [hiServicesHandle, hiToolboxHandle], as: GetProcessForPIDFn.self),
            eventIsAppUnresponsive: resolveSymbol(["CGSEventIsAppUnresponsive", "_CGSEventIsAppUnresponsive", "SLSEventIsAppUnresponsive"], handles: [skyLightHandle], as: CGSEventIsAppUnresponsiveFn.self),
            setWindowLocation: resolveSymbol(["CGEventSetWindowLocation", "SLEventSetWindowLocation"], handles: [skyLightHandle], as: CGEventSetWindowLocationFn.self),
            slEventPostToPid: resolveSymbol(["SLEventPostToPid"], handles: [skyLightHandle], as: SLEventPostToPidFn.self),
            setWindowTags: resolveSymbol(["CGSSetWindowTags", "_CGSSetWindowTags", "SLSSetWindowTags"], handles: [skyLightHandle], as: CGSSetWindowTagsFn.self),
            copyActiveMenuBarDisplayIdentifier: resolveSymbol(["CGSCopyActiveMenuBarDisplayIdentifier", "_CGSCopyActiveMenuBarDisplayIdentifier", "SLSCopyActiveMenuBarDisplayIdentifier"], handles: [skyLightHandle], as: CGSCopyActiveMenuBarDisplayIdentifierFn.self),
            hiMenuBarRequestVisibility: resolveSymbol(["_HIMenuBarRequestVisibility", "HIMenuBarRequestVisibility"], handles: [hiToolboxHandle], as: HIMenuBarRequestVisibilityFn.self)
        )
    }()

    static var isAvailable: Bool {
        symbols.isAvailable
    }

    /// Queries WindowServer directly for menu bar window IDs, or returns `nil` if CGS symbols are unavailable.
    static func fetchMenuBarWindowIDs() -> [UInt32]? {
        guard let mainCIDFn = symbols.mainConnectionID,
              let countFn = symbols.getWindowCount,
              let listFn = symbols.getProcessMenuBarWindowList else {
            return nil
        }

        let cid = mainCIDFn()
        var totalCount: Int32 = 0
        _ = countFn(cid, 0, &totalCount)
        let capacity = Int32(max(Int(totalCount), 4096))

        var list = [UInt32](repeating: 0, count: Int(capacity))
        var outCount: Int32 = 0
        let err = listFn(cid, 0, capacity, &list, &outCount)
        guard err == .success, outCount > 0 else { return [] }
        return list.prefix(Int(outCount)).filter { $0 > 0 }
    }

    /// O(1) WindowServer unresponsive-process precheck before making cross-process AX IPC calls.
    static func isProcessUnresponsive(pid: pid_t) -> Bool {
        guard pid > 0, pid != getpid(),
              let mainCIDFn = symbols.mainConnectionID,
              let psnFn = symbols.getProcessForPID,
              let unresponsiveFn = symbols.eventIsAppUnresponsive else {
            return false
        }
        var psn: (UInt32, UInt32) = (0, 0)
        return withUnsafeMutableBytes(of: &psn) { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            guard psnFn(pid, base) == 0 else { return false }
            return unresponsiveFn(mainCIDFn(), UnsafeRawPointer(base))
        }
    }

    /// Posts a tagged mouse event directly to `targetPID` with window-local coordinates (no hardware cursor warp).
    static func postWindowLocalMouseEvent(
        _ event: CGEvent,
        windowLocalPoint: CGPoint,
        targetPID: pid_t
    ) -> Bool {
        guard targetPID > 0 else { return false }
        SyntheticEventTag.tag(event)
        symbols.setWindowLocation?(event, windowLocalPoint)
        if let postFn = symbols.slEventPostToPid {
            return postFn(targetPID, event) == .success
        }
        event.postToPid(targetPID)
        return true
    }

    /// Applies the SkyLight Sticky tag (`kCGSStickyTagBit = 1 << 11`) so visibility cover windows never flash across Spaces.
    @discardableResult
    static func applyStickyWindowTag(windowNumber: Int) -> Bool {
        guard windowNumber > 0,
              let mainCIDFn = symbols.mainConnectionID,
              let tagFn = symbols.setWindowTags else {
            return false
        }
        let tags: [Int32] = [1 << 11, 0]
        return tagFn(mainCIDFn(), UInt32(windowNumber), tags, 64) == .success
    }

    static func activeMenuBarDisplayUUID() -> String? {
        guard let mainCIDFn = symbols.mainConnectionID,
              let copyFn = symbols.copyActiveMenuBarDisplayIdentifier,
              let retained = copyFn(mainCIDFn()) else {
            return nil
        }
        return retained.takeRetainedValue() as String
    }

    /// Smoothly reveals an auto-hidden or fullscreen menu bar via HIToolbox when the user triggers expansion by hotkey.
    static func requestAutoHiddenMenuBarVisibilityIfNeeded(durationSeconds: Double = 0.25) {
        symbols.hiMenuBarRequestVisibility?(true, durationSeconds)
    }
}
