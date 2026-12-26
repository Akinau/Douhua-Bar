import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Short-lived ScreenCaptureKit `SCStream` observer that waits until the menu bar band
/// has no dirty rects for `quietDurationMs` (animation completely settled), replacing
/// hardcoded 850ms+ sleeps during transitions and icon glyph bootstrap.
@MainActor
enum SettledFrameCaptureService {
    private final class DirtyRectStreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
        private let lock = NSLock()
        private let menuBarBandHeight: CGFloat
        private var lastDirtyUptime: TimeInterval
        private var didReceiveAnyFrame = false
        private var frameCount: Int = 0
        private var sawDirtyChangeAfterInitialFrame = false

        init(menuBarBandHeight: CGFloat, startUptime: TimeInterval) {
            self.menuBarBandHeight = menuBarBandHeight
            self.lastDirtyUptime = startUptime
        }

        func snapshot() -> (lastDirty: TimeInterval, sawFrame: Bool, sawDirtyChange: Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (lastDirtyUptime, didReceiveAnyFrame, sawDirtyChangeAfterInitialFrame)
        }

        func stream(
            _ stream: SCStream,
            didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
            of type: SCStreamOutputType
        ) {
            guard type == .screen,
                  let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let attachments = attachmentsArray.first else {
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            var hasBandChange = false
            if let statusRaw = attachments[.status] as? Int,
               let status = SCFrameStatus(rawValue: statusRaw),
               status == .complete {
                if let dirtyRects = attachments[.dirtyRects] as? [[String: Any]], !dirtyRects.isEmpty {
                    for dict in dirtyRects {
                        if let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                           rect.width > 1.0,
                           rect.height > 1.0,
                           rect.minY <= menuBarBandHeight {
                            hasBandChange = true
                            break
                        }
                    }
                } else if let contentRectDict = attachments[.contentRect] as? [String: Any],
                          CGRect(dictionaryRepresentation: contentRectDict as CFDictionary) != nil {
                    // Initial frame arrives with full contentRect and no dirtyRects delta.
                    hasBandChange = !didReceiveAnyFrame
                }
            }
            lock.lock()
            let isInitialFrame = (frameCount == 0)
            frameCount += 1
            didReceiveAnyFrame = true
            if !isInitialFrame && hasBandChange {
                sawDirtyChangeAfterInitialFrame = true
                lastDirtyUptime = now
            }
            lock.unlock()
        }
    }

    /// Waits until the top menu bar strip finishes animating (enforcing `minWaitMs` so IPC-triggered
    /// transitions start before inspecting idle frames), bounded strictly by `maxWaitMs`.
    static func waitForMenuBarToSettle(
        targetScreen: NSScreen? = nil,
        minWaitMs: Int = 300,
        quietDurationMs: Int = 120,
        noChangeTimeoutMs: Int = 520,
        maxWaitMs: Int = 850,
        fallbackSleepMs: Int = 520
    ) async {
        guard CGPreflightScreenCaptureAccess(),
              let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first else {
            try? await Task.sleep(for: .milliseconds(fallbackSleepMs))
            return
        }

        let startUptime = ProcessInfo.processInfo.systemUptime
        let bandH = screen.auxiliaryTopRightArea?.height
            ?? max(28.0, NSStatusBar.system.thickness + 4.0)
        let bandW = screen.frame.width
        guard bandW > 100, bandH > 16 else {
            try? await Task.sleep(for: .milliseconds(fallbackSleepMs))
            return
        }

        let screenNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let displayID = screenNum.map { CGDirectDisplayID($0.uint32Value) } ?? CGMainDisplayID()
        let ownPID = ProcessInfo.processInfo.processIdentifier

        let stream: SCStream
        let output: DirtyRectStreamOutput
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == displayID })
                ?? content.displays.first else {
                try? await Task.sleep(for: .milliseconds(fallbackSleepMs))
                return
            }
            let excludedOwn = content.windows.filter { $0.owningApplication?.processID == ownPID }
            let filter = SCContentFilter(display: display, excludingWindows: excludedOwn)
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: bandW, height: bandH)
            config.width = max(64, Int(bandW))
            config.height = max(16, Int(bandH))
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.queueDepth = 2
            config.showsCursor = false
            config.capturesAudio = false

            output = DirtyRectStreamOutput(menuBarBandHeight: bandH, startUptime: startUptime)
            let created = SCStream(filter: filter, configuration: config, delegate: nil)
            let queue = DispatchQueue(label: "com.douhuabar.settledcapture", qos: .userInteractive)
            try created.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
            try await created.startCapture()
            stream = created
        } catch {
            try? await Task.sleep(for: .milliseconds(fallbackSleepMs))
            return
        }

        let minSec = Double(max(120, minWaitMs)) / 1000.0
        let quietSec = Double(max(60, quietDurationMs)) / 1000.0
        let noChangeSec = Double(max(minWaitMs + 80, noChangeTimeoutMs)) / 1000.0
        let maxSec = Double(max(max(quietDurationMs, noChangeTimeoutMs) + 80, maxWaitMs)) / 1000.0

        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(24))
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = now - startUptime
            let state = output.snapshot()
            if elapsed >= maxSec {
                break
            }
            guard elapsed >= minSec else {
                continue
            }
            if state.sawDirtyChange && (now - state.lastDirty >= quietSec) {
                break
            }
            if !state.sawDirtyChange && elapsed >= noChangeSec {
                break
            }
        }
        await Task {
            try? await stream.stopCapture()
        }.value
    }
}
