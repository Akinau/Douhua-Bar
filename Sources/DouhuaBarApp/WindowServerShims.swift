import CoreGraphics
import Darwin

/// Safe dynamic loader for SkyLight / CoreGraphics WindowServer menu bar queries
/// (`CGSGetProcessMenuBarWindowList`, `CGSGetWindowCount`, `CGSMainConnectionID`).
/// Falls back cleanly to public `CGWindowListCopyWindowInfo` whenever symbols are unavailable.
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

    private struct ResolvedSymbols: @unchecked Sendable {
        let mainConnectionID: CGSMainConnectionIDFn?
        let getWindowCount: CGSGetWindowCountFn?
        let getProcessMenuBarWindowList: CGSGetProcessMenuBarWindowListFn?

        var isAvailable: Bool {
            mainConnectionID != nil && getWindowCount != nil && getProcessMenuBarWindowList != nil
        }
    }

    private static let symbols: ResolvedSymbols = {
        let skyLightHandle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT

        func resolveSymbol<T>(_ name: String, as type: T.Type) -> T? {
            if let skyLightHandle, let sym = dlsym(skyLightHandle, name) {
                return unsafeBitCast(sym, to: T.self)
            }
            if let sym = dlsym(defaultHandle, name) {
                return unsafeBitCast(sym, to: T.self)
            }
            return nil
        }

        return ResolvedSymbols(
            mainConnectionID: resolveSymbol("CGSMainConnectionID", as: CGSMainConnectionIDFn.self),
            getWindowCount: resolveSymbol("CGSGetWindowCount", as: CGSGetWindowCountFn.self),
            getProcessMenuBarWindowList: resolveSymbol("CGSGetProcessMenuBarWindowList", as: CGSGetProcessMenuBarWindowListFn.self)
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
}
