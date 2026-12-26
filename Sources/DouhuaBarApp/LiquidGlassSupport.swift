import AppKit
import SwiftUI
import DouhuaBarCore

@MainActor
enum LiquidGlassContainerFactory {

    private static func resolvedGlassAppearance(theme: FloatingBarTheme, fallback: NSAppearance?) -> NSAppearance? {
        switch theme {
        case .frostedDark:
            return NSAppearance(named: .darkAqua)
        case .frostedLight:
            return NSAppearance(named: .aqua)
        case .liquidGlassRegular, .liquidGlassClear, .tintedAccent:
            return fallback
        }
    }

    @available(macOS 26.0, *)
    private static func applyGlassStyle(
        to glass: NSGlassEffectView,
        theme: FloatingBarTheme,
        tintHex: String,
        cornerRadius: CGFloat,
        appearance: NSAppearance?
    ) {
        glass.appearance = appearance
        glass.cornerRadius = cornerRadius
        switch theme {
        case .liquidGlassRegular:
            glass.style = .regular
            glass.tintColor = nil
        case .liquidGlassClear:
            glass.style = .clear
            glass.tintColor = nil
        case .frostedDark:
            glass.style = .regular
            glass.tintColor = NSColor(calibratedWhite: 0.08, alpha: 0.42)
        case .frostedLight:
            glass.style = .regular
            glass.tintColor = NSColor(calibratedWhite: 0.98, alpha: 0.42)
        case .tintedAccent:
            glass.style = .regular
            glass.tintColor = NSColor.fromHex(tintHex)?.withAlphaComponent(0.32)
                ?? NSColor.controlAccentColor.withAlphaComponent(0.32)
        }
    }

    static func updateBackgroundViewIfPossible(
        _ view: NSView,
        theme: FloatingBarTheme,
        tintHex: String,
        cornerRadius: CGFloat,
        appearance: NSAppearance? = nil
    ) -> Bool {
        let resolvedAppearance = resolvedGlassAppearance(theme: theme, fallback: appearance)
        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            applyGlassStyle(
                to: glass,
                theme: theme,
                tintHex: tintHex,
                cornerRadius: cornerRadius,
                appearance: resolvedAppearance
            )
            return true
        } else if let effect = view as? NSVisualEffectView {
            effect.layer?.cornerRadius = cornerRadius
            if let resolvedAppearance {
                effect.appearance = resolvedAppearance
            }
            switch theme {
            case .frostedDark:
                effect.material = .hudWindow
            case .frostedLight:
                effect.material = .popover
            default:
                effect.material = .popover
            }
            return true
        }
        return false
    }

    static func makeBackgroundView(
        theme: FloatingBarTheme,
        tintHex: String,
        cornerRadius: CGFloat,
        appearance: NSAppearance? = nil,
        contentView: NSView
    ) -> NSView {
        let resolvedAppearance = resolvedGlassAppearance(theme: theme, fallback: appearance)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.wantsLayer = true
            applyGlassStyle(
                to: glass,
                theme: theme,
                tintHex: tintHex,
                cornerRadius: cornerRadius,
                appearance: resolvedAppearance
            )
            glass.contentView = contentView
            return glass
        } else {
            let effect = NSVisualEffectView()
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.masksToBounds = true
            effect.layer?.borderWidth = 0.75
            effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
            if let resolvedAppearance {
                effect.appearance = resolvedAppearance
            }
            switch theme {
            case .frostedDark:
                effect.material = .hudWindow
            case .frostedLight:
                effect.material = .popover
            default:
                effect.material = .popover
            }
            contentView.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(contentView)
            NSLayoutConstraint.activate([
                contentView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                contentView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                contentView.topAnchor.constraint(equalTo: effect.topAnchor),
                contentView.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
            ])
            return effect
        }
    }
}

/// Full-window translucent behind-window vibrancy backdrop so native macOS 26/27 Liquid Glass cards
/// refract live desktop wallpaper depth instead of sitting on an opaque gray slab.
struct NativeWindowBackdropView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = material
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

/// Batches sibling Liquid Glass surfaces into a unified optical pass on macOS 26/27.
struct DouhuaGlassContainer<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    /// Applies native macOS 26/27 SwiftUI Liquid Glass with crisp material fallback on macOS 14/15.
    @ViewBuilder
    func douhuaGlass(
        cornerRadius: CGFloat = 16,
        clear: Bool = false,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let tinted: Glass = tint.map { base.tint($0) } ?? base
            let finalGlass: Glass = interactive ? tinted.interactive(true) : tinted
            self.glassEffect(finalGlass, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.28), Color.white.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                )
        }
    }

    /// Applies a capsule Liquid Glass style on macOS 26/27.
    @ViewBuilder
    func douhuaGlassCapsule(clear: Bool = false, interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let tinted: Glass = tint.map { base.tint($0) } ?? base
            let finalGlass: Glass = interactive ? tinted.interactive(true) : tinted
            self.glassEffect(finalGlass, in: Capsule())
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75))
        }
    }

    /// Applies a circular Liquid Glass style on macOS 26/27 (ideal for Control Center style icon buttons).
    @ViewBuilder
    func douhuaGlassCircle(clear: Bool = false, interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = clear ? .clear : .regular
            let tinted: Glass = tint.map { base.tint($0) } ?? base
            let finalGlass: Glass = interactive ? tinted.interactive(true) : tinted
            self.glassEffect(finalGlass, in: Circle())
        } else {
            self
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75))
        }
    }

    /// Uses Apple's native `.glass` / `.glassProminent` button styles on macOS 26/27 with bordered fallback.
    @ViewBuilder
    func douhuaGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

extension NSColor {
    static func fromHex(_ hex: String) -> NSColor? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&int), cleaned.count == 6 else { return nil }
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

extension Color {
    static func fromHex(_ hex: String) -> Color {
        let ns = NSColor.fromHex(hex) ?? .controlAccentColor
        return Color(nsColor: ns)
    }
}
