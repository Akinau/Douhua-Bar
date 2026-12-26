import AppKit
import DouhuaBarCore

/// Pure AppKit top-bar appearance overlay using pooled `NSGlassEffectContainerView` + `NSGlassEffectView`
/// on macOS 26/27 (with `CALayer` fallback) and optional top-screen rounded corners — zero SwiftUI diffing.
@MainActor
final class MenuBarAppearanceOverlayController {
    private struct OverlayUpdateSignature: Equatable {
        let styling: MenuBarStylingConfig
        let perScreenRightMinX: [CGDirectDisplayID: Int]
        let perScreenLeftMaxX: [CGDirectDisplayID: Int]
        let screenFrames: [CGRect]
        let visibleFrames: [CGRect]
    }

    private var panelsByDisplayID: [CGDirectDisplayID: NSPanel] = [:]
    private var overlayViewsByDisplayID: [CGDirectDisplayID: AppKitMenuBarOverlayView] = [:]
    private var cornerPanelsByDisplayID: [CGDirectDisplayID: NSPanel] = [:]
    private var cornerViewsByDisplayID: [CGDirectDisplayID: TopScreenCornerMaskView] = [:]
    private var lastSignature: OverlayUpdateSignature?

    func update(
        styling: MenuBarStylingConfig,
        visibleRightItemFrames: [CGRect],
        leftAppMenuMaxX: Double?,
        leftAppMenuDisplayID: CGDirectDisplayID? = nil
    ) {
        let needsOverlay = (styling.isEnabled && styling.style != .none) || styling.roundTopScreenCorners
        guard needsOverlay else {
            hideAll()
            return
        }

        let activeScreens = NSScreen.screens
        var perScreenRightMinX: [CGDirectDisplayID: Int] = [:]
        var perScreenLeftMaxX: [CGDirectDisplayID: Int] = [:]
        var screenRightValues: [CGDirectDisplayID: Double] = [:]
        var screenLeftValues: [CGDirectDisplayID: Double] = [:]

        let ownerScreenForLeftMenu: NSScreen? = {
            if let leftAppMenuDisplayID,
               let byID = activeScreens.first(where: { displayID(for: $0) == leftAppMenuDisplayID }) {
                return byID
            }
            return leftAppMenuMaxX.flatMap { appMax in
                activeScreens.first(where: { Double($0.frame.minX) <= appMax && appMax <= Double($0.frame.maxX) })
            }
        }()
        let separateSpaces = NSScreen.screensHaveSeparateSpaces
        let relativeLeftWidth: Double? = {
            guard !separateSpaces,
                  let appMax = leftAppMenuMaxX,
                  let ownerScreen = ownerScreenForLeftMenu else {
                return nil
            }
            return max(80.0, appMax - Double(ownerScreen.frame.minX))
        }()

        for screen in activeScreens {
            guard let id = displayID(for: screen) else { continue }
            let minX = visibleRightItemFrames
                .filter { ScreenMenuBarBounds.quartzScreen(for: $0, in: activeScreens) == screen }
                .map { Double($0.minX) }
                .min()
            if let minX {
                screenRightValues[id] = minX
                perScreenRightMinX[id] = Int(minX.rounded())
            }
            if screen === ownerScreenForLeftMenu, let appMax = leftAppMenuMaxX {
                screenLeftValues[id] = appMax
                perScreenLeftMaxX[id] = Int(appMax.rounded())
            } else if let relWidth = relativeLeftWidth {
                let mapped = min(Double(screen.frame.maxX) - 120.0, Double(screen.frame.minX) + relWidth)
                screenLeftValues[id] = mapped
                perScreenLeftMaxX[id] = Int(mapped.rounded())
            }
        }

        let signature = OverlayUpdateSignature(
            styling: styling,
            perScreenRightMinX: perScreenRightMinX,
            perScreenLeftMaxX: perScreenLeftMaxX,
            screenFrames: activeScreens.map(\.frame),
            visibleFrames: activeScreens.map(\.visibleFrame)
        )
        if lastSignature == signature,
           (!panelsByDisplayID.isEmpty || !cornerPanelsByDisplayID.isEmpty) {
            return
        }
        lastSignature = signature

        let needsTintPanel = styling.isEnabled && styling.style != .none
        var activeTintIDs = Set<CGDirectDisplayID>()
        var activeCornerIDs = Set<CGDirectDisplayID>()

        for screen in activeScreens {
            guard let displayID = displayID(for: screen) else { continue }

            let rawMenuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
            guard rawMenuBarHeight >= 18.0, rawMenuBarHeight <= 60.0 else { continue }
            let menuBarHeight = rawMenuBarHeight

            let barFrame = NSRect(
                x: screen.frame.minX,
                y: screen.frame.maxY - menuBarHeight,
                width: screen.frame.width,
                height: menuBarHeight
            )

            if needsTintPanel {
                activeTintIDs.insert(displayID)
                let panel = panelsByDisplayID[displayID] ?? makeOverlayPanel(frame: barFrame)
                panelsByDisplayID[displayID] = panel
                if panel.frame != barFrame {
                    panel.setFrame(barFrame, display: false)
                }

                let leftPillRect = computeLeftPill(
                    screen: screen,
                    barHeight: menuBarHeight,
                    leftAppMenuMaxX: screenLeftValues[displayID]
                )
                let rightPillRect = computeRightPill(
                    screen: screen,
                    barHeight: menuBarHeight,
                    visibleRightGroupMinX: screenRightValues[displayID]
                )

                let overlayView: AppKitMenuBarOverlayView
                if let existing = overlayViewsByDisplayID[displayID] {
                    overlayView = existing
                } else {
                    let created = AppKitMenuBarOverlayView(frame: NSRect(origin: .zero, size: barFrame.size))
                    overlayViewsByDisplayID[displayID] = created
                    panel.contentView = created
                    overlayView = created
                }
                overlayView.frame = NSRect(origin: .zero, size: barFrame.size)
                overlayView.apply(
                    styling: styling,
                    barWidth: barFrame.width,
                    barHeight: barFrame.height,
                    leftPill: leftPillRect,
                    rightPill: rightPillRect
                )

                if !panel.isVisible {
                    panel.orderFrontRegardless()
                }
            }

            if styling.roundTopScreenCorners {
                activeCornerIDs.insert(displayID)
                let cornerPanel = cornerPanelsByDisplayID[displayID] ?? makeCornerOverlayPanel(frame: barFrame)
                cornerPanelsByDisplayID[displayID] = cornerPanel
                if cornerPanel.frame != barFrame {
                    cornerPanel.setFrame(barFrame, display: false)
                }
                let cornerView: TopScreenCornerMaskView
                if let existing = cornerViewsByDisplayID[displayID] {
                    cornerView = existing
                } else {
                    let created = TopScreenCornerMaskView(frame: NSRect(origin: .zero, size: barFrame.size))
                    cornerViewsByDisplayID[displayID] = created
                    cornerPanel.contentView = created
                    cornerView = created
                }
                cornerView.frame = NSRect(origin: .zero, size: barFrame.size)
                cornerView.apply(
                    barWidth: barFrame.width,
                    barHeight: barFrame.height,
                    radius: CGFloat(styling.screenCornerRadius)
                )
                if !cornerPanel.isVisible {
                    cornerPanel.orderFrontRegardless()
                }
            }
        }

        for (id, panel) in panelsByDisplayID where !activeTintIDs.contains(id) {
            panel.orderOut(nil)
            panelsByDisplayID.removeValue(forKey: id)
            overlayViewsByDisplayID.removeValue(forKey: id)
        }
        for (id, panel) in cornerPanelsByDisplayID where !activeCornerIDs.contains(id) {
            panel.orderOut(nil)
            cornerPanelsByDisplayID.removeValue(forKey: id)
            cornerViewsByDisplayID.removeValue(forKey: id)
        }
    }

    func hideAll() {
        for (_, panel) in panelsByDisplayID {
            panel.orderOut(nil)
        }
        panelsByDisplayID.removeAll()
        overlayViewsByDisplayID.removeAll()
        for (_, panel) in cornerPanelsByDisplayID {
            panel.orderOut(nil)
        }
        cornerPanelsByDisplayID.removeAll()
        cornerViewsByDisplayID.removeAll()
        lastSignature = nil
    }

    private func makeOverlayPanel(frame: NSRect) -> NSPanel {
        let p = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)))
        p.ignoresMouseEvents = true
        p.hasShadow = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.tabbingMode = .disallowed
        p.isRestorable = false
        p.setAccessibilityElement(false)
        p.setAccessibilityHidden(true)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return p
    }

    private func makeCornerOverlayPanel(frame: NSRect) -> NSPanel {
        let p = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        p.ignoresMouseEvents = true
        p.hasShadow = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.sharingType = .none
        p.hidesOnDeactivate = false
        p.tabbingMode = .disallowed
        p.isRestorable = false
        p.setAccessibilityElement(false)
        p.setAccessibilityHidden(true)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        return p
    }

    private func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }

    private func computeLeftPill(
        screen: NSScreen,
        barHeight: Double,
        leftAppMenuMaxX: Double?
    ) -> CGRect {
        let paddingX: Double = 6
        let maxAllowedWidth = screen.auxiliaryTopLeftArea?.width ?? (screen.frame.width * 0.44)
        let localMaxX: Double

        if let appMax = leftAppMenuMaxX,
           appMax > screen.frame.minX + 40,
           appMax < screen.frame.maxX {
            localMaxX = min(maxAllowedWidth - 6, max(160, (appMax - screen.frame.minX) + 22))
        } else {
            localMaxX = max(240, maxAllowedWidth - 8)
        }
        return CGRect(
            x: paddingX,
            y: 3,
            width: max(120, localMaxX - paddingX),
            height: max(18, barHeight - 6)
        )
    }

    private func computeRightPill(
        screen: NSScreen,
        barHeight: Double,
        visibleRightGroupMinX: Double?
    ) -> CGRect {
        let paddingX: Double = 6
        let rightLimit = screen.frame.width - paddingX
        let auxRightWidth = screen.auxiliaryTopRightArea?.width ?? (screen.frame.width * 0.44)

        let localStartX: Double
        if let minX = visibleRightGroupMinX, minX >= screen.frame.minX, minX <= screen.frame.maxX {
            let candidate = (minX - screen.frame.minX) - 12
            let notchFloor = screen.frame.width - auxRightWidth + 6
            localStartX = max(notchFloor, min(candidate, rightLimit - 120))
        } else {
            localStartX = max(screen.frame.width - auxRightWidth + 6, rightLimit - 240)
        }
        return CGRect(
            x: localStartX,
            y: 3,
            width: max(100, rightLimit - localStartX),
            height: max(18, barHeight - 6)
        )
    }
}

@MainActor
private final class AppKitMenuBarOverlayView: NSView {
    override var isFlipped: Bool { true }

    private var containerHostView: NSView?
    private let leftPillView = PillSurfaceView()
    private let rightPillView = PillSurfaceView()
    private let fullPillView = PillSurfaceView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear

        let host: NSView
        if #available(macOS 26.0, *) {
            let glassContainer = NSGlassEffectContainerView(frame: bounds)
            glassContainer.spacing = 12
            host = glassContainer
        } else {
            host = NSView(frame: bounds)
        }
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        containerHostView = host

        for pill in [fullPillView, leftPillView, rightPillView] {
            pill.isHidden = true
            host.addSubview(pill)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(
        styling: MenuBarStylingConfig,
        barWidth: CGFloat,
        barHeight: CGFloat,
        leftPill: CGRect,
        rightPill: CGRect
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        containerHostView?.frame = bounds
        let tintNSColor = NSColor.fromHex(styling.tintHex) ?? NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.23, alpha: 1.0)
        let cornerRadius = CGFloat(styling.cornerRadius)

        if !styling.isEnabled || styling.style == .none {
            fullPillView.isHidden = true
            leftPillView.isHidden = true
            rightPillView.isHidden = true
        } else if styling.style == .fullBarTint {
            leftPillView.isHidden = true
            rightPillView.isHidden = true
            fullPillView.isHidden = false
            fullPillView.frame = CGRect(x: 6, y: 3, width: max(40, barWidth - 12), height: max(18, barHeight - 6))
            fullPillView.configure(tint: tintNSColor, opacity: styling.opacity, cornerRadius: cornerRadius, showBorder: styling.showBorderHighlight)
        } else {
            fullPillView.isHidden = true
            leftPillView.isHidden = false
            rightPillView.isHidden = false
            leftPillView.frame = leftPill
            rightPillView.frame = rightPill
            leftPillView.configure(tint: tintNSColor, opacity: styling.opacity, cornerRadius: cornerRadius, showBorder: styling.showBorderHighlight)
            rightPillView.configure(tint: tintNSColor, opacity: styling.opacity, cornerRadius: cornerRadius, showBorder: styling.showBorderHighlight)
        }
    }
}

@MainActor
private final class TopScreenCornerMaskView: NSView {
    override var isFlipped: Bool { true }

    private let leftCornerMask = CAShapeLayer()
    private let rightCornerMask = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear
        leftCornerMask.fillColor = NSColor.black.cgColor
        rightCornerMask.fillColor = NSColor.black.cgColor
        layer?.addSublayer(leftCornerMask)
        layer?.addSublayer(rightCornerMask)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(barWidth: CGFloat, barHeight: CGFloat, radius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let r = min(radius, barHeight)
        let leftPath = CGMutablePath()
        leftPath.move(to: CGPoint(x: 0, y: 0))
        leftPath.addLine(to: CGPoint(x: r, y: 0))
        leftPath.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: -.pi / 2, endAngle: .pi, clockwise: true)
        leftPath.closeSubpath()
        leftCornerMask.path = leftPath

        let rightPath = CGMutablePath()
        rightPath.move(to: CGPoint(x: barWidth, y: 0))
        rightPath.addLine(to: CGPoint(x: barWidth - r, y: 0))
        rightPath.addArc(center: CGPoint(x: barWidth - r, y: r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        rightPath.closeSubpath()
        rightCornerMask.path = rightPath
    }
}

@MainActor
private final class PillSurfaceView: NSView {
    private var glassBacking: NSView?
    private let tintLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = .clear

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .clear
            glass.autoresizingMask = [.width, .height]
            addSubview(glass)
            glassBacking = glass
        }

        tintLayer.frame = bounds
        layer?.addSublayer(tintLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        glassBacking?.frame = bounds
        tintLayer.frame = bounds
    }

    func configure(tint: NSColor, opacity: Double, cornerRadius: CGFloat, showBorder: Bool) {
        let clampedAlpha = CGFloat(max(0.05, min(0.85, opacity)))
        if #available(macOS 26.0, *), let glass = glassBacking as? NSGlassEffectView {
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint.withAlphaComponent(clampedAlpha * 0.65)
            tintLayer.backgroundColor = tint.withAlphaComponent(clampedAlpha * 0.35).cgColor
        } else {
            tintLayer.backgroundColor = tint.withAlphaComponent(clampedAlpha).cgColor
        }
        tintLayer.cornerRadius = cornerRadius
        tintLayer.cornerCurve = .continuous
        tintLayer.borderWidth = showBorder ? 0.75 : 0.0
        tintLayer.borderColor = showBorder ? NSColor.white.withAlphaComponent(0.24).cgColor : nil
    }
}
