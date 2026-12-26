import AppKit
import SwiftUI
import DouhuaBarCore

@MainActor
final class MenuBarAppearanceOverlayController {
    private struct OverlayUpdateSignature: Equatable {
        let styling: MenuBarStylingConfig
        let perScreenRightMinX: [CGDirectDisplayID: Int]
        let perScreenLeftMaxX: [CGDirectDisplayID: Int]
        let screenFrames: [CGRect]
    }

    private var panelsByDisplayID: [CGDirectDisplayID: NSPanel] = [:]
    private var hostingViewsByDisplayID: [CGDirectDisplayID: NSHostingView<MenuBarOverlayStripView>] = [:]
    private var lastSignature: OverlayUpdateSignature?

    func update(
        styling: MenuBarStylingConfig,
        visibleRightItemFrames: [CGRect],
        leftAppMenuMaxX: Double?
    ) {
        guard styling.isEnabled, styling.style != .none else {
            hideAll()
            return
        }

        let activeScreens = NSScreen.screens
        var perScreenRightMinX: [CGDirectDisplayID: Int] = [:]
        var perScreenLeftMaxX: [CGDirectDisplayID: Int] = [:]
        var screenRightValues: [CGDirectDisplayID: Double] = [:]
        var screenLeftValues: [CGDirectDisplayID: Double] = [:]

        let relativeLeftWidth: Double? = {
            guard let appMax = leftAppMenuMaxX,
                  let ownerScreen = activeScreens.first(where: {
                      Double($0.frame.minX) <= appMax && appMax <= Double($0.frame.maxX)
                  }) else {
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
            if let relWidth = relativeLeftWidth {
                let mapped = min(Double(screen.frame.maxX) - 120.0, Double(screen.frame.minX) + relWidth)
                screenLeftValues[id] = mapped
                perScreenLeftMaxX[id] = Int(mapped.rounded())
            }
        }

        let signature = OverlayUpdateSignature(
            styling: styling,
            perScreenRightMinX: perScreenRightMinX,
            perScreenLeftMaxX: perScreenLeftMaxX,
            screenFrames: activeScreens.map(\.frame)
        )
        if lastSignature == signature, !panelsByDisplayID.isEmpty {
            return
        }
        lastSignature = signature

        var activeIDs = Set<CGDirectDisplayID>()

        for screen in activeScreens {
            guard let displayID = displayID(for: screen) else { continue }
            activeIDs.insert(displayID)

            let menuBarHeight = max(24.0, screen.frame.maxY - screen.visibleFrame.maxY)
            guard menuBarHeight >= 20, menuBarHeight <= 60 else { continue }

            let barFrame = NSRect(
                x: screen.frame.minX,
                y: screen.frame.maxY - menuBarHeight,
                width: screen.frame.width,
                height: menuBarHeight
            )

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

            let view = MenuBarOverlayStripView(
                styling: styling,
                barHeight: menuBarHeight,
                barWidth: screen.frame.width,
                leftPill: leftPillRect,
                rightPill: rightPillRect
            )
            if let hosting = hostingViewsByDisplayID[displayID] {
                hosting.rootView = view
                if panel.contentView !== hosting {
                    panel.contentView = hosting
                }
            } else {
                let hosting = NSHostingView(rootView: view)
                hosting.sizingOptions = []
                hostingViewsByDisplayID[displayID] = hosting
                panel.contentView = hosting
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }

        for (id, panel) in panelsByDisplayID where !activeIDs.contains(id) {
            panel.orderOut(nil)
            panelsByDisplayID.removeValue(forKey: id)
            hostingViewsByDisplayID.removeValue(forKey: id)
        }
    }

    func hideAll() {
        for (_, panel) in panelsByDisplayID {
            panel.orderOut(nil)
        }
        panelsByDisplayID.removeAll()
        hostingViewsByDisplayID.removeAll()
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
            // Generous +22pt buffer prevents clipping wide CJK/Japanese menu labels like "ヘルプ".
            localMaxX = min(maxAllowedWidth - 6, max(160, (appMax - screen.frame.minX) + 22))
        } else {
            // Without AX measurement, safely cover the full left auxiliary menu region rather than clipping mid-menu.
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

private struct MenuBarOverlayStripView: View {
    let styling: MenuBarStylingConfig
    let barHeight: Double
    let barWidth: Double
    let leftPill: CGRect
    let rightPill: CGRect

    var body: some View {
        let tint = Color.fromHex(styling.tintHex)
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: barWidth, height: barHeight)

            switch styling.style {
            case .none:
                EmptyView()
            case .fullBarTint:
                pillShape(
                    tint: tint,
                    rect: CGRect(x: 6, y: 3, width: max(40, barWidth - 12), height: max(18, barHeight - 6))
                )
            case .separatePills:
                Group {
                    pillShape(tint: tint, rect: leftPill)
                    pillShape(tint: tint, rect: rightPill)
                }
            }
        }
        .frame(width: barWidth, height: barHeight, alignment: .topLeading)
    }

    @ViewBuilder
    private func pillShape(tint: Color, rect: CGRect) -> some View {
        RoundedRectangle(cornerRadius: styling.cornerRadius, style: .continuous)
            .fill(tint.opacity(styling.opacity))
            .overlay(
                RoundedRectangle(cornerRadius: styling.cornerRadius, style: .continuous)
                    .strokeBorder(
                        styling.showBorderHighlight ? Color.white.opacity(0.24) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .douhuaGlass(
                cornerRadius: styling.cornerRadius,
                clear: true,
                tint: tint.opacity(styling.opacity * 0.65)
            )
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }
}
