import AppKit
import ApplicationServices
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import DouhuaBarCore

private struct DiskGlyphMeta: Codable, Sendable {
    let filename: String
    let width: Double
    let height: Double
    let isTemplate: Bool
    var lastSeenAtEpoch: Double?
}

private struct AXScanTarget: Sendable {
    let pid: Int32
    let isMenuBarAgent: Bool
}

private struct RawWindowSnapshot: Sendable {
    let windowID: UInt32
    let pid: Int32
    let layer: Int
    let ownerName: String
    let windowName: String
    let bounds: CGRect
    let bundleIdentifier: String
}

private struct AXMenuBarChildSendable: Sendable {
    let elementBox: AXElementBox
    let title: String
    let description: String
    let value: String
    let identifier: String
    let subrole: String
    let frame: CGRect
}

private struct AXExtrasScanResult: Sendable {
    let children: [AXMenuBarChildSendable]
    let overflowFrames: [CGRect]
    let overflowButtonElement: AXElementBox?
    let overflowIsExpanded: Bool
    let liveActivityIsExpanded: Bool
}

private struct DiskHydrationItem: @unchecked Sendable {
    let canonicalID: String
    let cgImage: CGImage
    let width: Double
    let height: Double
    let isTemplate: Bool
    let pixelHash: UInt64
}

private struct SendableCFArray: @unchecked Sendable {
    let array: CFArray
}

private struct BatchedAXLeafAttributes {
    let role: String
    let subrole: String
    let identifier: String
    let origin: CGPoint?
    let size: CGSize?
    let title: String
    let description: String
    let value: String
}

private final class MenuBarAXScanner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.douhuabar.ax.scanner", qos: .userInitiated)
    private var axAppElementCache: [Int32: AXUIElement] = [:]
    private var responsivenessLedger = ProcessResponsivenessLedger()

    func runOffMain<T: Sendable>(_ work: @Sendable @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }

    func invalidate(pid: Int32? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            if let pid {
                self.axAppElementCache.removeValue(forKey: pid)
            } else {
                self.axAppElementCache.removeAll()
            }
        }
    }

    func invalidate(pids: Set<Int32>) {
        queue.async { [weak self] in
            guard let self else { return }
            for pid in pids {
                self.axAppElementCache.removeValue(forKey: pid)
            }
        }
    }

    func readRawWindowsAndExtras(
        targets: [AXScanTarget],
        onlyPIDs: Set<Int32>?,
        ownWindowNumbers: Set<UInt32>,
        myPID: Int32,
        myBundleID: String?,
        alwaysScannedBundleCheck: Set<Int32>,
        knownOrSavedPIDs: Set<Int32>,
        emptySkipPIDs: Set<Int32>,
        screenQuartzFrames: [CGRect]
    ) async -> (serverIDs: Set<UInt32>, rawWindows: [RawWindowSnapshot], extrasByPID: [Int32: AXExtrasScanResult]) {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: ([], [], [:]))
                    return
                }
                let result = self.readRawWindowsAndExtrasSync(
                    targets: targets,
                    onlyPIDs: onlyPIDs,
                    ownWindowNumbers: ownWindowNumbers,
                    myPID: myPID,
                    myBundleID: myBundleID,
                    alwaysScannedBundleCheck: alwaysScannedBundleCheck,
                    knownOrSavedPIDs: knownOrSavedPIDs,
                    emptySkipPIDs: emptySkipPIDs,
                    screenQuartzFrames: screenQuartzFrames
                )
                continuation.resume(returning: result)
            }
        }
    }

    private func readRawWindowsAndExtrasSync(
        targets: [AXScanTarget],
        onlyPIDs: Set<Int32>?,
        ownWindowNumbers: Set<UInt32>,
        myPID: Int32,
        myBundleID: String?,
        alwaysScannedBundleCheck: Set<Int32>,
        knownOrSavedPIDs: Set<Int32>,
        emptySkipPIDs: Set<Int32>,
        screenQuartzFrames: [CGRect]
    ) -> (serverIDs: Set<UInt32>, rawWindows: [RawWindowSnapshot], extrasByPID: [Int32: AXExtrasScanResult]) {
        let merged = MenuBarCatalogService.mergedMenuBarRawWindows()
        var snapshots: [RawWindowSnapshot] = []
        snapshots.reserveCapacity(merged.windows.count)

        for dict in merged.windows {
            guard let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let winNum = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  winNum > 0,
                  !ownWindowNumbers.contains(winNum) else { continue }
            let pid = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            guard pid > 0, pid != myPID else { continue }
            if let onlyPIDs, !onlyPIDs.contains(pid) { continue }
            let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? "Unknown"
            let windowName = (dict[kCGWindowName as String] as? String) ?? ""
            let bundleID = RunningAppCache.bundleID(forPID: pid) ?? "pid.\(ownerName.lowercased())"
            if let myBundleID, bundleID == myBundleID { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { continue }
            snapshots.append(
                RawWindowSnapshot(
                    windowID: winNum,
                    pid: pid,
                    layer: layer,
                    ownerName: ownerName,
                    windowName: windowName,
                    bounds: bounds,
                    bundleIdentifier: bundleID
                )
            )
        }

        var extrasByPID: [Int32: AXExtrasScanResult] = [:]
        if AXIsProcessTrusted() {
            let now = Date()
            var livePIDs = Set(targets.map(\.pid))
            for s in snapshots { livePIDs.insert(s.pid) }
            responsivenessLedger.prune(keepingLivePIDs: livePIDs)

            var windowPIDs = Set<Int32>()
            for s in snapshots { windowPIDs.insert(s.pid) }
            for target in targets {
                if let onlyPIDs, !onlyPIDs.contains(target.pid) { continue }
                let hasWindows = windowPIDs.contains(target.pid)
                if !alwaysScannedBundleCheck.contains(target.pid)
                    && !knownOrSavedPIDs.contains(target.pid)
                    && !hasWindows
                    && emptySkipPIDs.contains(target.pid) {
                    continue
                }
                if WindowServerBridge.isProcessUnresponsive(pid: target.pid)
                    || responsivenessLedger.isInBackoff(pid: target.pid, now: now) {
                    continue
                }
                let start = ProcessInfo.processInfo.systemUptime
                let res = readExtrasSync(
                    for: target.pid,
                    isMenuBarAgent: target.isMenuBarAgent,
                    screenQuartzFrames: screenQuartzFrames
                )
                let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
                if res.children.isEmpty && res.overflowFrames.isEmpty && elapsedMs >= 135.0 {
                    responsivenessLedger.recordFailure(pid: target.pid, now: now)
                } else {
                    responsivenessLedger.recordSuccess(pid: target.pid)
                }
                extrasByPID[target.pid] = res
            }
            for snap in snapshots where extrasByPID[snap.pid] == nil {
                if let onlyPIDs, !onlyPIDs.contains(snap.pid) { continue }
                if WindowServerBridge.isProcessUnresponsive(pid: snap.pid)
                    || responsivenessLedger.isInBackoff(pid: snap.pid, now: now) {
                    continue
                }
                let start = ProcessInfo.processInfo.systemUptime
                let res = readExtrasSync(
                    for: snap.pid,
                    isMenuBarAgent: snap.bundleIdentifier == "com.apple.MenuBarAgent",
                    screenQuartzFrames: screenQuartzFrames
                )
                let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
                if res.children.isEmpty && res.overflowFrames.isEmpty && elapsedMs >= 135.0 {
                    responsivenessLedger.recordFailure(pid: snap.pid, now: now)
                } else {
                    responsivenessLedger.recordSuccess(pid: snap.pid)
                }
                extrasByPID[snap.pid] = res
            }
        }
        return (merged.serverIDs, snapshots, extrasByPID)
    }

    private func readExtrasSync(
        for pid: Int32,
        isMenuBarAgent: Bool = false,
        screenQuartzFrames: [CGRect] = []
    ) -> AXExtrasScanResult {
        let appAX: AXUIElement
        if let cached = axAppElementCache[pid] {
            appAX = cached
        } else {
            let created = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(created, 0.15)
            axAppElementCache[pid] = created
            appAX = created
        }
        return MenuBarCatalogService.readAXExtrasMenuBarStatic(
            appAX: appAX,
            isMenuBarAgent: isMenuBarAgent,
            screenQuartzFrames: screenQuartzFrames
        )
    }

    func readExtrasBatch(for pids: [Int32]) async -> [Int32: [AXMenuBarChildSendable]] {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: [:])
                    return
                }
                let displayFrames = ScreenMenuBarBounds.activeDisplayQuartzFrames()
                var out: [Int32: [AXMenuBarChildSendable]] = [:]
                for pid in pids {
                    out[pid] = self.readExtrasSync(
                        for: pid,
                        isMenuBarAgent: false,
                        screenQuartzFrames: displayFrames
                    ).children
                }
                continuation.resume(returning: out)
            }
        }
    }
}

private struct CapturedGlyphResult: Sendable {
    let canonicalID: String
    let cgImage: CGImage
    let logicalWidth: Double
    let logicalHeight: Double
    let isTemplate: Bool
    let pixelHash: UInt64
}

private struct RGBAGlyphBuffer: Sendable {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    var bytesPerRow: Int { width * 4 }

    init?(cgImage: CGImage) {
        let w = cgImage.width
        let h = cgImage.height
        guard (1...1024).contains(w), (1...1024).contains(h) else { return nil }
        let bpr = w * 4
        var data = [UInt8](repeating: 0, count: h * bpr)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &data,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        self.width = w
        self.height = h
        self.pixels = data
    }

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

private struct OverflowGlyphMask: Sendable {
    let width: Int
    let height: Int
    let fullWidth: Int
    let fullHeight: Int
    let minX: Int
    let maxX: Int
    let minY: Int
    let maxY: Int
    let alphas: [Float]
    let fullGrid48x48: [Float]
}

private enum OverflowChevronVisualMatcher {
    @MainActor
    static func buildReferenceMasks() -> [OverflowGlyphMask] {
        var masks: [OverflowGlyphMask] = []
        let config = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .medium)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        for symbolName in ["chevron.backward.2", "chevron.forward.2"] {
            guard let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { continue }
            for scale in [1.0, 2.0] {
                let drawW = max(8.0, ceil(img.size.width * scale))
                let drawH = max(8.0, ceil(img.size.height * scale))
                let pad = 4
                let cw = Int(drawW) + pad * 2
                let ch = Int(drawH) + pad * 2
                guard let ctx = CGContext(
                    data: nil,
                    width: cw,
                    height: ch,
                    bitsPerComponent: 8,
                    bytesPerRow: cw * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { continue }

                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                img.draw(
                    in: NSRect(x: CGFloat(pad), y: CGFloat(pad), width: drawW, height: drawH),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1.0
                )
                NSGraphicsContext.restoreGraphicsState()

                if let cg = ctx.makeImage(),
                   let buf = RGBAGlyphBuffer(cgImage: cg),
                   let mask = extractGlyphMask(from: buf, requireAchromatic: false) {
                    masks.append(mask)
                }
            }
        }
        return masks
    }

    nonisolated static func extractGlyphMask(from buf: RGBAGlyphBuffer, requireAchromatic: Bool) -> OverflowGlyphMask? {
        let w = buf.width
        let h = buf.height
        guard (1...1024).contains(w), (1...1024).contains(h) else { return nil }
        let bytesPerRow = buf.bytesPerRow
        let pixels = buf.pixels

        var maxAlpha: UInt8 = 0
        for idx in stride(from: 3, to: pixels.count, by: 4) {
            if pixels[idx] > maxAlpha { maxAlpha = pixels[idx] }
        }
        guard maxAlpha >= 16 else { return nil }

        let alphaThreshold = Double(maxAlpha) * 0.12
        var minX = w
        var maxX = -1
        var minY = h
        var maxY = -1
        var fgCount = 0

        for y in 0..<h {
            for x in 0..<w {
                let i = y * bytesPerRow + x * 4
                let a = pixels[i + 3]
                guard Double(a) > alphaThreshold else { continue }
                if requireAchromatic {
                    let r = pixels[i]
                    let g = pixels[i + 1]
                    let b = pixels[i + 2]
                    let maxC = max(r, max(g, b))
                    let minC = min(r, min(g, b))
                    if Double(maxC - minC) > max(3.0, Double(a) * 0.04) {
                        return nil
                    }
                }
                fgCount += 1
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }

        let gw = maxX - minX + 1
        let gh = maxY - minY + 1
        guard fgCount > 0, gw >= 4, gh >= 8, Double(fgCount) / Double(w * h) < 0.75 else {
            return nil
        }

        var alphas = [Float](repeating: 0, count: gw * gh)
        let norm = Float(maxAlpha)
        for y in 0..<gh {
            for x in 0..<gw {
                let srcIdx = (minY + y) * bytesPerRow + (minX + x) * 4 + 3
                alphas[y * gw + x] = Float(pixels[srcIdx]) / norm
            }
        }

        let fullGrid = resample48x48(alphas: alphas, width: gw, height: gh)
        return OverflowGlyphMask(
            width: gw,
            height: gh,
            fullWidth: w,
            fullHeight: h,
            minX: minX,
            maxX: maxX,
            minY: minY,
            maxY: maxY,
            alphas: alphas,
            fullGrid48x48: fullGrid
        )
    }

    nonisolated static func extractGlyphMask(from cgImage: CGImage, requireAchromatic: Bool) -> OverflowGlyphMask? {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else { return nil }
        return extractGlyphMask(from: buf, requireAchromatic: requireAchromatic)
    }

    nonisolated private static func resample48x48(
        alphas: [Float],
        width: Int,
        height: Int,
        startX: Int = 0,
        endX: Int? = nil
    ) -> [Float] {
        let sx0 = max(0, startX)
        let sx1 = min(width, endX ?? width)
        let sliceW = max(1, sx1 - sx0)
        let sliceH = max(1, height)
        let outSize = 48
        var out = [Float](repeating: 0, count: outSize * outSize)

        for oy in 0..<outSize {
            let fy = sliceH > 1 ? (Double(oy) / Double(outSize - 1)) * Double(sliceH - 1) : 0.0
            let y0 = min(sliceH - 1, max(0, Int(floor(fy))))
            let y1 = min(sliceH - 1, y0 + 1)
            let ty = Float(fy - Double(y0))

            for ox in 0..<outSize {
                let fx = sliceW > 1 ? Double(sx0) + (Double(ox) / Double(outSize - 1)) * Double(sliceW - 1) : Double(sx0)
                let x0 = min(sx1 - 1, max(sx0, Int(floor(fx))))
                let x1 = min(sx1 - 1, x0 + 1)
                let tx = Float(fx - Double(x0))

                let a00 = alphas[y0 * width + x0]
                let a10 = alphas[y0 * width + x1]
                let a01 = alphas[y1 * width + x0]
                let a11 = alphas[y1 * width + x1]

                let top = a00 + (a10 - a00) * tx
                let bot = a01 + (a11 - a01) * tx
                out[oy * outSize + ox] = top + (bot - top) * ty
            }
        }
        return out
    }

    nonisolated private static func weightedIoU(_ a: [Float], _ b: [Float]) -> Float {
        var minSum: Float = 0
        var maxSum: Float = 0
        for i in 0..<a.count {
            minSum += min(a[i], b[i])
            maxSum += max(a[i], b[i])
        }
        return maxSum > 0 ? (minSum / maxSum) : 0
    }

    nonisolated static func isOverflowChevronBuffer(_ buf: RGBAGlyphBuffer, references: [OverflowGlyphMask]) -> Bool {
        guard !references.isEmpty,
              let cand = extractGlyphMask(from: buf, requireAchromatic: true) else {
            return false
        }
        let candAspect = Double(cand.width) / Double(cand.height)
        let candGrid = cand.fullGrid48x48

        for ref in references {
            let refAspect = Double(ref.width) / Double(ref.height)
            let ratio = candAspect / max(0.01, refAspect)

            if abs(ratio - 1.0) <= 0.10 {
                if weightedIoU(candGrid, ref.fullGrid48x48) >= 0.94 {
                    return true
                }
            } else if ratio >= 0.55 && ratio < 0.98 && cand.minY > 0 && cand.maxY < cand.fullHeight - 1 {
                let clippedW = max(2, min(ref.width, Int((ratio * Double(ref.width)).rounded())))
                if cand.maxX >= cand.fullWidth - 1 {
                    let refLeft = resample48x48(alphas: ref.alphas, width: ref.width, height: ref.height, startX: 0, endX: clippedW)
                    if weightedIoU(candGrid, refLeft) >= 0.94 { return true }
                }
                if cand.minX <= 0 {
                    let refRight = resample48x48(alphas: ref.alphas, width: ref.width, height: ref.height, startX: ref.width - clippedW, endX: ref.width)
                    if weightedIoU(candGrid, refRight) >= 0.94 { return true }
                }
            }
        }
        return false
    }

    nonisolated static func isOverflowChevronImage(_ cgImage: CGImage, references: [OverflowGlyphMask]) -> Bool {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else { return false }
        return isOverflowChevronBuffer(buf, references: references)
    }
}

@MainActor
final class MenuBarCatalogService {
    private(set) var axElementsBySnapshotID: [String: AXUIElement] = [:]
    private(set) var snapshotCacheByCanonicalID: [String: NSImage] = [:]
    private(set) var lastScanSawOverflowIndicator: Bool = false
    private(set) var lastOverflowIsExpanded: Bool = false
    private(set) var lastOverflowButtonElement: AXUIElement?
    private(set) var lastOverflowIndicatorMinX: Double?
    private(set) var lastOverflowIndicatorFrames: [CGRect] = []
    private(set) var lastObservedClockFrames: [CGRect] = []
    private(set) var lastObservedControlCenterFrames: [CGRect] = []
    private(set) var lastLiveActivityFrames: [CGRect] = []
    private var glyphFingerprintsByCanonicalID: [String: [UInt8]] = [:]
    private var pendingVisualBadgeUpdatedIDs: Set<String> = []
    private var lastCapturedAspectByCanonicalID: [String: Double] = [:]
    var visualBadgeDiffThresholdPercent: Double? = nil

    func consumeVisuallyUpdatedCanonicalIDs() -> Set<String> {
        let out = pendingVisualBadgeUpdatedIDs
        pendingVisualBadgeUpdatedIDs.removeAll()
        return out
    }

    private nonisolated static func downsampleRGBA16x16(cgImage: CGImage) -> [UInt8]? {
        let dim = GlyphPixelDiffDetector.sampleDimension
        var buf = [UInt8](repeating: 0, count: GlyphPixelDiffDetector.expectedByteCount)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))
        return buf
    }
    private(set) var lastLiveActivityIsExpanded: Bool = false
    private var lastLiveActivitySignature: String = ""
    private var liveActivityTransitionUntil: Date = .distantPast
    private let liveActivityTransitionCooldown: TimeInterval = 1.2
    var isLiveActivityTransitioning: Bool { Date() < liveActivityTransitionUntil }
    private var hidingTransitionCooldownUntil: Date = .distantPast
    var isHidingLayoutTransitioning: Bool { Date() < hidingTransitionCooldownUntil }
    func recordHidingLayoutTransition(cooldownSeconds: TimeInterval = 0.92) {
        let target = Date().addingTimeInterval(max(0.1, cooldownSeconds))
        if target > hidingTransitionCooldownUntil {
            hidingTransitionCooldownUntil = target
        }
        _ = captureGenerationGate.advance()
    }
    var currentL10n: L10n = L10n(language: .system)
    var onDiskCacheHydrated: (() -> Void)?
    var onSnapshotsUpdated: (() -> Void)?
    private var appIconCache: [String: NSImage] = [:]
    private var previousSignatures: [String: String] = [:]
    private var lastUpdateTriggerAt: [String: Date] = [:]
    private var lastCapturedAtByCanonicalID: [String: Date] = [:]
    private let dynamicRecaptureMinInterval: TimeInterval = 45.0
    /// Normalized visual-state signature (numeric telemetry stripped + 4pt width bucket) at last capture.
    /// Prevents live counters (e.g. iStat Menus network speed, clock seconds) from triggering ScreenCaptureKit
    /// every few seconds while still refreshing when real state or width changes.
    private var lastCapturedSignatureByCanonicalID: [String: String] = [:]
    private var pendingSignatureByCanonicalID: [String: String] = [:]
    /// Canonical IDs whose cached glyph was retained as a non-blank fallback after app termination,
    /// but must be recaptured as soon as the relaunched app's icon appears onscreen.
    private var staleGlyphCanonicalIDs: Set<String> = []

    static func visualSignature(of item: MenuBarItemSnapshot) -> String {
        MenuBarVisualSignatureNormalizer.normalizedSignature(
            title: item.axTitle,
            description: item.axDescription,
            width: item.bounds.width
        )
    }
    private var lastWrittenGlyphHashByCanonicalID: [String: UInt64] = [:]
    private var lastDiskWriteAtByCanonicalID: [String: Date] = [:]
    private let dynamicDiskWriteMinInterval: TimeInterval = 300.0
    private var phase2MissCooldownByCanonicalID: [String: (until: Date, hadWindowID: Bool)] = [:]
    private let phase2MissCooldownTTL: TimeInterval = 60.0
    private var knownEmptyAXUntilByPID: [Int32: Date] = [:]
    private var knownMenuBarBundleIDs: Set<String> = []
    private var emptyAXCacheTTL: TimeInterval {
        MenuBarPlatformStrategy.resolve(
            osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            isMenuBarClientCoreAvailable: NativeAssessmentHidingService.isAvailable
        ).emptyAXCacheTTL
    }
    private let axScanner = MenuBarAXScanner()
    private let diskIOQueue = DispatchQueue(label: "com.douhuabar.iconcache.disk", qos: .utility)
    private var captureGenerationGate = GenerationGate()
    private var diskIndex: [String: DiskGlyphMeta] = [:]
    private var isCapturingSnapshots: Bool = false
    private var hasConfirmedLiveScreenCapture: Bool = false
    private var lastScreenRecordingWindowProbeAt: Date = .distantPast
    private var cachedFallbackScreenRecordingGranted: Bool = false
    private var cachedAppMenuRightEdge: (pid: Int32, screenMinX: CGFloat, screenTopY: CGFloat, value: CGFloat?, displayID: CGDirectDisplayID?, cachedAt: TimeInterval)?
    private let overflowReferenceMasks: [OverflowGlyphMask]

    private let diskIndexFilename = "index.v11.json"

    private let iconCacheDir: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("DouhuaBar", isDirectory: true)
            .appendingPathComponent("IconCache", isDirectory: true)
    }()

    init() {
        self.overflowReferenceMasks = OverflowChevronVisualMatcher.buildReferenceMasks()
        scheduleDiskGlyphCacheHydration()
    }

    func invalidateKnownEmptyPIDs(pid: Int32? = nil) {
        if let pid {
            knownEmptyAXUntilByPID.removeValue(forKey: pid)
        } else {
            knownEmptyAXUntilByPID.removeAll()
        }
        axScanner.invalidate(pid: pid)
    }

    func invalidateKnownEmptyPIDs(for pids: Set<Int32>) {
        for pid in pids {
            knownEmptyAXUntilByPID.removeValue(forKey: pid)
        }
        axScanner.invalidate(pids: pids)
    }

    func invalidateCaptureGeneration() {
        captureGenerationGate.advance()
    }

    func invalidateFrontmostAppMenuCache() {
        cachedAppMenuRightEdge = nil
    }

    func invalidateFocusSnapshots() {
        let isFocusKey: (String) -> Bool = { key in
            let lower = key.lowercased()
            return lower.contains("focus") || lower.contains("勿扰") || lower.contains("集中")
        }
        for key in Array(lastCapturedAtByCanonicalID.keys) where isFocusKey(key) {
            lastCapturedAtByCanonicalID.removeValue(forKey: key)
        }
        for key in Array(lastCapturedSignatureByCanonicalID.keys) where isFocusKey(key) {
            lastCapturedSignatureByCanonicalID.removeValue(forKey: key)
        }
    }

    func cachedFocusSnapshot() -> NSImage? {
        for (key, img) in snapshotCacheByCanonicalID {
            let lower = key.lowercased()
            if lower.contains("focusmode") || lower.contains("com.apple.focus") {
                return img
            }
        }
        for (key, img) in snapshotCacheByCanonicalID {
            let lower = key.lowercased()
            if lower.contains("focus") || lower.contains("勿扰") || lower.contains("集中") {
                return img
            }
        }
        return nil
    }

    func pruneTransientCaches(forTerminatedBundleID bundleID: String?) {
        guard let bundleID, !bundleID.isEmpty else { return }
        let matchesBundle: (String) -> Bool = { key in
            if key == bundleID || key.hasPrefix("\(bundleID)::") {
                return true
            }
            let keyBundle = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
            return !keyBundle.isEmpty && BundleIdentityMatcher.isDirectCompanionHelper(keyBundle, bundleID)
        }
        phase2MissCooldownByCanonicalID = phase2MissCooldownByCanonicalID.filter { !matchesBundle($0.key) }
        // Keep cached glyph image as a non-blank fallback, but mark it stale so relaunching the app
        // immediately earns launch-capture grace and recaptures its updated icon/badge.
        for key in snapshotCacheByCanonicalID.keys where matchesBundle(key) {
            staleGlyphCanonicalIDs.insert(key)
        }
        for key in Array(lastCapturedAtByCanonicalID.keys) where matchesBundle(key) {
            lastCapturedAtByCanonicalID.removeValue(forKey: key)
        }
        for key in Array(lastCapturedSignatureByCanonicalID.keys) where matchesBundle(key) {
            lastCapturedSignatureByCanonicalID.removeValue(forKey: key)
        }
        let stillRunning = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
        if !stillRunning {
            appIconCache.removeValue(forKey: bundleID)
        }
    }

    private func scheduleDiskGlyphCacheHydration() {
        let cacheDir = iconCacheDir
        let indexName = diskIndexFilename
        let overflowRefs = overflowReferenceMasks
        diskIOQueue.async { [weak self] in
            let fm = FileManager.default
            let indexURL = cacheDir.appendingPathComponent(indexName)
            let legacyV9URL = cacheDir.appendingPathComponent("index.v9.json")
            let legacyV10URL = cacheDir.appendingPathComponent("index.v10.json")
            if fm.fileExists(atPath: legacyV9URL.path) {
                try? fm.removeItem(at: legacyV9URL)
            }
            if !fm.fileExists(atPath: indexURL.path),
               fm.fileExists(atPath: legacyV10URL.path) {
                if let oldData = try? Data(contentsOf: legacyV10URL),
                   let oldDecoded = try? JSONDecoder().decode([String: DiskGlyphMeta].self, from: oldData) {
                    var migrated: [String: DiskGlyphMeta] = [:]
                    let nowEpoch = Date().timeIntervalSince1970
                    for (canonicalID, var meta) in oldDecoded {
                        let isOverlappedClashX = canonicalID == "com.metacubex.ClashX.meta::ClashX Meta"
                        let isOverlappedIStat = canonicalID == "com.bjango.istatmenus.status::iStat Menus Status"
                        if isOverlappedClashX || isOverlappedIStat {
                            try? fm.removeItem(at: cacheDir.appendingPathComponent(meta.filename))
                            continue
                        }
                        if meta.lastSeenAtEpoch == nil {
                            meta.lastSeenAtEpoch = nowEpoch
                        }
                        migrated[canonicalID] = meta
                    }
                    if let migratedData = try? JSONEncoder().encode(migrated) {
                        try? migratedData.write(to: indexURL, options: .atomic)
                    }
                }
                try? fm.removeItem(at: legacyV10URL)
            } else if fm.fileExists(atPath: legacyV10URL.path) {
                try? fm.removeItem(at: legacyV10URL)
            }

            guard let data = try? Data(contentsOf: indexURL),
                  let decoded = try? JSONDecoder().decode([String: DiskGlyphMeta].self, from: data) else {
                return
            }

            let nowEpoch = Date().timeIntervalSince1970
            let maxAgeSeconds: Double = 30.0 * 86_400.0
            var cleanedDiskIndex = decoded
            var purgedAny = false
            var loadedItems: [DiskHydrationItem] = []
            loadedItems.reserveCapacity(decoded.count)

            for (canonicalID, var meta) in decoded {
                let fileURL = cacheDir.appendingPathComponent(meta.filename)
                let lastSeen = meta.lastSeenAtEpoch ?? nowEpoch
                if meta.lastSeenAtEpoch == nil {
                    meta.lastSeenAtEpoch = nowEpoch
                    cleanedDiskIndex[canonicalID] = meta
                    purgedAny = true
                }
                let isExpired = (nowEpoch - lastSeen) > maxAgeSeconds
                if isExpired || MenuBarTitleSanitizer.canonicalMigrationTarget(forLegacyKey: canonicalID) != nil {
                    cleanedDiskIndex.removeValue(forKey: canonicalID)
                    try? fm.removeItem(at: fileURL)
                    purgedAny = true
                    continue
                }
                guard let imgSource = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                      let cgImage = CGImageSourceCreateImageAtIndex(imgSource, 0, nil),
                      let buf = RGBAGlyphBuffer(cgImage: cgImage),
                      Self.isUsableGlyph(buf),
                      !Self.isClippedEdgeSliver(buf),
                      !Self.isNeighborContaminatedEdgeCrop(buf),
                      !OverflowChevronVisualMatcher.isOverflowChevronBuffer(buf, references: overflowRefs) else {
                    cleanedDiskIndex.removeValue(forKey: canonicalID)
                    try? fm.removeItem(at: fileURL)
                    purgedAny = true
                    continue
                }
                loadedItems.append(
                    DiskHydrationItem(
                        canonicalID: canonicalID,
                        cgImage: cgImage,
                        width: meta.width,
                        height: meta.height,
                        isTemplate: meta.isTemplate,
                        pixelHash: Self.pixelHash(of: buf)
                    )
                )
            }

            if purgedAny, let outData = try? JSONEncoder().encode(cleanedDiskIndex) {
                try? outData.write(to: indexURL, options: .atomic)
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                for (cid, meta) in cleanedDiskIndex where self.diskIndex[cid] == nil {
                    self.diskIndex[cid] = meta
                }
                var addedAny = false
                for item in loadedItems where self.snapshotCacheByCanonicalID[item.canonicalID] == nil {
                    let nsImage = NSImage(cgImage: item.cgImage, size: NSSize(width: item.width, height: item.height))
                    nsImage.isTemplate = item.isTemplate
                    self.snapshotCacheByCanonicalID[item.canonicalID] = nsImage
                    self.lastWrittenGlyphHashByCanonicalID[item.canonicalID] = item.pixelHash
                    addedAny = true
                }
                if addedAny {
                    self.onDiskCacheHydrated?()
                    self.onSnapshotsUpdated?()
                }
            }
        }
    }

    private nonisolated static func safeCacheFilename(for canonicalID: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for b in canonicalID.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return String(format: "glyph_%016llx.png", hash)
    }

    private nonisolated static func writePNGToDisk(cgImage: CGImage, url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        CGImageDestinationFinalize(dest)
    }

    private nonisolated static func pixelHash(of buf: RGBAGlyphBuffer) -> UInt64 {
        let w = buf.width
        let h = buf.height
        let tw = min(24, max(1, w))
        let th = min(24, max(1, h))
        let bpr = buf.bytesPerRow
        let pixels = buf.pixels
        var hash: UInt64 = 14695981039346656037
        hash ^= UInt64(w)
        hash &*= 1099511628211
        hash ^= UInt64(h)
        hash &*= 1099511628211
        for sy in 0..<th {
            let y = th > 1 ? (sy * (h - 1)) / (th - 1) : 0
            let rowBase = y * bpr
            for sx in 0..<tw {
                let x = tw > 1 ? (sx * (w - 1)) / (tw - 1) : 0
                let i = rowBase + x * 4
                for c in 0..<4 {
                    hash ^= UInt64(pixels[i + c])
                    hash &*= 1099511628211
                }
            }
        }
        return hash
    }

    private nonisolated static func pixelHash(of cgImage: CGImage) -> UInt64 {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else {
            return UInt64(cgImage.width) ^ (UInt64(cgImage.height) << 32)
        }
        return pixelHash(of: buf)
    }

    func hasAccessibilityPermission(prompt: Bool = false) -> Bool {
        if prompt {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            let options = [key: kCFBooleanTrue!] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// Live Screen Recording check adapted from Ice's `ScreenCapture.checkPermissions()`
    /// so granting Screen Recording while Douhua Bar is running is recognized immediately
    /// without waiting for a stale `CGPreflightScreenCaptureAccess()` cache.
    func hasScreenRecordingPermission() -> Bool {
        if hasConfirmedLiveScreenCapture || CGPreflightScreenCaptureAccess() {
            return true
        }
        let now = Date()
        if now.timeIntervalSince(lastScreenRecordingWindowProbeAt) < 15.0 {
            return cachedFallbackScreenRecordingGranted
        }
        lastScreenRecordingWindowProbeAt = now
        let myPID = ProcessInfo.processInfo.processIdentifier
        if let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            for dict in raw {
                guard let pid = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      pid != myPID else { continue }
                if let name = dict[kCGWindowName as String] as? String, !name.isEmpty {
                    let owner = (dict[kCGWindowOwnerName as String] as? String) ?? ""
                    if owner != "Window Server" && owner != "Dock" {
                        hasConfirmedLiveScreenCapture = true
                        cachedFallbackScreenRecordingGranted = true
                        return true
                    }
                }
            }
        }
        cachedFallbackScreenRecordingGranted = false
        return false
    }

    @discardableResult
    func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func frontmostAppMenuRightEdge(on targetScreen: NSScreen? = nil) -> CGFloat? {
        guard let info = frontmostAppMenuInfo() else { return nil }
        if let targetScreen,
           let menuDisplayID = info.displayID,
           let targetDisplayID = ScreenMenuBarBounds.displayID(for: targetScreen),
           menuDisplayID != targetDisplayID {
            return nil
        }
        return info.rightEdgeX
    }

    func frontmostAppMenuInfo() -> (rightEdgeX: CGFloat, displayID: CGDirectDisplayID?)? {
        guard AXIsProcessTrusted(),
              let menuApp = NSWorkspace.shared.menuBarOwningApplication ?? NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        let pid = menuApp.processIdentifier
        let screens = NSScreen.screens
        let primaryH = screens.first?.frame.height ?? 0
        let activeScreen = NSScreen.main ?? screens.first
        let activeQFrame = activeScreen.map { ScreenMenuBarBounds.quartzFrame(of: $0, primaryHeight: primaryH) }
        let screenMinX = activeQFrame?.minX ?? 0
        let screenTopY = activeQFrame?.minY ?? 0
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedAppMenuRightEdge,
           cached.pid == pid,
           abs(cached.screenMinX - screenMinX) < 1.0,
           abs(cached.screenTopY - screenTopY) < 1.0,
           now - cached.cachedAt < 1.2 {
            return cached.value.map { ($0, cached.displayID) }
        }

        let appAX = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appAX, 0.15)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appAX, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuRaw = menuBarRef,
              CFGetTypeID(menuRaw) == AXUIElementGetTypeID() else {
            cachedAppMenuRightEdge = (pid, screenMinX, screenTopY, nil, nil, now)
            return nil
        }
        let menuBar = unsafeDowncast(menuRaw, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(menuBar, 0.15)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            cachedAppMenuRightEdge = (pid, screenMinX, screenTopY, nil, nil, now)
            return nil
        }

        var maxRightX: CGFloat?
        var matchedScreenMinX = screenMinX
        var matchedDisplayID: CGDirectDisplayID?
        for child in children {
            AXUIElementSetMessagingTimeout(child, 0.12)
            if let origin = Self.copyPointAttributeStatic(child, attribute: kAXPositionAttribute as CFString),
               let size = Self.copySizeAttributeStatic(child, attribute: kAXSizeAttribute as CFString),
               size.width > 1,
               size.width < 500 {
                let childRect = CGRect(origin: origin, size: size)
                guard let childScreen = ScreenMenuBarBounds.quartzScreen(for: childRect, in: screens) else {
                    continue
                }
                let qFrame = ScreenMenuBarBounds.quartzFrame(of: childScreen, primaryHeight: primaryH)
                guard origin.y >= qFrame.minY - 12.0, origin.y < qFrame.minY + 64.0 else {
                    continue
                }
                let right = origin.x + size.width
                if maxRightX == nil || right > (maxRightX ?? -.infinity) {
                    maxRightX = right
                    matchedScreenMinX = qFrame.minX
                    matchedDisplayID = ScreenMenuBarBounds.displayID(for: childScreen)
                }
            }
        }
        guard let rawRightX = maxRightX, rawRightX > matchedScreenMinX + 20.0 else {
            cachedAppMenuRightEdge = (pid, screenMinX, screenTopY, nil, nil, now)
            return nil
        }
        let resolved: CGFloat
        if let bid = menuApp.bundleIdentifier,
           AppCompatibilityRegistry.usesShortAppMenuBarWidthHint(bundleID: bid) {
            resolved = min(rawRightX, matchedScreenMinX + 280.0)
        } else {
            resolved = rawRightX
        }
        cachedAppMenuRightEdge = (pid, screenMinX, screenTopY, resolved, matchedDisplayID, now)
        return (resolved, matchedDisplayID)
    }

    private struct WindowCandidate {
        let pid: Int32
        let windowID: UInt32
        let ownerName: String
        let windowName: String
        let bounds: CGRect
        let bundleIdentifier: String
    }

    /// Window IDs and CGWindow descriptions of every menu bar window known to WindowServer
    /// (Bartender 7 / Ice pattern using dynamic `dlsym` `CGSGetProcessMenuBarWindowList` + `CGWindowListCreateDescriptionFromArray`).
    nonisolated static func windowServerMenuBarWindowInfoList() -> (ids: Set<UInt32>, descriptions: [[String: Any]]) {
        guard let validIDs = WindowServerBridge.fetchMenuBarWindowIDs(), !validIDs.isEmpty else {
            return ([], [])
        }

        var descriptions: [[String: Any]] = []
        if let cfArray = CFArrayCreateMutable(kCFAllocatorDefault, validIDs.count, nil) {
            for winID in validIDs {
                if let ptr = UnsafeRawPointer(bitPattern: UInt(winID)) {
                    CFArrayAppendValue(cfArray, ptr)
                }
            }
            if let fetched = CGWindowListCreateDescriptionFromArray(cfArray) as? [[String: Any]] {
                descriptions = fetched
            }
        }
        return (Set(validIDs), descriptions)
    }

    /// Window IDs of every menu bar window known to WindowServer (dynamic CGS API).
    nonisolated static func windowServerMenuBarWindowIDs() -> Set<UInt32> {
        windowServerMenuBarWindowInfoList().ids
    }

    /// Lightweight structural signature for `WindowIDChangeDetector` (dynamic CGS primary, CGWindowList fallback).
    nonisolated func currentMenuBarWindowSignature() -> [MenuBarWindowEntrySignature] {
        let serverInfo = Self.windowServerMenuBarWindowInfoList()
        let sourceList: [[String: Any]]
        if !serverInfo.descriptions.isEmpty {
            sourceList = serverInfo.descriptions
        } else {
            sourceList = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { dict in
                    let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
                    return layer == 25 || layer == 101
                }
        }

        var signatures: [MenuBarWindowEntrySignature] = []
        signatures.reserveCapacity(sourceList.count)
        for dict in sourceList {
            guard let winNum = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value, winNum > 0,
                  let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer != 24 else {
                continue
            }
            let bounds = (dict[kCGWindowBounds as String] as? [String: Any])
                .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
            signatures.append(
                MenuBarWindowEntrySignature(
                    windowID: winNum,
                    roundedX: Int(bounds.minX.rounded()),
                    roundedWidth: Int(bounds.width.rounded())
                )
            )
        }
        return signatures.sorted { lhs, rhs in
            if lhs.windowID != rhs.windowID { return lhs.windowID < rhs.windowID }
            return lhs.roundedX < rhs.roundedX
        }
    }

    func currentMenuBarWindowSignatureAsync() async -> [MenuBarWindowEntrySignature] {
        await axScanner.runOffMain { [self] in
            self.currentMenuBarWindowSignature()
        }
    }

    nonisolated fileprivate static func mergedMenuBarRawWindows() -> (serverIDs: Set<UInt32>, windows: [[String: Any]]) {
        let serverInfo = windowServerMenuBarWindowInfoList()

        // Primary path: use dynamic CGSGetProcessMenuBarWindowList results to avoid enumerating
        // unrelated desktop windows, supplementing only with on-screen Focus / FocusModes overlays.
        let cgSupplement: [[String: Any]]
        if serverInfo.descriptions.isEmpty {
            cgSupplement = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        } else {
            let onscreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            cgSupplement = onscreen.filter { dict in
                let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
                let ownerName = (dict[kCGWindowOwnerName as String] as? String) ?? ""
                let windowName = (dict[kCGWindowName as String] as? String) ?? ""
                let pid = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
                let bundleID = RunningAppCache.bundleID(forPID: pid) ?? ""
                return MenuBarWindowFilter.isFocusSupplementWindow(
                    layer: layer,
                    ownerName: ownerName,
                    windowName: windowName,
                    bundleID: bundleID
                )
            }
        }

        var mergedByID: [UInt32: [String: Any]] = [:]
        var orderedIDs: [UInt32] = []

        func ingest(_ list: [[String: Any]]) {
            for dict in list {
                guard let winNum = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value, winNum > 0 else { continue }
                if let existing = mergedByID[winNum] {
                    let existingBounds = (existing[kCGWindowBounds as String] as? [String: Any])
                        .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
                    let newBounds = (dict[kCGWindowBounds as String] as? [String: Any])
                        .flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
                    if (existingBounds.width <= 1.5 || existingBounds.height <= 4)
                        && (newBounds.width > 1.5 && newBounds.height > 4) {
                        mergedByID[winNum] = dict
                    }
                } else {
                    mergedByID[winNum] = dict
                    orderedIDs.append(winNum)
                }
            }
        }

        ingest(serverInfo.descriptions)
        ingest(cgSupplement)
        return (serverInfo.ids, orderedIDs.compactMap { mergedByID[$0] })
    }

    func scanMenuBarItems(
        boundaries: DividerBoundaries,
        ownWindowNumbers: Set<UInt32>,
        profile: BarProfile,
        ignoreDividerGeometryForSavedRules: Bool = false,
        defaultSectionForUnsaved: MenuBarSection = .alwaysShown,
        onlyPIDs: Set<Int32>? = nil
    ) async -> [MenuBarItemSnapshot] {
        let screenQuartzFrames = ScreenMenuBarBounds.allQuartzFrames()
        var newAXMap: [String: AXUIElement] = [:]
        var sawOverflowIndicator = false
        var overflowIsExpanded = false
        var overflowButtonElement: AXUIElement?
        var overflowIndicatorX: Double?
        var overflowFrames: [CGRect] = []
        var observedClockFrames: [CGRect] = []
        var observedControlCenterFrames: [CGRect] = []
        var liveActivityFrames: [CGRect] = []
        var liveActivityIsExpanded = false
        let myPID = ProcessInfo.processInfo.processIdentifier
        let myBundleID = Bundle.main.bundleIdentifier
        let now = Date()
        let isTargetedScan = (onlyPIDs != nil)

        let savedBundlesLower: Set<String> = Set(
            profile.itemSections.keys
                .map { MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: $0).lowercased() }
                .filter { !$0.isEmpty }
        )

        var runningEntriesByPID: [Int32: RunningAppCache.Entry] = [:]
        var processTargets: [(pid: Int32, bundleID: String, ownerName: String, launchDate: Date?)] = []
        var alwaysScannedPIDs = Set<Int32>()
        var knownOrSavedPIDs = Set<Int32>()
        var emptySkipPIDs = Set<Int32>()
        var seenPIDs = Set<Int32>()
        var axTargets: [AXScanTarget] = []

        for entry in RunningAppCache.shared.entriesByPID.values {
            let pid = entry.pid
            runningEntriesByPID[pid] = entry
            if pid == myPID || pid <= 0 || seenPIDs.contains(pid) { continue }
            if let onlyPIDs, !onlyPIDs.contains(pid) { continue }
            let bid = entry.bundleIdentifier ?? ""
            if let myBundleID, bid == myBundleID { continue }
            let ownerName = entry.localizedName ?? "System"
            let bidLower = bid.lowercased()
            let isAlwaysScanned = (bid == "com.apple.controlcenter"
                || bid == "com.apple.MenuBarAgent"
                || bid.compare("com.apple.Focus", options: .caseInsensitive) == .orderedSame
                || ownerName.compare("Focus", options: .caseInsensitive) == .orderedSame)
            let isKnownNonMenuBarAppleDaemon = bid.hasPrefix("com.apple.WebKit")
                || bid.hasPrefix("com.apple.XPC")
                || bid == "com.apple.dock"
                || bid == "com.apple.finder"
                || bid == "com.apple.loginwindow"
                || bid == "com.apple.WindowManager"
                || bid == "com.apple.Safari"
                || bid == "com.apple.Preview"
                || bid == "com.apple.Notes"
                || bid == "com.apple.mail"
                || bid == "com.apple.Terminal"
            let isKnownOrSaved = !bidLower.isEmpty && (
                knownMenuBarBundleIDs.contains(bidLower)
                || savedBundlesLower.contains(bidLower)
                || savedBundlesLower.contains(where: { BundleIdentityMatcher.areRelated($0, bidLower) })
            )
            seenPIDs.insert(pid)
            processTargets.append((pid, bid, ownerName, entry.launchDate))
            if isAlwaysScanned { alwaysScannedPIDs.insert(pid) }
            if isKnownOrSaved { knownOrSavedPIDs.insert(pid) }
            if let skipUntil = knownEmptyAXUntilByPID[pid], now < skipUntil {
                emptySkipPIDs.insert(pid)
            }
            if !isKnownNonMenuBarAppleDaemon {
                axTargets.append(AXScanTarget(pid: pid, isMenuBarAgent: bid == "com.apple.MenuBarAgent"))
            }
        }

        let scannerOutput = await axScanner.readRawWindowsAndExtras(
            targets: axTargets,
            onlyPIDs: onlyPIDs,
            ownWindowNumbers: ownWindowNumbers,
            myPID: myPID,
            myBundleID: myBundleID,
            alwaysScannedBundleCheck: alwaysScannedPIDs,
            knownOrSavedPIDs: knownOrSavedPIDs,
            emptySkipPIDs: emptySkipPIDs,
            screenQuartzFrames: screenQuartzFrames
        )
        let serverMenuBarWindowIDs = scannerOutput.serverIDs
        var windowCandidates: [WindowCandidate] = []
        windowCandidates.reserveCapacity(scannerOutput.rawWindows.count)

        for raw in scannerOutput.rawWindows {
            guard MenuBarWindowFilter.shouldAcceptWindow(
                layer: raw.layer,
                ownerName: raw.ownerName,
                windowName: raw.windowName,
                bundleID: raw.bundleIdentifier,
                isInWindowServerMenuBarList: serverMenuBarWindowIDs.contains(raw.windowID)
            ) else { continue }
            guard raw.bounds.width <= 520, raw.bounds.height <= 68 else { continue }

            let effectiveWindowBounds: CGRect
            if raw.bounds.width <= 1.5 || raw.bounds.height <= 4 {
                let isNamedStackedServerWindow = serverMenuBarWindowIDs.contains(raw.windowID)
                    && (raw.layer == 25 || raw.layer == 101)
                    && !raw.windowName.isEmpty
                guard isNamedStackedServerWindow else { continue }
                effectiveWindowBounds = ScreenMenuBarBounds.offscreenSentinelRect()
            } else {
                effectiveWindowBounds = raw.bounds
            }

            if raw.ownerName == "Window Server" || raw.bundleIdentifier == "com.apple.windowserver" { continue }
            if raw.bundleIdentifier == "com.apple.MenuBarAgent" || raw.bundleIdentifier == "com.apple.dock" || raw.bundleIdentifier == "com.apple.NotificationCenter" { continue }
            if let myBundleID, raw.bundleIdentifier == myBundleID { continue }

            windowCandidates.append(
                WindowCandidate(
                    pid: raw.pid,
                    windowID: raw.windowID,
                    ownerName: raw.ownerName,
                    windowName: raw.windowName,
                    bounds: effectiveWindowBounds,
                    bundleIdentifier: raw.bundleIdentifier
                )
            )
        }

        var windowsByPID: [Int32: [WindowCandidate]] = [:]
        for w in windowCandidates {
            windowsByPID[w.pid, default: []].append(w)
        }

        var usedWindowIDs = Set<UInt32>()
        var snapshots: [MenuBarItemSnapshot] = []
        let validScreenMinX = ScreenMenuBarBounds.minQuartzX()

        if AXIsProcessTrusted() {
            for (pid, wins) in windowsByPID where !seenPIDs.contains(pid) {
                if pid == myPID || pid <= 0 { continue }
                if let onlyPIDs, !onlyPIDs.contains(pid) { continue }
                seenPIDs.insert(pid)
                let fallbackBid = wins.first?.bundleIdentifier ?? "pid.\(pid)"
                if let myBundleID, fallbackBid == myBundleID { continue }
                let fallbackOwner = wins.first?.ownerName ?? "System"
                processTargets.append((pid, fallbackBid, fallbackOwner, runningEntriesByPID[pid]?.launchDate))
            }

            processTargets.sort { lhs, rhs in
                let lDate = lhs.launchDate ?? .distantPast
                let rDate = rhs.launchDate ?? .distantPast
                if lDate != rDate { return lDate < rDate }
                return lhs.pid < rhs.pid
            }

            var usedCanonicalIDsGlobal = Set<String>()
            var seenMenuBarPIDsByBundleLower: [String: [Int32]] = [:]

            for target in processTargets {
                let pid = target.pid
                let bid = target.bundleID
                let ownerName = target.ownerName
                let pidWindows = windowsByPID[pid] ?? []
                let bidLower = bid.lowercased()
                let isAlwaysScannedSystemProcess = alwaysScannedPIDs.contains(pid)
                let isKnownOrSavedMenuBarApp = knownOrSavedPIDs.contains(pid)

                guard let axScan = scannerOutput.extrasByPID[pid] else {
                    continue
                }
                if axScan.liveActivityIsExpanded {
                    liveActivityIsExpanded = true
                }
                if !axScan.children.isEmpty {
                    knownEmptyAXUntilByPID.removeValue(forKey: pid)
                    if !bidLower.isEmpty {
                        knownMenuBarBundleIDs.insert(bidLower)
                    }
                } else if pidWindows.isEmpty
                    && !isAlwaysScannedSystemProcess
                    && !isKnownOrSavedMenuBarApp
                    && axScan.overflowFrames.isEmpty
                    && axScan.overflowButtonElement == nil {
                    knownEmptyAXUntilByPID[pid] = now.addingTimeInterval(emptyAXCacheTTL)
                }
                if !axScan.overflowFrames.isEmpty {
                    sawOverflowIndicator = true
                    overflowFrames.append(contentsOf: axScan.overflowFrames)
                    let minOvX = axScan.overflowFrames.map(\.minX).min().map(Double.init)
                    if let minOvX {
                        overflowIndicatorX = overflowIndicatorX.map { min($0, minOvX) } ?? minOvX
                    }
                }
                if let ovButton = axScan.overflowButtonElement?.element {
                    sawOverflowIndicator = true
                    overflowButtonElement = ovButton
                    if axScan.overflowIsExpanded {
                        overflowIsExpanded = true
                    }
                }
                let rawChildren = axScan.children
                guard !rawChildren.isEmpty else { continue }

                let bundleID = bid.isEmpty ? "pid.\(pid)" : bid

                let filteredChildren: [AXMenuBarChildSendable] = rawChildren.compactMap { child in
                    if MenuBarOverflowDetector.isOverflowIndicatorMetadata(
                        identifier: child.identifier,
                        title: child.title,
                        description: child.description
                    ) {
                        sawOverflowIndicator = true
                        overflowButtonElement = child.elementBox.element
                        if MenuBarOverflowDetector.isExpandedOverflowIndicatorMetadata(
                            identifier: child.identifier,
                            title: child.title,
                            description: child.description
                        ) {
                            overflowIsExpanded = true
                        }
                        if child.frame.width > 0 && child.frame.height > 0 {
                            overflowFrames.append(child.frame)
                            let minX = Double(child.frame.minX)
                            overflowIndicatorX = overflowIndicatorX.map { min($0, minX) } ?? minX
                        }
                        return nil
                    }
                    if MenuBarLiveActivityClassifier.isLiveActivityMetadata(
                        subrole: child.subrole,
                        identifier: child.identifier
                    ) {
                        if MenuBarLiveActivityClassifier.isExpandedLiveActivityOrPopover(
                            role: "AXMenuBarItem",
                            subrole: child.subrole,
                            identifier: child.identifier,
                            frame: child.frame,
                            screenQuartzFrames: screenQuartzFrames
                        ) {
                            liveActivityIsExpanded = true
                        } else if child.frame.width > 0 && child.frame.height > 0 {
                            liveActivityFrames.append(child.frame)
                        }
                        return nil
                    }
                    let hasMeta = !child.title.isEmpty || !child.description.isEmpty || !child.identifier.isEmpty
                    guard child.frame.width > 1.5 || hasMeta else { return nil }
                    if bundleID == "com.apple.MenuBarAgent" {
                        if child.title == "MenuBarAgent" && child.identifier.isEmpty {
                            return nil
                        }
                        let idLower = child.identifier.lowercased()
                        let isControlCenterExtra = idLower.contains("controlcenter")
                            || idLower.contains("clock")
                            || idLower.contains("menuextra")
                        guard isControlCenterExtra || child.frame.width > 1.5 || !child.title.isEmpty || !child.description.isEmpty else {
                            return nil
                        }
                    }
                    return child
                }
                .sorted { $0.frame.maxX > $1.frame.maxX }

                guard !filteredChildren.isEmpty else { continue }

                let effectiveBundleIDForTarget = (bundleID == "com.apple.MenuBarAgent")
                    ? "com.apple.controlcenter"
                    : bundleID
                let effectiveBundleLower = effectiveBundleIDForTarget.lowercased()
                let instanceOrdinal: Int
                if !isSystemBundle(effectiveBundleIDForTarget) {
                    let orderedRunning = RunningAppCache.shared.orderedInstanceEntries(forBundleID: effectiveBundleIDForTarget)
                    if orderedRunning.count >= 2,
                       let runningIdx = orderedRunning.firstIndex(where: { $0.pid == pid }) {
                        instanceOrdinal = runningIdx + 1
                    } else {
                        var pidList = seenMenuBarPIDsByBundleLower[effectiveBundleLower, default: []]
                        if let existingIdx = pidList.firstIndex(of: pid) {
                            instanceOrdinal = existingIdx + 1
                        } else {
                            pidList.append(pid)
                            seenMenuBarPIDsByBundleLower[effectiveBundleLower] = pidList
                            instanceOrdinal = pidList.count
                        }
                    }
                } else {
                    instanceOrdinal = 1
                }

                for (slotIndex, child) in filteredChildren.enumerated() {
                    let matchedWin = matchWindow(
                        for: child.frame,
                        from: pidWindows,
                        usedWindowIDs: &usedWindowIDs
                    )

                    let hasMetadata = !child.title.isEmpty || !child.description.isEmpty || !child.identifier.isEmpty
                    let effectiveBounds: CGRect
                    if let winBounds = matchedWin?.bounds, winBounds.width > 1.5 {
                        effectiveBounds = winBounds
                    } else if child.frame.width > 1.5 {
                        effectiveBounds = child.frame
                    } else if hasMetadata {
                        effectiveBounds = ScreenMenuBarBounds.offscreenSentinelRect(validScreenMinX: validScreenMinX)
                    } else {
                        continue
                    }

                    let effectiveBundleID: String = (bundleID == "com.apple.MenuBarAgent")
                        ? "com.apple.controlcenter"
                        : bundleID
                    let effectiveOwnerName: String = (effectiveBundleID == "com.apple.controlcenter") ? "Control Center" : ownerName

                    let resolvedTitles = resolveStableAndDisplayTitles(
                        bundleID: effectiveBundleID,
                        ownerName: effectiveOwnerName,
                        child: AXMenuBarChild(
                            element: child.elementBox.element,
                            title: child.title,
                            description: child.description,
                            value: child.value,
                            identifier: child.identifier,
                            subrole: child.subrole,
                            frame: child.frame
                        ),
                        windowName: matchedWin?.windowName,
                        slotIndex: slotIndex,
                        siblingCount: filteredChildren.count,
                        instanceOrdinal: instanceOrdinal,
                        usedCanonicalIDs: &usedCanonicalIDsGlobal
                    )

                    let key = MenuBarItemKey(
                        bundleIdentifier: effectiveBundleID,
                        itemTitle: resolvedTitles.keyTitle,
                        axIdentifier: resolvedTitles.axIdentifier
                    )

                    let savedSection = MenuBarIdentityReconciler.inheritedSavedSection(
                        forBundleID: effectiveBundleID,
                        canonicalID: key.canonicalID,
                        in: profile.itemSections
                    )
                    let codableBounds = CodableRect(effectiveBounds)
                    let classification = LayoutClassifier.classifySection(
                        itemBounds: codableBounds,
                        boundaries: boundaries,
                        savedPreference: savedSection,
                        ignoreDividerGeometryForSavedRules: ignoreDividerGeometryForSavedRules,
                        defaultSectionForUnsaved: defaultSectionForUnsaved,
                        validScreenMinX: validScreenMinX
                    )

                    let isSystem = isSystemBundle(effectiveBundleID)
                    let isMovable = isItemMovable(bundleID: effectiveBundleID, rawTitle: resolvedTitles.displayName, axIdentifier: child.identifier)

                    let snap = MenuBarItemSnapshot(
                        key: key,
                        displayName: resolvedTitles.displayName,
                        ownerName: effectiveOwnerName,
                        bundleIdentifier: effectiveBundleID,
                        pid: pid,
                        windowID: matchedWin?.windowID ?? 0,
                        bounds: codableBounds,
                        section: classification.section,
                        axTitle: child.title,
                        axDescription: child.description,
                        semanticValue: resolvedTitles.semanticValue,
                        isMovable: isMovable,
                        isSystemItem: isSystem,
                        isOffscreen: classification.isOffscreen
                    )
                    newAXMap[snap.id] = child.elementBox.element
                    if !snap.isOffscreen && snap.bounds.width > 4 && snap.bounds.height > 4 {
                        if snap.key.axIdentifier == "ControlCenter.Clock" {
                            observedClockFrames.append(snap.bounds.cgRect)
                        } else if snap.bundleIdentifier == "com.apple.controlcenter"
                            && (snap.key.axIdentifier.localizedCaseInsensitiveContains("bento")
                                || snap.key.axIdentifier.localizedCaseInsensitiveContains("controlcenter")) {
                            observedControlCenterFrames.append(snap.bounds.cgRect)
                        }
                    }
                    snapshots.append(snap)
                }
            }
        }

        let unmatchedCandidates = windowCandidates
            .filter { !usedWindowIDs.contains($0.windowID) }
            .sorted { lhs, rhs in
                let lDate = RunningAppCache.shared.entry(forPID: lhs.pid)?.launchDate ?? .distantPast
                let rDate = RunningAppCache.shared.entry(forPID: rhs.pid)?.launchDate ?? .distantPast
                if lDate != rDate { return lDate < rDate }
                if lhs.pid != rhs.pid { return lhs.pid < rhs.pid }
                return lhs.bounds.maxX > rhs.bounds.maxX
            }
        var unmatchedCountsByBundle: [String: Int] = [:]
        for candidate in unmatchedCandidates {
            unmatchedCountsByBundle[candidate.bundleIdentifier, default: 0] += 1
        }
        var unmatchedSlotByBundle: [String: Int] = [:]
        var usedUnmatchedCanonicalIDs = Set(snapshots.map(\.key.canonicalID))
        var seenPIDsByBundleForWindows: [String: Set<Int32>] = [:]
        for snap in snapshots {
            seenPIDsByBundleForWindows[snap.bundleIdentifier.lowercased(), default: []].insert(snap.pid)
        }

        for candidate in unmatchedCandidates {
            let slot = unmatchedSlotByBundle[candidate.bundleIdentifier, default: 0]
            unmatchedSlotByBundle[candidate.bundleIdentifier] = slot + 1
            let siblingCount = unmatchedCountsByBundle[candidate.bundleIdentifier] ?? 1
            let bundleLower = candidate.bundleIdentifier.lowercased()
            let existingPIDs = seenPIDsByBundleForWindows[bundleLower] ?? []
            let hasOtherPID = existingPIDs.contains(where: { $0 != candidate.pid })

            let staticFallback = friendlyDisplayName(bundleID: candidate.bundleIdentifier, ownerName: candidate.ownerName)
            let stableTitle = firstStableTitle([candidate.windowName]) ?? staticFallback
            let baseDisplay = friendlyDisplayName(bundleID: candidate.bundleIdentifier, ownerName: stableTitle)
            var key = MenuBarItemKey(bundleIdentifier: candidate.bundleIdentifier, itemTitle: stableTitle)
            var displayName = baseDisplay
            let orderedRunning = !isSystemBundle(candidate.bundleIdentifier)
                ? RunningAppCache.shared.orderedInstanceEntries(forBundleID: candidate.bundleIdentifier)
                : []
            let runningInstOrdinal: Int? = (orderedRunning.count >= 2)
                ? orderedRunning.firstIndex(where: { $0.pid == candidate.pid }).map { $0 + 1 }
                : nil
            if let instOrd = runningInstOrdinal, instOrd >= 2 {
                var n = instOrd
                while usedUnmatchedCanonicalIDs.contains(
                    MenuBarItemKey(
                        bundleIdentifier: candidate.bundleIdentifier,
                        itemTitle: stableTitle,
                        axIdentifier: "\(stableTitle)#inst\(n)"
                    ).canonicalID
                ) {
                    n += 1
                }
                key = MenuBarItemKey(
                    bundleIdentifier: candidate.bundleIdentifier,
                    itemTitle: stableTitle,
                    axIdentifier: "\(stableTitle)#inst\(n)"
                )
                displayName = "\(baseDisplay) #\(n)"
            } else if usedUnmatchedCanonicalIDs.contains(key.canonicalID) && hasOtherPID && !isSystemBundle(candidate.bundleIdentifier) {
                var n = max(2, existingPIDs.count + 1)
                while usedUnmatchedCanonicalIDs.contains(
                    MenuBarItemKey(
                        bundleIdentifier: candidate.bundleIdentifier,
                        itemTitle: stableTitle,
                        axIdentifier: "\(stableTitle)#inst\(n)"
                    ).canonicalID
                ) {
                    n += 1
                }
                key = MenuBarItemKey(
                    bundleIdentifier: candidate.bundleIdentifier,
                    itemTitle: stableTitle,
                    axIdentifier: "\(stableTitle)#inst\(n)"
                )
                displayName = "\(baseDisplay) #\(n)"
            } else if usedUnmatchedCanonicalIDs.contains(key.canonicalID) || (siblingCount > 1 && candidate.windowName.isEmpty) {
                key = MenuBarItemKey(
                    bundleIdentifier: candidate.bundleIdentifier,
                    itemTitle: stableTitle,
                    axIdentifier: "\(stableTitle)#win\(slot)"
                )
            }
            usedUnmatchedCanonicalIDs.insert(key.canonicalID)
            seenPIDsByBundleForWindows[bundleLower, default: []].insert(candidate.pid)

            let savedSection = MenuBarIdentityReconciler.inheritedSavedSection(
                forBundleID: candidate.bundleIdentifier,
                canonicalID: key.canonicalID,
                in: profile.itemSections
            )
            let codableBounds = CodableRect(candidate.bounds)
            let classification = LayoutClassifier.classifySection(
                itemBounds: codableBounds,
                boundaries: boundaries,
                savedPreference: savedSection,
                ignoreDividerGeometryForSavedRules: ignoreDividerGeometryForSavedRules,
                defaultSectionForUnsaved: defaultSectionForUnsaved,
                validScreenMinX: validScreenMinX
            )

            let snap = MenuBarItemSnapshot(
                key: key,
                displayName: displayName,
                ownerName: candidate.ownerName,
                bundleIdentifier: candidate.bundleIdentifier,
                pid: candidate.pid,
                windowID: candidate.windowID,
                bounds: codableBounds,
                section: classification.section,
                semanticValue: extractSemanticValue(title: candidate.windowName, value: "", description: "", displayName: stableTitle),
                isMovable: isItemMovable(bundleID: candidate.bundleIdentifier, rawTitle: stableTitle, axIdentifier: ""),
                isSystemItem: isSystemBundle(candidate.bundleIdentifier),
                isOffscreen: classification.isOffscreen
            )
            snapshots.append(snap)
        }

        if !isTargetedScan {
            self.lastScanSawOverflowIndicator = sawOverflowIndicator
            self.lastOverflowIsExpanded = overflowIsExpanded
            self.lastOverflowButtonElement = overflowButtonElement
            self.lastOverflowIndicatorMinX = overflowIndicatorX
            self.lastOverflowIndicatorFrames = overflowFrames
            if !observedClockFrames.isEmpty {
                self.lastObservedClockFrames = observedClockFrames
            }
            if !observedControlCenterFrames.isEmpty {
                self.lastObservedControlCenterFrames = observedControlCenterFrames
            }
            let compactLiveActivityFrames = liveActivityFrames.filter { $0.width <= MenuBarLiveActivityClassifier.defaultCompactPillMaxWidth && $0.height <= MenuBarLiveActivityClassifier.defaultMenuBarMaxHeight }
            let newLiveActivitySig = MenuBarLiveActivityClassifier.stateSignature(
                isExpanded: liveActivityIsExpanded,
                compactFrames: compactLiveActivityFrames
            )
            if !self.lastLiveActivitySignature.isEmpty && newLiveActivitySig != self.lastLiveActivitySignature {
                self.liveActivityTransitionUntil = Date().addingTimeInterval(liveActivityTransitionCooldown)
                _ = captureGenerationGate.advance()
                DiagnosticRecorder.shared.record(
                    .scan,
                    "Live Activity state transition",
                    metadata: [
                        "expanded": "\(liveActivityIsExpanded)",
                        "compactFrames": "\(compactLiveActivityFrames.count)",
                        "prevSig": self.lastLiveActivitySignature,
                        "newSig": newLiveActivitySig
                    ]
                )
            }
            self.lastLiveActivitySignature = newLiveActivitySig
            self.lastLiveActivityIsExpanded = liveActivityIsExpanded
            self.lastLiveActivityFrames = compactLiveActivityFrames
            self.axElementsBySnapshotID = newAXMap
        } else {
            for (k, v) in newAXMap {
                self.axElementsBySnapshotID[k] = v
            }
        }

        var deduped: [String: MenuBarItemSnapshot] = [:]
        for item in snapshots {
            let dedupKey = item.key.canonicalID
            if let existing = deduped[dedupKey] {
                if existing.isOffscreen && !item.isOffscreen {
                    deduped[dedupKey] = item
                }
            } else {
                deduped[dedupKey] = item
            }
        }

        return deduped.values.sorted { lhs, rhs in
            if abs(lhs.bounds.x - rhs.bounds.x) > 0.5 {
                return lhs.bounds.x > rhs.bounds.x
            }
            return lhs.key.canonicalID < rhs.key.canonicalID
        }
    }

    struct SystemFocusAXState {
        let frame: CGRect
        let title: String
        let description: String
        let identifier: String
    }

    @discardableResult
    func refreshSnapshotsIfAuthorized(
        for items: [MenuBarItemSnapshot],
        enabled: Bool,
        watchConfig: ShowForUpdatesConfig,
        isAllExpandedForOrganizing: Bool = false,
        allowUncachedDuringOverflow: Bool = false,
        allowTargetedCompatDuringExpandedOverflow: Bool = false,
        forceRecapture: Bool = false,
        allowPeriodicOnscreenRefresh: Bool = true,
        ownStatusItemFrames: [CGRect] = [],
        rescanBoundsProvider: (@MainActor () -> [String: CodableRect])? = nil
    ) async -> [MenuBarItemSnapshot] {
        var changedItems: [MenuBarItemSnapshot] = []
        let now = Date()

        for item in items where item.section == .hidden &&
            item.isOffscreen &&
            watchConfig.watches(canonicalID: item.key.canonicalID) &&
            item.key.axIdentifier != "ControlCenter.Clock" {
            let sig = "\(item.axTitle)|\(item.axDescription)"
            if sig != "|" {
                if let oldSig = previousSignatures[item.key.canonicalID], oldSig != "|", oldSig != sig {
                    let lastTrigger = lastUpdateTriggerAt[item.key.canonicalID] ?? .distantPast
                    if now.timeIntervalSince(lastTrigger) > 30.0 {
                        lastUpdateTriggerAt[item.key.canonicalID] = now
                        changedItems.append(item)
                    }
                }
                previousSignatures[item.key.canonicalID] = sig
            }
        }

        guard enabled, hasScreenRecordingPermission(), !isCapturingSnapshots else { return changedItems }
        if !forceRecapture && isHidingLayoutTransitioning {
            return changedItems
        }

        let captureGeneration = captureGenerationGate.currentGeneration
        let onscreenItems = items.filter {
            !$0.isOffscreen && $0.bounds.width > 1.5 && $0.bounds.width <= 280
                && (forceRecapture
                    || snapshotCacheByCanonicalID[$0.key.canonicalID] == nil
                    || staleGlyphCanonicalIDs.contains($0.key.canonicalID)
                    || hasVisualSignatureChangedEligibleForRecapture($0, now: now)
                    || (allowPeriodicOnscreenRefresh
                        && needsFreshGlyph(for: $0.key.canonicalID, maxAgeSeconds: 180.0)))
        }
        for item in onscreenItems {
            pendingSignatureByCanonicalID[item.key.canonicalID] = Self.visualSignature(of: item)
        }
        if forceRecapture {
            phase2MissCooldownByCanonicalID.removeAll()
        }
        let uncachedOffscreenItems = items.filter { item in
            guard item.isOffscreen,
                  snapshotCacheByCanonicalID[item.key.canonicalID] == nil,
                  (item.windowID > 0 || item.pid > 0) else {
                return false
            }
            if !forceRecapture,
               let cooldown = phase2MissCooldownByCanonicalID[item.key.canonicalID],
               now < cooldown.until,
               !(item.windowID > 0 && !cooldown.hadWindowID) {
                return false
            }
            return true
        }
        guard !onscreenItems.isEmpty || !uncachedOffscreenItems.isEmpty else { return changedItems }

        // Avoid waking ScreenCaptureKit when there are zero onscreen items to capture and every
        // uncached offscreen candidate lacks a live layer-25 menu bar window (e.g. macOS 27 concealed apps).
        if onscreenItems.isEmpty && !uncachedOffscreenItems.isEmpty && uncachedOffscreenItems.allSatisfy({ $0.windowID == 0 }) {
            var candidatePIDs = Set(uncachedOffscreenItems.map(\.pid).filter { $0 > 0 })
            let candidateBundles = uncachedOffscreenItems.map(\.bundleIdentifier).filter { !$0.isEmpty }
            if !candidateBundles.isEmpty {
                for entry in RunningAppCache.shared.entriesByPID.values {
                    guard let entryBid = entry.bundleIdentifier, !entryBid.isEmpty else { continue }
                    if candidateBundles.contains(where: { BundleIdentityMatcher.isDirectCompanionHelper(entryBid, $0) }) {
                        candidatePIDs.insert(entry.pid)
                    }
                }
            }
            if !Self.hasAnyLayer25MenuBarWindow(forPIDs: candidatePIDs) {
                let cooldownUntil = now.addingTimeInterval(phase2MissCooldownTTL)
                for item in uncachedOffscreenItems {
                    phase2MissCooldownByCanonicalID[item.key.canonicalID] = (until: cooldownUntil, hadWindowID: false)
                }
                return changedItems
            }
        }

        isCapturingSnapshots = true
        defer { isCapturingSnapshots = false }

        let currentScreens = NSScreen.screens
        let fallbackScale = NSScreen.main?.backingScaleFactor ?? 2.0
        func scale(for scDisplay: SCDisplay) -> CGFloat {
            Self.backingScale(for: scDisplay, screens: currentScreens, fallback: fallbackScale)
        }
        func scale(forQuartzRect rect: CGRect, displays: [SCDisplay]) -> CGFloat {
            if let display = displays.first(where: { $0.frame.intersects(rect) }) {
                return scale(for: display)
            }
            if let screen = ScreenMenuBarBounds.quartzScreen(for: rect, in: currentScreens) {
                return screen.backingScaleFactor
            }
            return fallbackScale
        }
        let cacheDir = iconCacheDir
        let overflowRefs = overflowReferenceMasks
        let overflowFrames = lastOverflowIndicatorFrames
        let liveActivityFrames = lastLiveActivityFrames

        func overlapsSignificantly(_ a: CGRect, _ b: CGRect) -> Bool {
            let inter = a.intersection(b)
            guard !inter.isNull, inter.width > 0 else { return false }
            if inter.width > 2.0 && inter.height > 2.0 { return true }
            return a.contains(CGPoint(x: b.midX, y: b.midY)) || b.contains(CGPoint(x: a.midX, y: a.midY))
        }

        let liveActivityTransitioning = isLiveActivityTransitioning
        let stripDecision = MenuBarSnapshotCaptureSafety.evaluateStripCaptureSafety(
            sawOverflowIndicator: lastScanSawOverflowIndicator,
            isOverflowExpanded: lastOverflowIsExpanded,
            isAllExpandedForOrganizing: isAllExpandedForOrganizing,
            allowUncachedDuringOverflow: allowUncachedDuringOverflow,
            allowTargetedCompatDuringExpandedOverflow: allowTargetedCompatDuringExpandedOverflow,
            isLiveActivityExpanded: lastLiveActivityIsExpanded,
            isLiveActivityTransitioning: liveActivityTransitioning
        )
        if stripDecision == .blockAll && !forceRecapture && (lastLiveActivityIsExpanded || liveActivityTransitioning) {
            return changedItems
        }
        DiagnosticRecorder.shared.record(
            .snapshots,
            "Snapshot refresh starting",
            metadata: [
                "onscreenCount": "\(onscreenItems.count)",
                "decision": "\(stripDecision)",
                "sawOverflow": "\(lastScanSawOverflowIndicator)",
                "overflowExpanded": "\(lastOverflowIsExpanded)",
                "liveActivityExpanded": "\(lastLiveActivityIsExpanded)",
                "liveActivityTransitioning": "\(liveActivityTransitioning)",
                "forceRecapture": "\(forceRecapture)"
            ]
        )

        var obstructedSnapshotIDs = Set<String>()
        let paddedOwnFrames = ownStatusItemFrames.map { $0.insetBy(dx: -3.0, dy: 0) }
        let screensSnapshot = NSScreen.screens

        for (idx, item) in onscreenItems.enumerated() {
            let r = item.bounds.cgRect
            let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: r, in: screensSnapshot)
            if zones.intersectsPhysicalNotch(r) || Double(r.minX) < zones.screenMinX + 4.0 {
                obstructedSnapshotIDs.insert(item.id)
                continue
            }
            let isCleanlyLeftOfNotch = zones.isCleanlyLeftOfNotch(r)
            if stripDecision != .allowUncachedTargetedCompatOnly,
               !isCleanlyLeftOfNotch,
               lastScanSawOverflowIndicator,
               let sameOverflowRight = ScreenMenuBarBounds.sameScreenOverflowRightEdge(
                   for: r,
                   overflowFrames: overflowFrames,
                   in: screensSnapshot
               ),
               Double(r.minX) < sameOverflowRight + 4.0 {
                obstructedSnapshotIDs.insert(item.id)
                continue
            }
            if paddedOwnFrames.contains(where: { overlapsSignificantly(r, $0) })
                || overflowFrames.contains(where: { overlapsSignificantly(r, $0) })
                || liveActivityFrames.contains(where: { overlapsSignificantly(r, $0) }) {
                obstructedSnapshotIDs.insert(item.id)
                continue
            }
            for (otherIdx, other) in onscreenItems.enumerated() where otherIdx != idx {
                if overlapsSignificantly(r, other.bounds.cgRect) {
                    obstructedSnapshotIDs.insert(item.id)
                    break
                }
            }
        }

        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(
                true,
                onScreenWindowsOnly: false
            )
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let excludedOwnWindows = shareable.windows.filter { $0.owningApplication?.processID == ownPID }
            let scWindowsByID = Dictionary(
                shareable.windows.map { (UInt32($0.windowID), $0) },
                uniquingKeysWith: { first, _ in first }
            )

            var capturedResults: [CapturedGlyphResult] = []
            var capturedCanonicalIDs = Set<String>()
            var dedicatedWindowAttemptedIDs = Set<String>()

            // PHASE 1A (Bartender 7 Preferred Path): Capture individual non-obstructed third-party SCWindows
            // with native transparency, ignoreGlobalClipSingleWindow & ignoreShadowsSingleWindow (zero wallpaper box!).
            // Strictly verify `owningApplication?.processID == item.pid` so a mismatched/recycled windowID
            // can never capture another app's glyph (e.g. Maccy capturing QQ).
            var phase1ACaptures: [(canonicalID: String, cgImage: CGImage, logicalWidth: Double, logicalHeight: Double)] = []
            for item in onscreenItems where !obstructedSnapshotIDs.contains(item.id)
                && !item.isSystemItem
                && item.windowID > 0 {
                guard let scWindow = scWindowsByID[item.windowID],
                      scWindow.owningApplication?.processID == item.pid,
                      scWindow.frame.width <= 400 else { continue }
                dedicatedWindowAttemptedIDs.insert(item.key.canonicalID)
                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let config = SCStreamConfiguration()
                let wPt = max(4.0, scWindow.frame.width)
                let hPt = max(4.0, scWindow.frame.height)
                let winScale = scale(forQuartzRect: scWindow.frame, displays: shareable.displays)
                config.width = max(4, Int(wPt * winScale))
                config.height = max(4, Int(hPt * winScale))
                config.showsCursor = false
                config.capturesAudio = false
                config.ignoreShadowsSingleWindow = true
                if #available(macOS 14.2, *) {
                    config.ignoreGlobalClipSingleWindow = true
                }

                if let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
                   Self.isAspectRatioCompatible(cgImage: cgImage, targetWidth: item.bounds.width, targetHeight: item.bounds.height) {
                    phase1ACaptures.append((item.key.canonicalID, cgImage, item.bounds.width, item.bounds.height))
                }
            }
            if !phase1ACaptures.isEmpty {
                let pending1A = phase1ACaptures
                let batch1A = await Task.detached(priority: .userInitiated) {
                    var out: [CapturedGlyphResult] = []
                    out.reserveCapacity(pending1A.count)
                    for entry in pending1A {
                        if let processed = Self.processMenuBarGlyphCGImage(
                            from: entry.cgImage,
                            stripOpaqueMenuBarBackdrop: true,
                            overflowRefs: overflowRefs
                        ) {
                            out.append(
                                CapturedGlyphResult(
                                    canonicalID: entry.canonicalID,
                                    cgImage: processed.cgImage,
                                    logicalWidth: entry.logicalWidth,
                                    logicalHeight: entry.logicalHeight,
                                    isTemplate: processed.isTemplate,
                                    pixelHash: processed.pixelHash
                                )
                            )
                        }
                    }
                    return out
                }.value
                for res in batch1A {
                    capturedCanonicalIDs.insert(res.canonicalID)
                    capturedResults.append(res)
                }
            }

            // PHASE 1B (Single-Shot Strip Capture Fallback):
            // Capture the display top menu bar strip ONCE for Control Center extras and any remaining non-obstructed onscreen items.
            var itemsByDisplayID: [CGDirectDisplayID: (display: SCDisplay, items: [MenuBarItemSnapshot])] = [:]
            if stripDecision != .blockAll {
                for item in onscreenItems where !capturedCanonicalIDs.contains(item.key.canonicalID) && !obstructedSnapshotIDs.contains(item.id) {
                    if !forceRecapture && dedicatedWindowAttemptedIDs.contains(item.key.canonicalID) {
                        continue
                    }
                    if stripDecision == .allowUncachedRightOfOverflowOnly {
                        let r = item.bounds.cgRect
                        let zones = ScreenMenuBarBounds.topBarZones(forQuartzRect: r, in: screensSnapshot)
                        let isCleanlyLeftOfNotch = zones.isCleanlyLeftOfNotch(r)
                        if !isCleanlyLeftOfNotch,
                           lastScanSawOverflowIndicator,
                           let sameOverflowRight = ScreenMenuBarBounds.sameScreenOverflowRightEdge(
                               for: r,
                               overflowFrames: overflowFrames,
                               in: screensSnapshot
                           ),
                           Double(item.bounds.x) < sameOverflowRight + 4.0 {
                            continue
                        }
                    } else if stripDecision == .allowUncachedTargetedCompatOnly {
                        guard snapshotCacheByCanonicalID[item.key.canonicalID] == nil else { continue }
                        let r = item.bounds.cgRect
                        if overflowFrames.contains(where: { overlapsSignificantly(r, $0) }) {
                            continue
                        }
                    }
                    if let display = shareable.displays.first(where: { $0.frame.intersects(item.bounds.cgRect) }) {
                        if itemsByDisplayID[display.displayID] == nil {
                            itemsByDisplayID[display.displayID] = (display, [item])
                        } else {
                            itemsByDisplayID[display.displayID]?.items.append(item)
                        }
                    }
                }
            }

            for (_, group) in itemsByDisplayID {
                let display = group.display
                let groupItems = group.items
                let maxItemBottom = groupItems.map { ($0.bounds.y - display.frame.minY) + $0.bounds.height }.max() ?? 38.0
                let stripHeightPt = max(32.0, min(64.0, ceil(maxItemBottom) + 2.0))
                let stripWidthPt = max(64.0, display.frame.width)

                let filter = SCContentFilter(display: display, excludingWindows: excludedOwnWindows)
                let config = SCStreamConfiguration()
                let displayScale = scale(for: display)
                config.sourceRect = CGRect(x: 0, y: 0, width: stripWidthPt, height: stripHeightPt)
                config.width = max(64, Int(stripWidthPt * displayScale))
                config.height = max(32, Int(stripHeightPt * displayScale))
                config.showsCursor = false
                config.capturesAudio = false

                guard !Task.isCancelled else { break }
                let preBounds = rescanBoundsProvider?()
                guard let stripImage = try? await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                ) else { continue }
                let postBounds = rescanBoundsProvider?()
                if lastOverflowIsExpanded && stripDecision != .allowUncachedTargetedCompatOnly {
                    continue
                }
                if stripDecision == .allowAll && lastScanSawOverflowIndicator {
                    continue
                }

                var atomicCropItems: [(item: MenuBarItemSnapshot, bounds: CodableRect)] = []
                atomicCropItems.reserveCapacity(groupItems.count)
                for item in groupItems {
                    if let preBounds, let postBounds {
                        guard let pre = preBounds[item.key.canonicalID],
                              let post = postBounds[item.key.canonicalID],
                              ScreenMenuBarBounds.isOnscreen(post),
                              abs(pre.x - item.bounds.x) <= 0.5,
                              abs(pre.width - item.bounds.width) <= 0.5,
                              abs(pre.x - post.x) <= 0.5,
                              abs(pre.width - post.width) <= 0.5 else {
                            continue
                        }
                        atomicCropItems.append((item, post))
                    } else {
                        atomicCropItems.append((item, item.bounds))
                    }
                }
                guard !atomicCropItems.isEmpty else { continue }

                let displayMinX = display.frame.minX
                let displayMinY = display.frame.minY
                let stripActualScaleX = CGFloat(stripImage.width) / stripWidthPt
                let stripActualScaleY = CGFloat(stripImage.height) / stripHeightPt

                let batch: [CapturedGlyphResult] = await Task.detached(priority: .userInitiated) {
                    var out: [CapturedGlyphResult] = []
                    out.reserveCapacity(atomicCropItems.count)
                    for entry in atomicCropItems {
                        let item = entry.item
                        let b = entry.bounds
                        let relX = max(0.0, b.x - displayMinX)
                        let itemHeight = max(2.0, b.height)
                        let cropH = max(22.0, itemHeight)
                        let relY = max(0.0, min(stripHeightPt - cropH, (b.y - displayMinY + itemHeight * 0.5) - cropH * 0.5))
                        let cropRect = CGRect(
                            x: floor(relX * stripActualScaleX),
                            y: floor(relY * stripActualScaleY),
                            width: max(4.0, ceil(b.width * stripActualScaleX)),
                            height: max(4.0, ceil(cropH * stripActualScaleY))
                        ).intersection(CGRect(x: 0, y: 0, width: stripImage.width, height: stripImage.height))

                        guard cropRect.width >= 4, cropRect.height >= 4,
                              let slice = stripImage.cropping(to: cropRect) else {
                            continue
                        }
                        if let processed = Self.processMenuBarGlyphCGImage(
                            from: slice,
                            stripOpaqueMenuBarBackdrop: true,
                            overflowRefs: overflowRefs
                        ) {
                            out.append(
                                CapturedGlyphResult(
                                    canonicalID: item.key.canonicalID,
                                    cgImage: processed.cgImage,
                                    logicalWidth: b.width,
                                    logicalHeight: Double(cropH),
                                    isTemplate: processed.isTemplate,
                                    pixelHash: processed.pixelHash
                                )
                            )
                        }
                    }
                    return out
                }.value
                capturedResults.append(contentsOf: batch)
            }

            // PHASE 2: Best-effort single-window SCK capture ONLY for uncached offscreen hidden items.
            if !uncachedOffscreenItems.isEmpty {
                var scMenuBarWindowsByPID: [Int32: [SCWindow]] = [:]
                for win in shareable.windows where win.windowLayer == 25 {
                    guard let ownerPID = win.owningApplication?.processID,
                          win.frame.width > 1.5, win.frame.width <= 280,
                          win.frame.height > 4, win.frame.height <= 68 else { continue }
                    scMenuBarWindowsByPID[ownerPID, default: []].append(win)
                }

                var phase2Captures: [(canonicalID: String, cgImage: CGImage, logicalWidth: Double, logicalHeight: Double)] = []
                for item in uncachedOffscreenItems {
                    let scWindow: SCWindow? = (item.windowID > 0 ? scWindowsByID[item.windowID] : nil)
                        ?? (scMenuBarWindowsByPID[item.pid]?.count == 1 ? scMenuBarWindowsByPID[item.pid]?[0] : nil)
                    guard let scWindow, scWindow.frame.width <= 400 else { continue }
                    let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                    let config = SCStreamConfiguration()
                    let wPt = max(16.0, scWindow.frame.width)
                    let hPt = max(16.0, scWindow.frame.height)
                    let winScale = scale(forQuartzRect: scWindow.frame, displays: shareable.displays)
                    config.width = max(16, Int(wPt * winScale))
                    config.height = max(16, Int(hPt * winScale))
                    config.showsCursor = false
                    config.capturesAudio = false
                    config.ignoreShadowsSingleWindow = true
                    if #available(macOS 14.2, *) {
                        config.ignoreGlobalClipSingleWindow = true
                    }
                    if let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                        phase2Captures.append((item.key.canonicalID, cgImage, wPt, hPt))
                    }
                }
                if !phase2Captures.isEmpty {
                    let pending2 = phase2Captures
                    let batch2 = await Task.detached(priority: .userInitiated) {
                        var out: [CapturedGlyphResult] = []
                        out.reserveCapacity(pending2.count)
                        for entry in pending2 {
                            if let processed = Self.processMenuBarGlyphCGImage(
                                from: entry.cgImage,
                                stripOpaqueMenuBarBackdrop: true,
                                overflowRefs: overflowRefs
                            ),
                               // Trust clean monochrome masks and natively transparent single-window captures;
                               // otherwise fall back to the app's own icon.
                               (processed.isTemplate || processed.hadTransparentBackdrop) {
                                out.append(
                                    CapturedGlyphResult(
                                        canonicalID: entry.canonicalID,
                                        cgImage: processed.cgImage,
                                        logicalWidth: entry.logicalWidth,
                                        logicalHeight: entry.logicalHeight,
                                        isTemplate: processed.isTemplate,
                                        pixelHash: processed.pixelHash
                                    )
                                )
                            }
                        }
                        return out
                    }.value
                    capturedResults.append(contentsOf: batch2)
                }
            }

            if !uncachedOffscreenItems.isEmpty {
                let capturedIDs = Set(capturedResults.map(\.canonicalID))
                let missCooldownUntil = Date().addingTimeInterval(phase2MissCooldownTTL)
                for item in uncachedOffscreenItems where !capturedIDs.contains(item.key.canonicalID) {
                    phase2MissCooldownByCanonicalID[item.key.canonicalID] = (
                        until: missCooldownUntil,
                        hadWindowID: item.windowID > 0
                    )
                }
            }

            guard captureGenerationGate.canCommit(generation: captureGeneration) else {
                return changedItems
            }

            if !capturedResults.isEmpty {
                hasConfirmedLiveScreenCapture = true
                onSnapshotsUpdated?()
                let capturedAt = Date()
                var indexChanged = false
                var pendingDiskWrites: [(cgImage: CGImage, filename: String)] = []
                for item in capturedResults {
                    phase2MissCooldownByCanonicalID.removeValue(forKey: item.canonicalID)
                    let nsImage = NSImage(
                        cgImage: item.cgImage,
                        size: NSSize(width: item.logicalWidth, height: item.logicalHeight)
                    )
                    nsImage.isTemplate = item.isTemplate
                    snapshotCacheByCanonicalID[item.canonicalID] = nsImage
                    staleGlyphCanonicalIDs.remove(item.canonicalID)
                    lastCapturedAtByCanonicalID[item.canonicalID] = capturedAt
                    let aspect = item.logicalWidth / max(1.0, item.logicalHeight)
                    if let newFP = Self.downsampleRGBA16x16(cgImage: item.cgImage) {
                        if !forceRecapture,
                           let threshold = visualBadgeDiffThresholdPercent,
                           let prevFP = glyphFingerprintsByCanonicalID[item.canonicalID],
                           let prevAspect = lastCapturedAspectByCanonicalID[item.canonicalID],
                           abs(aspect - prevAspect) <= 0.25 {
                            let diff = GlyphPixelDiffDetector.differencePercent(
                                previousRGBA16x16: prevFP,
                                currentRGBA16x16: newFP
                            )
                            let lastTrigger = lastUpdateTriggerAt[item.canonicalID] ?? .distantPast
                            if diff >= threshold && capturedAt.timeIntervalSince(lastTrigger) > 30.0 {
                                lastUpdateTriggerAt[item.canonicalID] = capturedAt
                                pendingVisualBadgeUpdatedIDs.insert(item.canonicalID)
                            }
                        }
                        glyphFingerprintsByCanonicalID[item.canonicalID] = newFP
                        lastCapturedAspectByCanonicalID[item.canonicalID] = aspect
                    }
                    if let sig = pendingSignatureByCanonicalID.removeValue(forKey: item.canonicalID) {
                        lastCapturedSignatureByCanonicalID[item.canonicalID] = sig
                    }

                    let filename = Self.safeCacheFilename(for: item.canonicalID)
                    let meta = DiskGlyphMeta(
                        filename: filename,
                        width: item.logicalWidth,
                        height: item.logicalHeight,
                        isTemplate: item.isTemplate,
                        lastSeenAtEpoch: capturedAt.timeIntervalSince1970
                    )
                    let existingMeta = diskIndex[item.canonicalID]
                    let structuralMetaChanged = existingMeta == nil
                        || existingMeta?.filename != meta.filename
                        || existingMeta?.isTemplate != meta.isTemplate
                    let sizeChanged = existingMeta.map {
                        abs($0.width - meta.width) > 1.0 || abs($0.height - meta.height) > 1.0
                    } ?? true
                    let hashChanged = lastWrittenGlyphHashByCanonicalID[item.canonicalID] != item.pixelHash
                    let diskWriteCooldownElapsed = capturedAt.timeIntervalSince(lastDiskWriteAtByCanonicalID[item.canonicalID] ?? .distantPast) >= dynamicDiskWriteMinInterval
                    let shouldWriteToDisk = (hashChanged || structuralMetaChanged || forceRecapture)
                        && (structuralMetaChanged || forceRecapture || diskWriteCooldownElapsed)
                    if shouldWriteToDisk {
                        lastWrittenGlyphHashByCanonicalID[item.canonicalID] = item.pixelHash
                        lastDiskWriteAtByCanonicalID[item.canonicalID] = capturedAt
                        pendingDiskWrites.append((item.cgImage, filename))
                        let lastSeenStale = existingMeta.map { capturedAt.timeIntervalSince1970 - ($0.lastSeenAtEpoch ?? 0) > 86_400 } ?? true
                        if structuralMetaChanged || sizeChanged || lastSeenStale {
                            diskIndex[item.canonicalID] = meta
                            indexChanged = true
                        }
                    } else if let prev = existingMeta, capturedAt.timeIntervalSince1970 - (prev.lastSeenAtEpoch ?? 0) > 86_400 {
                        var updated = prev
                        updated.lastSeenAtEpoch = capturedAt.timeIntervalSince1970
                        diskIndex[item.canonicalID] = updated
                        indexChanged = true
                    }
                }
                DiagnosticRecorder.shared.record(
                    .snapshots,
                    "Snapshot refresh captured glyphs",
                    metadata: [
                        "capturedCount": "\(capturedResults.count)",
                        "diskWriteCount": "\(pendingDiskWrites.count)"
                    ]
                )
                if !pendingDiskWrites.isEmpty || indexChanged {
                    let snapshotIndex = indexChanged ? diskIndex : nil
                    let indexName = diskIndexFilename
                    let writes = pendingDiskWrites
                    diskIOQueue.async {
                        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                        for entry in writes {
                            Self.writePNGToDisk(cgImage: entry.cgImage, url: cacheDir.appendingPathComponent(entry.filename))
                        }
                        if let snapshotIndex, let data = try? JSONEncoder().encode(snapshotIndex) {
                            try? data.write(to: cacheDir.appendingPathComponent(indexName), options: .atomic)
                        }
                    }
                }
            }
        } catch {
            DiagnosticRecorder.shared.record(
                .snapshots,
                level: .warn,
                "Snapshot refresh failed",
                metadata: ["error": error.localizedDescription]
            )
            // Retain cached/fallback visuals silently if capture fails.
        }

        return changedItems
    }

    private nonisolated static func isEffectivelyBlank(_ buf: RGBAGlyphBuffer) -> Bool {
        guard buf.width >= 2, buf.height >= 2 else { return true }
        var nonEmpty = 0
        for idx in stride(from: 3, to: buf.pixels.count, by: 4) {
            if buf.pixels[idx] > 10 {
                nonEmpty += 1
                if nonEmpty >= 4 { return false }
            }
        }
        return true
    }

    /// Returns true if every sampled pixel in `cgImage` is fully transparent (Ice `isTransparent()` guard).
    private nonisolated static func isCGImageEffectivelyBlank(_ cgImage: CGImage) -> Bool {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else { return false }
        return isEffectivelyBlank(buf)
    }

    /// Checks whether a running process currently exposes any menu bar window or AXExtrasMenuBar status item.
    func hasMenuBarStatusItem(pid: Int32) -> Bool {
        let merged = Self.mergedMenuBarRawWindows()
        let serverIDs = merged.serverIDs
        for dict in merged.windows {
            guard let layer = (dict[kCGWindowLayer as String] as? NSNumber)?.intValue else { continue }
            let winNum = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            guard layer == 25 || layer == 101 || (layer != 24 && serverIDs.contains(winNum)) else { continue }
            guard let ownerPID = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, ownerPID == pid else { continue }
            guard let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width <= 520, bounds.height <= 68 else { continue }
            let windowName = (dict[kCGWindowName as String] as? String) ?? ""
            if windowName == "SystemStatusItemClone" { continue }
            if bounds.width > 1.5 && bounds.height > 4 {
                return true
            }
            if serverIDs.contains(winNum) && (layer == 25 || layer == 101) && !windowName.isEmpty {
                return true
            }
        }
        if AXIsProcessTrusted() {
            return !readAXExtrasMenuBar(for: pid).children.isEmpty
        }
        return false
    }

    /// Reconstructs a live offscreen snapshot for a saved hidden/alwaysHidden app that is running
    /// (for example right after quit+relaunch while Douhua Bar is collapsed on macOS 27).
    func reconstructRunningSavedItem(
        canonicalID: String,
        savedSection: MenuBarSection,
        app: RunningAppCache.Entry,
        instanceOrdinal: Int = 1
    ) -> MenuBarItemSnapshot {
        let baseCanonical = instanceOrdinal >= 2
            ? MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: canonicalID)
            : canonicalID
        let parts = baseCanonical.components(separatedBy: "::")
        let bundleID = parts.first ?? (app.bundleIdentifier ?? baseCanonical)
        let token = parts.count > 1 ? parts.dropFirst().joined(separator: "::") : ""
        let ownerName = app.localizedName ?? bundleID
        let baseDisplay = friendlyDisplayName(bundleID: bundleID, ownerName: token.isEmpty ? ownerName : token)
        let baseTitle = token.isEmpty ? baseDisplay : token
        let key: MenuBarItemKey
        let display: String
        if instanceOrdinal >= 2 {
            key = MenuBarItemKey(
                bundleIdentifier: bundleID,
                itemTitle: baseTitle,
                axIdentifier: "\(baseTitle)#inst\(instanceOrdinal)"
            )
            display = "\(baseDisplay) #\(instanceOrdinal)"
        } else {
            key = MenuBarItemKey(bundleIdentifier: bundleID, itemTitle: baseTitle, axIdentifier: token)
            display = baseDisplay
        }
        return MenuBarItemSnapshot(
            key: key,
            displayName: display,
            ownerName: ownerName,
            bundleIdentifier: bundleID,
            pid: app.pid,
            windowID: 0,
            bounds: CodableRect(ScreenMenuBarBounds.offscreenSentinelRect()),
            section: savedSection,
            isMovable: isItemMovable(bundleID: bundleID, rawTitle: display, axIdentifier: key.axIdentifier),
            isSystemItem: isSystemBundle(bundleID),
            isOffscreen: true
        )
    }

    func reconstructFromTemplate(
        _ template: PersistedStatusItemTemplate,
        savedSection: MenuBarSection,
        app: RunningAppCache.Entry,
        instanceOrdinal: Int = 1
    ) -> MenuBarItemSnapshot {
        let bundleID = template.bundleIdentifier
        let ownerName = app.localizedName ?? template.ownerName
        let key: MenuBarItemKey
        let display: String
        if instanceOrdinal >= 2 {
            let baseToken = template.key.axIdentifier.isEmpty ? template.key.itemTitle : template.key.axIdentifier
            key = MenuBarItemKey(
                bundleIdentifier: bundleID,
                itemTitle: template.key.itemTitle,
                axIdentifier: "\(baseToken)#inst\(instanceOrdinal)"
            )
            display = "\(template.displayName) #\(instanceOrdinal)"
        } else {
            key = template.key
            display = template.displayName
        }
        return MenuBarItemSnapshot(
            key: key,
            displayName: display,
            ownerName: ownerName,
            bundleIdentifier: bundleID,
            pid: app.pid,
            windowID: 0,
            bounds: CodableRect(ScreenMenuBarBounds.offscreenSentinelRect()),
            section: savedSection,
            isMovable: template.isMovable,
            isSystemItem: isSystemBundle(bundleID),
            isOffscreen: true
        )
    }

    /// Bartender 7 aspect-ratio check (`FUN_100413acc`): ensures captured window glyphs match menu bar bounds.
    private nonisolated static func isAspectRatioCompatible(
        cgImage: CGImage,
        targetWidth: Double,
        targetHeight: Double
    ) -> Bool {
        guard cgImage.height > 0, targetWidth > 0, targetHeight > 0 else { return false }
        let projectedWidth = targetHeight * (Double(cgImage.width) / Double(cgImage.height))
        return abs(projectedWidth - targetWidth) <= max(targetWidth * 0.08, 4.0)
    }

    private nonisolated static func isClippedEdgeSliver(_ buf: RGBAGlyphBuffer) -> Bool {
        let w = buf.width
        let h = buf.height
        guard w >= 8, h >= 8 else { return false }
        let bytesPerRow = buf.bytesPerRow
        let pixels = buf.pixels

        var minX = w
        var maxX = -1
        var minY = h
        var maxY = -1
        var fgCount = 0

        for y in 0..<h {
            for x in 0..<w {
                let a = pixels[y * bytesPerRow + x * 4 + 3]
                if a > 24 {
                    fgCount += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        return GlyphArtifactValidator.isClippedEdgeSliver(
            foregroundMinX: minX,
            foregroundMaxX: maxX,
            foregroundCount: fgCount,
            foregroundMinY: minY,
            foregroundMaxY: maxY,
            width: w,
            height: h
        )
    }

    nonisolated static func isClippedEdgeSliverCGImage(_ cgImage: CGImage) -> Bool {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else { return false }
        return isClippedEdgeSliver(buf)
    }

    private nonisolated static func isNeighborContaminatedEdgeCrop(_ buf: RGBAGlyphBuffer) -> Bool {
        let w = buf.width
        let h = buf.height
        guard w >= 16, w <= 120, h >= 16 else { return false }
        let bytesPerRow = buf.bytesPerRow
        let pixels = buf.pixels

        var columnForegroundCounts = [Int](repeating: 0, count: w)
        for y in 0..<h {
            let rowBase = y * bytesPerRow
            for x in 0..<w {
                if pixels[rowBase + x * 4 + 3] > 24 {
                    columnForegroundCounts[x] += 1
                }
            }
        }
        return GlyphArtifactValidator.isNeighborContaminatedEdgeCrop(
            width: w,
            height: h,
            columnForegroundCounts: columnForegroundCounts,
            leftEdgeForegroundCount: columnForegroundCounts[0],
            rightEdgeForegroundCount: columnForegroundCounts[w - 1]
        )
    }

    nonisolated static func isNeighborContaminatedEdgeCropCGImage(_ cgImage: CGImage) -> Bool {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else { return false }
        return isNeighborContaminatedEdgeCrop(buf)
    }

    /// Bartender 7 blank & solid-wallpaper rejection (`FUN_100413180`):
    /// samples up to `<= 24x24` sRGB points directly from the decoded RGBA buffer and rejects empty images
    /// or uniform solid wallpaper rectangles (>92% visible, luma/alpha range <= 7).
    private nonisolated static func isUsableGlyph(_ buf: RGBAGlyphBuffer) -> Bool {
        let w = buf.width
        let h = buf.height
        let tw = min(24, w)
        let th = min(24, h)
        guard tw >= 1, th >= 1 else { return false }
        let bpr = buf.bytesPerRow
        let pixels = buf.pixels

        var visible = 0
        var minLuma = 255
        var maxLuma = 0
        var minAlpha = 255
        var maxAlpha = 0

        for sy in 0..<th {
            let y = th > 1 ? (sy * (h - 1)) / (th - 1) : 0
            let rowBase = y * bpr
            for sx in 0..<tw {
                let x = tw > 1 ? (sx * (w - 1)) / (tw - 1) : 0
                let idx = rowBase + x * 4
                let a = Int(pixels[idx + 3])
                guard a > 8 else { continue }
                visible += 1
                let r = Int(pixels[idx])
                let g = Int(pixels[idx + 1])
                let b = Int(pixels[idx + 2])
                let luma = (299 * r + 587 * g + 114 * b) / 1000
                if luma < minLuma { minLuma = luma }
                if luma > maxLuma { maxLuma = luma }
                if a < minAlpha { minAlpha = a }
                if a > maxAlpha { maxAlpha = a }
            }
        }

        if visible == 0 { return false }
        let coverage = Double(visible) / Double(tw * th)
        if coverage > 0.92 && (maxLuma - minLuma) <= 7 && (maxAlpha - minAlpha) <= 7 {
            return false
        }
        return true
    }

    nonisolated static func isUsableGlyphCGImage(_ cgImage: CGImage) -> Bool {
        guard let buf = RGBAGlyphBuffer(cgImage: cgImage) else { return true }
        return isUsableGlyph(buf)
    }

    /// Extracts transparent menu bar glyphs from macOS 27 display-composited slices off the main thread
    /// using a SINGLE RGBA decode buffer across blank/sliver/contamination/chevron/hash checks.
    private nonisolated static func processMenuBarGlyphCGImage(
        from cgImage: CGImage,
        stripOpaqueMenuBarBackdrop: Bool,
        overflowRefs: [OverflowGlyphMask]
    ) -> (cgImage: CGImage, isTemplate: Bool, hadTransparentBackdrop: Bool, pixelHash: UInt64)? {
        let w = cgImage.width
        let h = cgImage.height
        guard w >= 4, h >= 4,
              let inBuf = RGBAGlyphBuffer(cgImage: cgImage),
              !Self.isEffectivelyBlank(inBuf),
              Self.isUsableGlyph(inBuf) else {
            return nil
        }

        let bytesPerRow = inBuf.bytesPerRow
        let pixels = inBuf.pixels
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        let cornerIndices = [
            0,
            (w - 1) * 4,
            (h - 1) * bytesPerRow,
            (h - 1) * bytesPerRow + (w - 1) * 4
        ]
        let allCornersOpaque = cornerIndices.allSatisfy { pixels[$0 + 3] >= 245 }
        let hadTransparentBackdrop = !allCornersOpaque
        let shouldStrip = stripOpaqueMenuBarBackdrop && allCornersOpaque

        var foregroundCount = 0
        var colorfulForegroundCount = 0

        if shouldStrip {
            var bgRList: [Int] = []
            var bgGList: [Int] = []
            var bgBList: [Int] = []
            bgRList.reserveCapacity(w * 2)
            bgGList.reserveCapacity(w * 2)
            bgBList.reserveCapacity(w * 2)

            for x in 0..<w {
                for y in [0, h - 1] {
                    let i = y * bytesPerRow + x * 4
                    bgRList.append(Int(pixels[i]))
                    bgGList.append(Int(pixels[i + 1]))
                    bgBList.append(Int(pixels[i + 2]))
                }
            }
            bgRList.sort()
            bgGList.sort()
            bgBList.sort()
            let mid = bgRList.count / 2
            let bgR = Double(bgRList[mid])
            let bgG = Double(bgGList[mid])
            let bgB = Double(bgBList[mid])

            var edgeDevSum = 0.0
            for idx in 0..<bgRList.count {
                let d = max(abs(Double(bgRList[idx]) - bgR), abs(Double(bgGList[idx]) - bgG), abs(Double(bgBList[idx]) - bgB))
                edgeDevSum += d
            }
            let meanEdgeDev = edgeDevSum / Double(max(1, bgRList.count))

            guard meanEdgeDev < 28.0 else {
                return nil
            }

            let bgChroma = max(bgR, max(bgG, bgB)) - min(bgR, min(bgG, bgB))
            var stripped = pixels
            var solidInteriorCount = 0
            var colorfulInteriorCount = 0

            for y in 0..<h {
                for x in 0..<w {
                    let i = y * bytesPerRow + x * 4
                    let r = Double(pixels[i])
                    let g = Double(pixels[i + 1])
                    let b = Double(pixels[i + 2])
                    let dr = r - bgR
                    let dg = g - bgG
                    let db = b - bgB
                    let dist = sqrt((dr * dr + dg * dg + db * db) / 3.0)

                    if dist <= 6.0 {
                        stripped[i] = 0
                        stripped[i + 1] = 0
                        stripped[i + 2] = 0
                        stripped[i + 3] = 0
                    } else if dist < 24.0 {
                        let t = (dist - 6.0) / 18.0
                        let alpha = max(0.0, min(1.0, t))
                        let ur = max(0.0, min(255.0, (r - (1.0 - alpha) * bgR) / max(alpha, 0.14)))
                        let ug = max(0.0, min(255.0, (g - (1.0 - alpha) * bgG) / max(alpha, 0.14)))
                        let ub = max(0.0, min(255.0, (b - (1.0 - alpha) * bgB) / max(alpha, 0.14)))
                        stripped[i] = UInt8(ur * alpha)
                        stripped[i + 1] = UInt8(ug * alpha)
                        stripped[i + 2] = UInt8(ub * alpha)
                        stripped[i + 3] = UInt8(alpha * 255.0)
                        if alpha >= 0.55 {
                            foregroundCount += 1
                        }
                    } else {
                        stripped[i] = UInt8(max(0.0, min(255.0, r)))
                        stripped[i + 1] = UInt8(max(0.0, min(255.0, g)))
                        stripped[i + 2] = UInt8(max(0.0, min(255.0, b)))
                        stripped[i + 3] = 255
                        foregroundCount += 1
                        solidInteriorCount += 1
                        if dist >= 32.0 {
                            let maxC = max(r, max(g, b))
                            let minC = min(r, min(g, b))
                            let chroma = maxC - minC
                            let sat = maxC > 1 ? (chroma / maxC) : 0
                            if chroma > max(54.0, bgChroma + 36.0) && sat > 0.30 {
                                colorfulInteriorCount += 1
                            }
                        }
                    }
                }
            }

            guard foregroundCount >= 6 else {
                return nil
            }

            let isTemplateGlyph = colorfulInteriorCount < 10

            if isTemplateGlyph {
                for idx in stride(from: 0, to: stripped.count, by: 4) {
                    let a = stripped[idx + 3]
                    stripped[idx] = a
                    stripped[idx + 1] = a
                    stripped[idx + 2] = a
                }
            }

            let outBuf = RGBAGlyphBuffer(width: w, height: h, pixels: stripped)
            guard Self.isUsableGlyph(outBuf),
                  !Self.isClippedEdgeSliver(outBuf),
                  !Self.isNeighborContaminatedEdgeCrop(outBuf),
                  !OverflowChevronVisualMatcher.isOverflowChevronBuffer(outBuf, references: overflowRefs) else {
                return nil
            }
            let hash = Self.pixelHash(of: outBuf)
            guard let outCtx = CGContext(
                data: &stripped,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ),
               let outCG = outCtx.makeImage() else {
                return nil
            }
            return (outCG, isTemplateGlyph, hadTransparentBackdrop, hash)
        } else {
            for y in 0..<h {
                for x in 0..<w {
                    let i = y * bytesPerRow + x * 4
                    let a = Double(pixels[i + 3]) / 255.0
                    guard a >= 0.85 else { continue }
                    foregroundCount += 1
                    guard a >= 0.90 else { continue }
                    let r = Double(pixels[i]) / a
                    let g = Double(pixels[i + 1]) / a
                    let b = Double(pixels[i + 2]) / a
                    let maxC = max(r, max(g, b))
                    let minC = min(r, min(g, b))
                    let chroma = maxC - minC
                    let sat = maxC > 1 ? (chroma / maxC) : 0
                    if chroma > 52.0 && sat > 0.30 {
                        colorfulForegroundCount += 1
                    }
                }
            }
            guard foregroundCount >= 6,
                  !Self.isClippedEdgeSliver(inBuf),
                  !Self.isNeighborContaminatedEdgeCrop(inBuf),
                  !OverflowChevronVisualMatcher.isOverflowChevronBuffer(inBuf, references: overflowRefs) else {
                return nil
            }
            let hash = Self.pixelHash(of: inBuf)
            let colorfulRatio = Double(colorfulForegroundCount) / Double(foregroundCount)
            return (cgImage, colorfulRatio < 0.06 || colorfulForegroundCount < 18, hadTransparentBackdrop, hash)
        }
    }

    func needsFreshGlyph(for canonicalID: String, maxAgeSeconds: TimeInterval) -> Bool {
        guard snapshotCacheByCanonicalID[canonicalID] != nil else { return true }
        if staleGlyphCanonicalIDs.contains(canonicalID) { return true }
        guard let last = lastCapturedAtByCanonicalID[canonicalID] else { return true }
        return Date().timeIntervalSince(last) >= maxAgeSeconds
    }

    func hasVisualSignatureChanged(_ item: MenuBarItemSnapshot) -> Bool {
        let key = item.key.canonicalID
        if staleGlyphCanonicalIDs.contains(key) { return true }
        if let last = lastCapturedSignatureByCanonicalID[key] {
            return last != Self.visualSignature(of: item)
        }
        // For disk-loaded glyphs with no in-session capture signature yet, detect live width changes
        // (e.g. unread badge appearing or clearing) against the cached image width.
        if let cached = snapshotCacheByCanonicalID[key], item.bounds.width > 1.5 {
            return abs(Double(cached.size.width) - item.bounds.width) >= 4.0
        }
        return false
    }

    func hasVisualSignatureChangedEligibleForRecapture(_ item: MenuBarItemSnapshot, now: Date = Date()) -> Bool {
        guard hasVisualSignatureChanged(item) else { return false }
        if staleGlyphCanonicalIDs.contains(item.key.canonicalID) { return true }
        guard let lastCaptured = lastCapturedAtByCanonicalID[item.key.canonicalID] else { return true }
        return now.timeIntervalSince(lastCaptured) >= dynamicRecaptureMinInterval
    }

    @MainActor
    func liveOnscreenBounds(for targets: [MenuBarItemSnapshot]) -> [String: CodableRect] {
        guard !targets.isEmpty else { return [:] }
        var boundsByWindowID: [UInt32: CGRect] = [:]
        if targets.contains(where: { $0.windowID > 0 }),
           let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            boundsByWindowID.reserveCapacity(raw.count)
            for dict in raw {
                guard let winID = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      let boundsDict = dict[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                      rect.width > 1.5, rect.width <= 520, rect.height > 4, rect.height <= 68 else {
                    continue
                }
                boundsByWindowID[winID] = rect
            }
        }
        let axTrusted = AXIsProcessTrusted()
        var map: [String: CodableRect] = [:]
        for target in targets {
            if target.windowID > 0, let liveRect = boundsByWindowID[target.windowID] {
                let codable = CodableRect(liveRect)
                if ScreenMenuBarBounds.isOnscreen(codable) {
                    map[target.key.canonicalID] = codable
                }
                continue
            }
            if axTrusted, let axEl = axElementsBySnapshotID[target.id] {
                AXUIElementSetMessagingTimeout(axEl, 0.12)
                if let origin = Self.copyPointAttributeStatic(axEl, attribute: kAXPositionAttribute as CFString),
                   let size = Self.copySizeAttributeStatic(axEl, attribute: kAXSizeAttribute as CFString),
                   size.width > 1.5, size.height > 4 {
                    let rect = CGRect(origin: origin, size: size)
                    if ScreenMenuBarBounds.isOnscreen(rect) {
                        map[target.key.canonicalID] = CodableRect(rect)
                        continue
                    }
                }
            } else if !target.isOffscreen && ScreenMenuBarBounds.isOnscreen(target.bounds) {
                map[target.key.canonicalID] = target.bounds
            }
        }
        return map
    }

    func captureSingleOnscreenItemIfAuthorized(
        _ item: MenuBarItemSnapshot,
        enabled: Bool,
        allowUncachedDuringOverflow: Bool = true,
        allowTargetedCompatDuringExpandedOverflow: Bool = false,
        ownStatusItemFrames: [CGRect] = [],
        rescanBoundsProvider: (@MainActor () -> [String: CodableRect])? = nil
    ) async {
        guard enabled else { return }
        await refreshSnapshotsIfAuthorized(
            for: [item],
            enabled: true,
            watchConfig: ShowForUpdatesConfig(isEnabled: false, revealSeconds: 0, watchedCanonicalIDs: []),
            allowUncachedDuringOverflow: allowUncachedDuringOverflow,
            allowTargetedCompatDuringExpandedOverflow: allowTargetedCompatDuringExpandedOverflow,
            forceRecapture: true,
            ownStatusItemFrames: ownStatusItemFrames,
            rescanBoundsProvider: rescanBoundsProvider
        )
    }

    func cachedLiveSnapshot(for item: MenuBarItemSnapshot) -> NSImage? {
        if let exact = snapshotCacheByCanonicalID[item.key.canonicalID] {
            return exact
        }
        let baseID = MenuBarIdentityReconciler.baseCanonicalID(strippingInstanceSuffixFrom: item.key.canonicalID)
        if baseID != item.key.canonicalID, let baseSnap = snapshotCacheByCanonicalID[baseID] {
            return baseSnap
        }
        // Secondary bundle-level lookup when an app exposes a single status item whose title changed dynamically.
        let prefix = "\(item.bundleIdentifier)::"
        let matches = snapshotCacheByCanonicalID.filter { $0.key == item.bundleIdentifier || $0.key.hasPrefix(prefix) }
        if matches.count == 1 {
            return matches.first?.value
        }
        // Tertiary direct companion-helper lookup (e.g. Electron parent <-> `.helper`) strictly when exact bundle has no cached items.
        if matches.isEmpty && !item.bundleIdentifier.isEmpty {
            let relatedMatches = snapshotCacheByCanonicalID.filter { key, _ in
                let keyBundle = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
                return !keyBundle.isEmpty && BundleIdentityMatcher.isDirectCompanionHelper(keyBundle, item.bundleIdentifier)
            }
            if relatedMatches.count == 1 {
                return relatedMatches.first?.value
            }
        }
        return nil
    }

    /// Returns true if any live menu bar glyph is already cached (in memory or hydrated from disk)
    /// for this bundle or a direct companion helper process (e.g., Electron `.helper` / launcher process).
    func hasCachedGlyph(forBundleID bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let prefix = "\(bundleID)::"
        for key in snapshotCacheByCanonicalID.keys {
            if key == bundleID || key.hasPrefix(prefix) {
                return true
            }
            let keyBundle = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
            if !keyBundle.isEmpty && BundleIdentityMatcher.isDirectCompanionHelper(keyBundle, bundleID) {
                return true
            }
        }
        return false
    }

    func isGlyphStale(for canonicalID: String) -> Bool {
        staleGlyphCanonicalIDs.contains(canonicalID)
    }

    func markGlyphsStale(for ids: [String], olderThan age: TimeInterval) {
        let now = Date()
        for id in ids where snapshotCacheByCanonicalID[id] != nil {
            if now.timeIntervalSince(lastCapturedAtByCanonicalID[id] ?? .distantPast) >= age {
                staleGlyphCanonicalIDs.insert(id)
            }
        }
    }

    func hasFreshCachedGlyph(forBundleID bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let prefix = "\(bundleID)::"
        for key in snapshotCacheByCanonicalID.keys where !staleGlyphCanonicalIDs.contains(key) {
            if key == bundleID || key.hasPrefix(prefix) {
                return true
            }
            let keyBundle = MenuBarIdentityReconciler.bundleIdentifier(fromCanonicalID: key)
            if !keyBundle.isEmpty && BundleIdentityMatcher.isDirectCompanionHelper(keyBundle, bundleID) {
                return true
            }
        }
        return false
    }

    private static func backingScale(for scDisplay: SCDisplay, screens: [NSScreen], fallback: CGFloat) -> CGFloat {
        for screen in screens {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               num.uint32Value == scDisplay.displayID {
                return screen.backingScaleFactor
            }
        }
        return ScreenMenuBarBounds.quartzScreen(for: scDisplay.frame, in: screens)?.backingScaleFactor ?? fallback
    }

    private static func hasAnyLayer25MenuBarWindow(forPIDs pids: Set<Int32>) -> Bool {
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 25,
                  let ownerPID = info[kCGWindowOwnerPID as String] as? Int32, pids.contains(ownerPID),
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 1.5, bounds.width <= 280,
                  bounds.height > 4, bounds.height <= 68 else {
                continue
            }
            return true
        }
        return false
    }

    func icon(for item: MenuBarItemSnapshot, useLiveSnapshots: Bool) -> NSImage {
        if useLiveSnapshots, let cached = cachedLiveSnapshot(for: item) {
            return cached
        }
        return fallbackAppIcon(for: item)
    }

    func fallbackAppIcon(for item: MenuBarItemSnapshot) -> NSImage {
        if let symbol = systemSymbolForKnownItem(item) {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: item.displayName)?
                .withSymbolConfiguration(config) {
                img.isTemplate = true
                return img
            }
        }

        if let cached = appIconCache[item.bundleIdentifier] {
            return cached
        }

        if let running = NSRunningApplication(processIdentifier: item.pid), let icon = running.icon {
            appIconCache[item.bundleIdentifier] = icon
            return icon
        }

        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleIdentifier) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            appIconCache[item.bundleIdentifier] = icon
            return icon
        }

        return NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: item.displayName)
            ?? NSImage()
    }

    private struct AXMenuBarChild {
        let element: AXUIElement
        let title: String
        let description: String
        let value: String
        let identifier: String
        let subrole: String
        let frame: CGRect
    }

    @discardableResult
    func toggleSystemOverflowChevron() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        if let el = lastOverflowButtonElement {
            AXUIElementSetMessagingTimeout(el, 0.2)
            if AXUIElementPerformAction(el, kAXPressAction as CFString) == .success {
                return true
            }
        }
        for bid in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            for pid in RunningAppCache.pids(forBundleIDs: [bid]) {
                let axScan = readAXExtrasMenuBar(
                    for: pid,
                    isMenuBarAgent: (bid == "com.apple.MenuBarAgent")
                )
                if let ov = axScan.overflowButtonElement {
                    lastOverflowButtonElement = ov
                    AXUIElementSetMessagingTimeout(ov, 0.2)
                    if AXUIElementPerformAction(ov, kAXPressAction as CFString) == .success {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func readAXExtrasMenuBar(for pid: Int32, isMenuBarAgent: Bool = false) -> (
        children: [AXMenuBarChild],
        overflowFrames: [CGRect],
        overflowButtonElement: AXUIElement?,
        overflowIsExpanded: Bool,
        liveActivityIsExpanded: Bool
    ) {
        let appAX = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appAX, 0.15)
        let res = Self.readAXExtrasMenuBarStatic(
            appAX: appAX,
            isMenuBarAgent: isMenuBarAgent,
            screenQuartzFrames: ScreenMenuBarBounds.allQuartzFrames()
        )
        return (
            children: res.children.map {
                AXMenuBarChild(
                    element: $0.elementBox.element,
                    title: $0.title,
                    description: $0.description,
                    value: $0.value,
                    identifier: $0.identifier,
                    subrole: $0.subrole,
                    frame: $0.frame
                )
            },
            overflowFrames: res.overflowFrames,
            overflowButtonElement: res.overflowButtonElement?.element,
            overflowIsExpanded: res.overflowIsExpanded,
            liveActivityIsExpanded: res.liveActivityIsExpanded
        )
    }

    private nonisolated static let leafBatchAttributes = SendableCFArray(
        array: [
            kAXRoleAttribute as CFString,
            kAXSubroleAttribute as CFString,
            kAXIdentifierAttribute as CFString,
            kAXPositionAttribute as CFString,
            kAXSizeAttribute as CFString,
            kAXTitleAttribute as CFString,
            kAXDescriptionAttribute as CFString,
            kAXValueAttribute as CFString
        ] as CFArray
    )

    private nonisolated static let clockTimeDigitsRegex = try? NSRegularExpression(pattern: #"\d{1,2}:\d{2}"#)

    nonisolated private static func readBatchedAXLeafAttributesStatic(_ element: AXUIElement) -> BatchedAXLeafAttributes {
        var valuesRef: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element,
            leafBatchAttributes.array,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &valuesRef
        )
        guard status == .success,
              let values = valuesRef,
              CFArrayGetCount(values) >= 8 else {
            return BatchedAXLeafAttributes(
                role: copyStringAttributeStatic(element, attribute: kAXRoleAttribute as CFString) ?? "",
                subrole: copyStringAttributeStatic(element, attribute: kAXSubroleAttribute as CFString) ?? "",
                identifier: copyStringAttributeStatic(element, attribute: kAXIdentifierAttribute as CFString) ?? "",
                origin: copyPointAttributeStatic(element, attribute: kAXPositionAttribute as CFString),
                size: copySizeAttributeStatic(element, attribute: kAXSizeAttribute as CFString),
                title: copyStringAttributeStatic(element, attribute: kAXTitleAttribute as CFString) ?? "",
                description: copyStringAttributeStatic(element, attribute: kAXDescriptionAttribute as CFString) ?? "",
                value: copyStringAttributeStatic(element, attribute: kAXValueAttribute as CFString) ?? ""
            )
        }
        func rawObject(at index: Int) -> CFTypeRef? {
            guard let ptr = CFArrayGetValueAtIndex(values, index) else { return nil }
            let raw = Unmanaged<CFTypeRef>.fromOpaque(ptr).takeUnretainedValue()
            if CFGetTypeID(raw) == CFNullGetTypeID() { return nil }
            return raw
        }
        func stringValue(at index: Int) -> String {
            guard let raw = rawObject(at: index), CFGetTypeID(raw) == CFStringGetTypeID() else { return "" }
            return unsafeDowncast(raw, to: CFString.self) as String
        }
        let origin: CGPoint? = {
            guard let raw = rawObject(at: 3), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
            var pt = CGPoint.zero
            return AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cgPoint, &pt) ? pt : nil
        }()
        let size: CGSize? = {
            guard let raw = rawObject(at: 4), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
            var sz = CGSize.zero
            return AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cgSize, &sz) ? sz : nil
        }()
        return BatchedAXLeafAttributes(
            role: stringValue(at: 0),
            subrole: stringValue(at: 1),
            identifier: stringValue(at: 2),
            origin: origin,
            size: size,
            title: stringValue(at: 5),
            description: stringValue(at: 6),
            value: stringValue(at: 7)
        )
    }

    nonisolated fileprivate static func readAXExtrasMenuBarStatic(
        appAX: AXUIElement,
        isMenuBarAgent: Bool = false,
        screenQuartzFrames: [CGRect] = []
    ) -> AXExtrasScanResult {
        var collected: [AXMenuBarChildSendable] = []
        var overflowFrames: [CGRect] = []
        var overflowButtonElement: AXElementBox?
        var overflowIsExpanded = false
        var liveActivityIsExpanded = false

        var extrasRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appAX, kAXExtrasMenuBarAttribute as CFString, &extrasRef)
        if status == .success,
           let extrasRaw = extrasRef,
           CFGetTypeID(extrasRaw) == AXUIElementGetTypeID() {
            let extrasElement = unsafeDowncast(extrasRaw, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(extrasElement, 0.15)
            collectAXMenuBarLeavesStatic(
                from: extrasElement,
                depth: 0,
                isMenuBarAgent: isMenuBarAgent,
                screenQuartzFrames: screenQuartzFrames,
                output: &collected,
                sawExpandedLiveActivity: &liveActivityIsExpanded
            )
            if let ov = readAXOverflowButtonStatic(from: extrasElement) {
                overflowFrames.append(ov.frame)
                overflowButtonElement = AXElementBox(element: ov.element)
                overflowIsExpanded = overflowIsExpanded || ov.isExpanded
            }
        }

        var menuBarRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appAX, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
           let mbRaw = menuBarRef,
           CFGetTypeID(mbRaw) == AXUIElementGetTypeID() {
            let mbElement = unsafeDowncast(mbRaw, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(mbElement, 0.15)
            if let ov = readAXOverflowButtonStatic(from: mbElement) {
                overflowFrames.append(ov.frame)
                if overflowButtonElement == nil {
                    overflowButtonElement = AXElementBox(element: ov.element)
                }
                overflowIsExpanded = overflowIsExpanded || ov.isExpanded
            }
        }

        return AXExtrasScanResult(
            children: collected,
            overflowFrames: overflowFrames,
            overflowButtonElement: overflowButtonElement,
            overflowIsExpanded: overflowIsExpanded,
            liveActivityIsExpanded: liveActivityIsExpanded
        )
    }

    nonisolated private static func readAXOverflowButtonStatic(
        from barElement: AXUIElement
    ) -> (element: AXUIElement, frame: CGRect, isExpanded: Bool)? {
        var ovRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(barElement, "AXOverflowButton" as CFString, &ovRef) == .success,
              let ovRaw = ovRef,
              CFGetTypeID(ovRaw) == AXUIElementGetTypeID() else {
            return nil
        }
        let ovEl = unsafeDowncast(ovRaw, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(ovEl, 0.12)
        let attrs = readBatchedAXLeafAttributesStatic(ovEl)
        guard let origin = attrs.origin,
              let size = attrs.size,
              size.width > 0, size.height > 0 else {
            return nil
        }
        let isExpanded = MenuBarOverflowDetector.isExpandedOverflowIndicatorMetadata(
            identifier: attrs.identifier,
            title: attrs.title,
            description: attrs.description
        )
        return (ovEl, CGRect(origin: origin, size: size), isExpanded)
    }

    nonisolated private static func collectAXMenuBarLeavesStatic(
        from container: AXUIElement,
        depth: Int,
        isMenuBarAgent: Bool = false,
        screenQuartzFrames: [CGRect] = [],
        output: inout [AXMenuBarChildSendable],
        sawExpandedLiveActivity: inout Bool
    ) {
        guard depth < 5 else { return }
        var childrenRef: CFTypeRef?
        let childStatus = AXUIElementCopyAttributeValue(container, kAXChildrenAttribute as CFString, &childrenRef)
        guard childStatus == .success, let children = childrenRef as? [AXUIElement] else { return }

        let containerRoles: Set<String> = [
            kAXGroupRole as String,
            kAXSplitGroupRole as String,
            "AXLayoutArea",
            kAXToolbarRole as String
        ]

        for child in children {
            AXUIElementSetMessagingTimeout(child, 0.15)
            let attrs = readBatchedAXLeafAttributesStatic(child)
            let frame = CGRect(origin: attrs.origin ?? .zero, size: attrs.size ?? .zero)

            if isMenuBarAgent
                && MenuBarLiveActivityClassifier.isExpandedLiveActivityOrPopover(
                    role: attrs.role,
                    subrole: attrs.subrole,
                    identifier: attrs.identifier,
                    frame: frame,
                    screenQuartzFrames: screenQuartzFrames
                ) {
                sawExpandedLiveActivity = true
                continue
            }

            if containerRoles.contains(attrs.role) {
                if isMenuBarAgent && MenuBarLiveActivityClassifier.isLiveActivityMetadata(subrole: attrs.subrole, identifier: attrs.identifier) {
                    output.append(
                        AXMenuBarChildSendable(
                            elementBox: AXElementBox(element: child),
                            title: attrs.title,
                            description: attrs.description,
                            value: attrs.value,
                            identifier: attrs.identifier,
                            subrole: attrs.subrole,
                            frame: frame
                        )
                    )
                    continue
                }
                collectAXMenuBarLeavesStatic(
                    from: child,
                    depth: depth + 1,
                    isMenuBarAgent: isMenuBarAgent,
                    screenQuartzFrames: screenQuartzFrames,
                    output: &output,
                    sawExpandedLiveActivity: &sawExpandedLiveActivity
                )
                continue
            }

            if isMenuBarAgent
                && MenuBarLiveActivityClassifier.shouldSkipMenuBarAgentLeaf(
                    role: attrs.role,
                    subrole: attrs.subrole,
                    identifier: attrs.identifier,
                    title: attrs.title,
                    description: attrs.description,
                    frame: frame,
                    screenQuartzFrames: screenQuartzFrames
                ) {
                continue
            }

            output.append(
                AXMenuBarChildSendable(
                    elementBox: AXElementBox(element: child),
                    title: attrs.title,
                    description: attrs.description,
                    value: attrs.value,
                    identifier: attrs.identifier,
                    subrole: attrs.subrole,
                    frame: frame
                )
            )
        }
    }

    private struct ResolvedItemTitles {
        let keyTitle: String
        let axIdentifier: String
        let displayName: String
        let semanticValue: String
    }

    private func resolveStableAndDisplayTitles(
        bundleID: String,
        ownerName: String,
        child: AXMenuBarChild,
        windowName: String?,
        slotIndex: Int,
        siblingCount: Int,
        instanceOrdinal: Int = 1,
        usedCanonicalIDs: inout Set<String>
    ) -> ResolvedItemTitles {
        let fallbackOwner = friendlyDisplayName(bundleID: bundleID, ownerName: ownerName)
        let stableKeyCandidate = firstStableTitle([child.title, child.description, windowName])
        let isSingleThirdParty = !isSystemBundle(bundleID) && siblingCount == 1
        var stableID = normalizedStableIdentifier(
            bundleID: bundleID,
            rawTitle: stableKeyCandidate ?? fallbackOwner,
            axIdentifier: child.identifier
        )
        let useCanonicalOwnerTitle = isSingleThirdParty && (stableID.isEmpty || stableID == "Menu" || stableID == "Item-0")
        let baseKeyTitle: String
        if bundleID == "com.apple.TextInputMenuAgent" {
            baseKeyTitle = "Input Source"
        } else {
            baseKeyTitle = useCanonicalOwnerTitle ? fallbackOwner : (stableKeyCandidate ?? fallbackOwner)
        }

        let baseKey = MenuBarItemKey(bundleIdentifier: bundleID, itemTitle: baseKeyTitle, axIdentifier: stableID)
        var assignedInstOrdinal: Int?
        if instanceOrdinal >= 2 {
            let rawPrefix = stableID.isEmpty ? baseKeyTitle : stableID
            let prefix = (siblingCount > 1 && slotIndex > 0) ? "\(rawPrefix)#slot\(slotIndex)" : rawPrefix
            var n = instanceOrdinal
            while usedCanonicalIDs.contains(
                MenuBarItemKey(bundleIdentifier: bundleID, itemTitle: baseKeyTitle, axIdentifier: "\(prefix)#inst\(n)").canonicalID
            ) {
                n += 1
            }
            stableID = "\(prefix)#inst\(n)"
            assignedInstOrdinal = n
        } else if usedCanonicalIDs.contains(baseKey.canonicalID) || (siblingCount > 1 && stableID.isEmpty && slotIndex > 0) {
            let prefix = stableID.isEmpty ? baseKeyTitle : stableID
            var s = slotIndex
            while usedCanonicalIDs.contains(
                MenuBarItemKey(bundleIdentifier: bundleID, itemTitle: baseKeyTitle, axIdentifier: "\(prefix)#slot\(s)").canonicalID
            ) {
                s += 1
            }
            stableID = "\(prefix)#slot\(s)"
        }
        let finalKey = MenuBarItemKey(bundleIdentifier: bundleID, itemTitle: baseKeyTitle, axIdentifier: stableID)
        usedCanonicalIDs.insert(finalKey.canonicalID)

        // Pick human-readable display name (e.g. "QQ" instead of badge "2", "Maccy" instead of localized tooltip).
        let baseDisplayName: String = {
            switch bundleID {
            case "com.tencent.qq":
                return "QQ"
            case "com.bjango.istatmenus.status":
                return "iStat Menus"
            case "com.metacubex.ClashX.meta":
                return "ClashX Meta"
            case "com.microsoft.wdav.tray":
                return "Microsoft Defender"
            case "com.tencent.LemonMonitor":
                return "Lemon Monitor"
            case "com.google.GeminiMacOS.launcher":
                return "Gemini"
            default:
                if useCanonicalOwnerTitle {
                    return fallbackOwner
                }
                if let stableKeyCandidate, !MenuBarTitleSanitizer.isVolatileTelemetryTitle(stableKeyCandidate) {
                    if siblingCount == 1 && child.identifier == "Menu" {
                        return fallbackOwner
                    }
                    return stableKeyCandidate
                }
                return fallbackOwner
            }
        }()
        let displayName: String
        if let n = assignedInstOrdinal, n >= 2 {
            displayName = "\(baseDisplayName) #\(n)"
        } else {
            displayName = baseDisplayName
        }

        let semanticValue = extractSemanticValue(
            title: child.title,
            value: child.value,
            description: child.description,
            displayName: displayName
        )

        return ResolvedItemTitles(
            keyTitle: baseKeyTitle,
            axIdentifier: stableID,
            displayName: displayName,
            semanticValue: semanticValue
        )
    }

    private func firstStableTitle(_ candidates: [String?]) -> String? {
        for raw in candidates {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { continue }
            guard !MenuBarTitleSanitizer.isVolatileTelemetryTitle(trimmed) else { continue }
            return trimmed
        }
        return nil
    }

    private func extractSemanticValue(title: String, value: String, description: String, displayName: String) -> String {
        for candidate in [value, title, description] {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != displayName else { continue }
            return MenuBarTitleSanitizer.compactTelemetrySummary(trimmed)
        }
        return ""
    }

    private func matchWindow(
        for axFrame: CGRect,
        from pidWindows: [WindowCandidate],
        usedWindowIDs: inout Set<UInt32>
    ) -> WindowCandidate? {
        let available = pidWindows.filter { !usedWindowIDs.contains($0.windowID) }
        guard !available.isEmpty else { return nil }

        if let exact = available.min(by: {
            abs(Double($0.bounds.midX) - Double(axFrame.midX)) < abs(Double($1.bounds.midX) - Double(axFrame.midX))
        }), abs(Double(exact.bounds.midX) - Double(axFrame.midX)) < 20.0 {
            usedWindowIDs.insert(exact.windowID)
            return exact
        }

        if pidWindows.count == 1, let single = available.first {
            usedWindowIDs.insert(single.windowID)
            return single
        }
        return nil
    }

    private func normalizedStableIdentifier(bundleID: String, rawTitle: String, axIdentifier: String) -> String {
        if bundleID == "com.apple.TextInputMenuAgent" {
            return "TextInputMenuAgent.InputSource"
        }
        if !axIdentifier.isEmpty {
            if axIdentifier == "com.apple.menuextra.clock" {
                return "ControlCenter.Clock"
            }
            return axIdentifier
        }
        // Prevent Control Center's live Clock string (e.g. "22:21") from creating a new key every minute.
        if bundleID == "com.apple.controlcenter" {
            if let regex = Self.clockTimeDigitsRegex {
                let range = NSRange(rawTitle.startIndex..<rawTitle.endIndex, in: rawTitle)
                if regex.firstMatch(in: rawTitle, options: [], range: range) != nil {
                    return "ControlCenter.Clock"
                }
            }
        }
        return ""
    }

    func readSystemFocusAXState() -> SystemFocusAXState? {
        if AXIsProcessTrusted() {
            // Scan Control Center, MenuBarAgent, AND any standalone Focus process (`Focus` / `com.apple.Focus`).
            var candidatePIDs: [Int32] = []
            var seenPIDs = Set<Int32>()
            for entry in RunningAppCache.shared.entriesByPID.values {
                let bid = (entry.bundleIdentifier ?? "").lowercased()
                let name = entry.localizedName ?? ""
                if bid == "com.apple.controlcenter"
                    || bid == "com.apple.menubaragent"
                    || bid == "com.apple.focus"
                    || name.compare("Focus", options: .caseInsensitive) == .orderedSame {
                    let pid = entry.pid
                    if pid > 0 && seenPIDs.insert(pid).inserted {
                        candidatePIDs.append(pid)
                    }
                }
            }

            for pid in candidatePIDs {
                let result = readAXExtrasMenuBar(for: pid)
                for child in result.children {
                    guard ScreenMenuBarBounds.isOnscreen(child.frame), child.frame.height > 4.0 else {
                        continue
                    }
                    let combined = "\(child.identifier) \(child.title) \(child.description)".lowercased()
                    let isFocus = child.identifier == "com.apple.menuextra.focusmode"
                        || combined.contains("focusmodes")
                        || combined.contains("focus")
                        || combined.contains("勿扰")
                        || combined.contains("集中")
                    if isFocus {
                        return SystemFocusAXState(
                            frame: child.frame,
                            title: child.title,
                            description: child.description,
                            identifier: child.identifier
                        )
                    }
                }
            }
        }

        // Bartender 7 fallback (`FUN_10000b810`): detect Focus status window directly via CGWindowList
        // (layer 101 / 25 owned by "Focus" or named "FocusMode") even when AX misses it on macOS 27.
        if let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            let screens = NSScreen.screens
            let primaryH = screens.first?.frame.height ?? 0
            for win in windows {
                let layer = (win[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
                guard layer == 101 || layer == 25 else { continue }
                let ownerName = (win[kCGWindowOwnerName as String] as? String) ?? ""
                let windowName = (win[kCGWindowName as String] as? String) ?? ""
                let lowerWin = windowName.lowercased()
                let isFocusWin = (layer == 101 && (ownerName.caseInsensitiveCompare("Focus") == .orderedSame || lowerWin.contains("focus")))
                    || (layer == 25 && (ownerName.caseInsensitiveCompare("Focus") == .orderedSame || lowerWin.contains("focusmode")))
                guard isFocusWin,
                      let dict = win[kCGWindowBounds as String] as? [String: Any],
                      let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                      bounds.width > 4,
                      bounds.width <= 300,
                      bounds.height > 4,
                      bounds.height <= 48,
                      let matchedScreen = ScreenMenuBarBounds.quartzScreen(for: bounds, in: screens) else {
                    continue
                }
                let screenMinY = ScreenMenuBarBounds.quartzFrame(of: matchedScreen, primaryHeight: primaryH).minY
                guard bounds.minY >= screenMinY - 8.0, bounds.minY <= screenMinY + 48.0 else {
                    continue
                }
                return SystemFocusAXState(
                    frame: bounds,
                    title: windowName.isEmpty ? ownerName : windowName,
                    description: ownerName,
                    identifier: "com.apple.menuextra.focusmode"
                )
            }
        }
        return nil
    }

    /// Probes the Accessibility tree at an item's reported onscreen midpoint (`AXUIElementCopyElementAtPosition`)
    /// to distinguish genuinely rendered status icons from concealed apps reporting stale `AXPosition` frames.
    @MainActor
    func isStatusItemActuallyHitTestableOnscreen(
        _ item: MenuBarItemSnapshot,
        matchingPIDs: Set<Int32> = []
    ) -> Bool {
        guard AXIsProcessTrusted(),
              ScreenMenuBarBounds.isOnscreen(item.bounds),
              item.bounds.width > 2,
              item.bounds.height > 2 else {
            return false
        }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.12)
        var hitRef: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(
            systemWide,
            Float(item.bounds.midX),
            Float(item.bounds.midY),
            &hitRef
        )
        guard status == .success, let hitElement = hitRef else {
            return false
        }
        var hitPID: pid_t = 0
        guard AXUIElementGetPid(hitElement, &hitPID) == .success, hitPID > 0 else {
            return false
        }
        if hitPID == item.pid || matchingPIDs.contains(hitPID) {
            return true
        }
        let hitBid = RunningAppCache.bundleID(forPID: hitPID) ?? ""
        if !hitBid.isEmpty && !item.bundleIdentifier.isEmpty {
            if hitBid.caseInsensitiveCompare(item.bundleIdentifier) == .orderedSame
                || BundleIdentityMatcher.areRelated(hitBid, item.bundleIdentifier) {
                return true
            }
        }
        if hitBid == "com.apple.MenuBarAgent" {
            AXUIElementSetMessagingTimeout(hitElement, 0.12)
            let hitID = Self.copyStringAttributeStatic(hitElement, attribute: kAXIdentifierAttribute as CFString) ?? ""
            if !item.bundleIdentifier.isEmpty && hitID.localizedCaseInsensitiveContains(item.bundleIdentifier) {
                return true
            }
            let hitTitle = Self.copyStringAttributeStatic(hitElement, attribute: kAXTitleAttribute as CFString) ?? ""
            let hitDesc = Self.copyStringAttributeStatic(hitElement, attribute: kAXDescriptionAttribute as CFString) ?? ""
            let candidates = [hitID, hitTitle, hitDesc]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let targetTokens = [item.key.axIdentifier, item.axTitle, item.axDescription, item.displayName]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for cand in candidates {
                if targetTokens.contains(where: { $0.caseInsensitiveCompare(cand) == .orderedSame }) {
                    return true
                }
            }
        }
        return false
    }

    /// Lightweight async AX title/description poll strictly for watched hidden third-party items
    /// so idle background update detection runs off `@MainActor` without enumerating all ~80 running processes.
    func pollWatchedHiddenItemsForAXUpdates(
        items: [MenuBarItemSnapshot],
        watchConfig: ShowForUpdatesConfig
    ) async -> [MenuBarItemSnapshot] {
        guard watchConfig.isEnabled, AXIsProcessTrusted() else { return [] }
        let watched = items.filter {
            $0.section == .hidden
                && !$0.isSystemItem
                && $0.pid > 0
                && watchConfig.watches(canonicalID: $0.key.canonicalID)
                && $0.key.axIdentifier != "ControlCenter.Clock"
        }
        guard !watched.isEmpty else { return [] }

        let targetPIDs = Array(Set(watched.map(\.pid)))
        let childrenByPID = await axScanner.readExtrasBatch(for: targetPIDs)
        let now = Date()
        var changedItems: [MenuBarItemSnapshot] = []

        for item in watched {
            guard let children = childrenByPID[item.pid], !children.isEmpty else { continue }
            let matchedChild: AXMenuBarChildSendable? = {
                if children.count == 1 { return children.first }
                if !item.key.axIdentifier.isEmpty,
                   let byID = children.first(where: { $0.identifier == item.key.axIdentifier }) {
                    return byID
                }
                if !item.axTitle.isEmpty,
                   let byTitle = children.first(where: { $0.title == item.axTitle }) {
                    return byTitle
                }
                return nil
            }()
            guard let child = matchedChild else { continue }
            let sig = "\(child.title)|\(child.description)"
            if sig != "|" {
                if let oldSig = previousSignatures[item.key.canonicalID], oldSig != "|", oldSig != sig {
                    let lastTrigger = lastUpdateTriggerAt[item.key.canonicalID] ?? .distantPast
                    if now.timeIntervalSince(lastTrigger) > 30.0 {
                        lastUpdateTriggerAt[item.key.canonicalID] = now
                        changedItems.append(item)
                    }
                }
                previousSignatures[item.key.canonicalID] = sig
            }
        }
        return changedItems
    }

    func captureSystemFocusGlyph(frame: CGRect) async -> NSImage? {
        guard hasScreenRecordingPermission(),
              frame.width > 4,
              frame.height > 4,
              ScreenMenuBarBounds.isOnscreen(frame) else {
            return nil
        }
        let currentScreens = NSScreen.screens
        let fallbackScale = NSScreen.main?.backingScaleFactor ?? 2.0
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard let display = shareable.displays.first(where: { $0.frame.intersects(frame) }) else {
                return nil
            }
            let displayScale = Self.backingScale(for: display, screens: currentScreens, fallback: fallbackScale)
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let excludedOwnWindows = shareable.windows.filter { $0.owningApplication?.processID == ownPID }
            let stripHeightPt = max(32.0, min(64.0, ceil((frame.minY - display.frame.minY) + frame.height) + 2.0))
            let stripWidthPt = max(64.0, display.frame.width)

            let filter = SCContentFilter(display: display, excludingWindows: excludedOwnWindows)
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: stripWidthPt, height: stripHeightPt)
            config.width = max(64, Int(stripWidthPt * displayScale))
            config.height = max(32, Int(stripHeightPt * displayScale))
            config.showsCursor = false
            config.capturesAudio = false

            guard let stripImage = try? await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            ) else {
                return nil
            }

            let sx = CGFloat(stripImage.width) / stripWidthPt
            let sy = CGFloat(stripImage.height) / stripHeightPt
            let relX = max(0.0, frame.minX - display.frame.minX)
            let cropH = max(22.0, frame.height)
            let relY = max(0.0, min(stripHeightPt - cropH, (frame.minY - display.frame.minY + frame.height * 0.5) - cropH * 0.5))
            let cropRect = CGRect(
                x: floor(relX * sx),
                y: floor(relY * sy),
                width: max(4.0, ceil(frame.width * sx)),
                height: max(4.0, ceil(cropH * sy))
            ).intersection(CGRect(x: 0, y: 0, width: stripImage.width, height: stripImage.height))

            guard cropRect.width >= 4,
                  cropRect.height >= 4,
                  let slice = stripImage.cropping(to: cropRect),
                  let processed = Self.processMenuBarGlyphCGImage(
                      from: slice,
                      stripOpaqueMenuBarBackdrop: true,
                      overflowRefs: overflowReferenceMasks
                  ) else {
                return nil
            }
            let targetH = min(22.0, max(16.0, cropH))
            let targetW = max(12.0, frame.width * (targetH / cropH))
            let nsImg = NSImage(
                cgImage: processed.cgImage,
                size: NSSize(width: targetW, height: targetH)
            )
            nsImg.isTemplate = processed.isTemplate
            return nsImg
        } catch {
            return nil
        }
    }

    nonisolated static func isSystemFocusBannerVisible() -> Bool {
        let agentPIDs = RunningAppCache.pids(forBundleIDs: [
            "com.apple.MenuBarAgent",
            "com.apple.controlcenter",
            "com.apple.notificationcenterui"
        ])
        guard !agentPIDs.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        var displayFrames: [CGRect] = []
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        if CGGetActiveDisplayList(16, &displayIDs, &displayCount) == .success && displayCount > 0 {
            displayFrames = displayIDs.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
        }
        if displayFrames.isEmpty {
            displayFrames = [CGDisplayBounds(CGMainDisplayID())]
        }
        for win in list {
            guard let pid = win[kCGWindowOwnerPID as String] as? Int32,
                  agentPIDs.contains(pid),
                  let dict = win[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  bounds.width >= 260,
                  bounds.width <= 460,
                  bounds.height >= 80,
                  bounds.height <= 220,
                  displayFrames.contains(where: {
                      bounds.midX >= $0.midX
                          && bounds.midX <= $0.maxX
                          && bounds.minY >= $0.minY - 12.0
                          && bounds.minY <= $0.minY + 120.0
                  }) else {
                continue
            }
            return true
        }
        return false
    }

    func isSystemFocusItem(_ item: MenuBarItemSnapshot) -> Bool {
        let combined = "\(item.key.canonicalID) \(item.key.axIdentifier) \(item.displayName) \(item.ownerName)".lowercased()
        if item.bundleIdentifier == "com.apple.controlcenter"
            || item.bundleIdentifier.compare("com.apple.Focus", options: .caseInsensitive) == .orderedSame
            || item.bundleIdentifier == "pid.focus"
            || item.ownerName.compare("Focus", options: .caseInsensitive) == .orderedSame {
            return combined.contains("focus") || combined.contains("勿扰") || combined.contains("集中")
        }
        return item.key.axIdentifier == "com.apple.menuextra.focusmode"
    }

    private func isSystemBundle(_ bundleID: String) -> Bool {
        AppCompatibilityRegistry.isSystemMenuBarBundle(bundleID)
    }

    private func isItemMovable(bundleID: String, rawTitle: String, axIdentifier: String) -> Bool {
        let combined = "\(rawTitle) \(axIdentifier)".lowercased()
        if (bundleID == "com.apple.controlcenter" || bundleID == "com.apple.MenuBarAgent") &&
            (combined.contains("bento") || combined.contains("control center") ||
             combined.contains("控制中心") || combined.contains("コントロールセンター") ||
             combined.contains("clock") || combined.contains("时钟") || combined.contains("時計") ||
             bundleID == "com.apple.MenuBarAgent") {
            return false
        }
        return true
    }

    nonisolated private static func copyStringAttributeStatic(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    nonisolated private static func copyPointAttributeStatic(_ element: AXUIElement, attribute: CFString) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value,
              CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = unsafeDowncast(raw, to: AXValue.self)
        var point = CGPoint.zero
        return AXValueGetValue(axVal, .cgPoint, &point) ? point : nil
    }

    nonisolated private static func copySizeAttributeStatic(_ element: AXUIElement, attribute: CFString) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let raw = value,
              CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = unsafeDowncast(raw, to: AXValue.self)
        var size = CGSize.zero
        return AXValueGetValue(axVal, .cgSize, &size) ? size : nil
    }

    private func friendlyDisplayName(bundleID: String, ownerName: String) -> String {
        switch bundleID {
        case "com.apple.controlcenter": return "Control Center"
        case "com.apple.systemuiserver": return "System Item"
        case "com.apple.TextInputMenuAgent": return currentL10n.inputSourceDisplayName
        case "com.microsoft.wdav.tray": return "Microsoft Defender"
        case "com.tencent.LemonMonitor": return "Lemon Monitor"
        case "com.bjango.istatmenus.status": return "iStat Menus Status"
        case "com.google.GeminiMacOS.launcher": return "Gemini"
        case "com.tencent.qq": return "QQ"
        default: return ownerName.isEmpty ? "Status Item" : ownerName
        }
    }

    private func systemSymbolForKnownItem(_ item: MenuBarItemSnapshot) -> String? {
        guard item.isSystemItem else { return nil }
        let text = "\(item.displayName) \(item.axDescription) \(item.key.axIdentifier)".lowercased()
        if text.contains("wi-fi") || text.contains("wifi") { return "wifi" }
        if text.contains("bluetooth") || text.contains("蓝牙") { return "wave.3.right.circle" }
        if text.contains("battery") || text.contains("电池") || text.contains("バッテリー") { return "battery.75percent" }
        if text.contains("sound") || text.contains("audio") || text.contains("声音") || text.contains("音量") || text.contains("サウンド") { return "speaker.wave.2.fill" }
        if text.contains("clock") || text.contains("date") || text.contains("时间") || text.contains("日期") || text.contains("時計") { return "clock" }
        if text.contains("focus") || text.contains("专注") || text.contains("集中") || text.contains("勿扰") {
            return SystemFocusIconResolver.fallbackSymbolName(title: item.axTitle, description: item.axDescription)
        }
        if text.contains("spotlight") || text.contains("聚焦") { return "magnifyingglass" }
        if text.contains("siri") { return "sparkles" }
        if text.contains("airdrop") || text.contains("airplay") || text.contains("隔空") { return "airplayaudio" }
        if text.contains("display") || text.contains("显示器") || text.contains("亮度") || text.contains("ディスプレイ") { return "sun.max.fill" }
        if text.contains("input") || text.contains("输入法") || text.contains("拼音") || text.contains("pinyin") || text.contains("简体") || text.contains("keyboard") || text.contains("入力") { return "keyboard" }
        if text.contains("control") || text.contains("控制中心") || text.contains("コントロール") { return "switch.2" }
        return "macwindow"
    }
}
