import AppKit
import SwiftUI
import Testing
@testable import HagimiMonitorDirect

@MainActor
struct PanelStyleTests {
    @Test func styleIsIndependentOfAppearanceAndRetiredPalette() throws {
        let domain = "panel-style-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("vibrant", forKey: "settings.colorSchemePreference")
        defaults.set("dark", forKey: "settings.themePreference")
        let settings = MonitorSettings(defaults: defaults)
        #expect(settings.panelStyle == .jetBrains)
        #expect(PanelStyle.allCases == [.jetBrains, .vibrant, .enamel, .aura, .balanced])
        for style in [PanelStyle.vibrant, .enamel, .aura, .balanced, .jetBrains] {
            settings.panelStyle = style
            let restored = MonitorSettings(defaults: defaults)
            #expect(restored.panelStyle == style)
            #expect(restored.themePreference == .dark)
        }
        defaults.set("unknown", forKey: "settings.panelStyle")
        #expect(MonitorSettings(defaults: defaults).panelStyle == .jetBrains)
    }

    @Test func cardRestylesInPlaceWithoutStackingMaterials() throws {
        let view = NativePanelCardBackdropView(frame: NSRect(x: 0, y: 0, width: 328, height: 34))
        for scheme in [ColorScheme.dark, .light] {
            let current = MonitorPalette(colorScheme: scheme)
            let vibrant = MonitorPalette(colorScheme: scheme, style: .vibrant)
            let enamel = MonitorPalette(colorScheme: scheme, style: .enamel)
            let aura = MonitorPalette(colorScheme: scheme, style: .aura)
            let balanced = MonitorPalette(colorScheme: scheme, style: .balanced)
            #expect(current.style == .jetBrains)
            #expect(current.rowGlassSpec(for: .cpu).color == current.cardFill)
            #expect(balanced.rowGlassSpec(for: .cpu).isUniform)
            #expect(!vibrant.rowGlassSpec(for: .cpu).isUniform)
            #expect(enamel.rowGlassSpec(for: .cpu).isUniform)
            #expect(enamel.rowGlassSpec(for: .cpu).tintOverlay != nil)
            #expect(enamel.cardBrightenOpacity == 0)
            #expect(enamel.style.rowRadius == CGFloat(MonitorConstants.rowCornerRadius))
            #expect(enamel.style.panelRadius == CGFloat(MonitorConstants.panelCornerRadius))
            #expect(enamel.windowOutlineWidth == 0.7)
            #expect(aura.rowGlassSpec(for: .cpu).isUniform)
            #expect(aura.rowGlassSpec(for: .cpu).horizontalTintStops != nil)
            #expect(aura.cardBorderGradientColors(for: .cpu) != nil)
            #expect(aura.cardBrightenOpacity == 0)
            #expect(aura.style.rowRadius == CGFloat(MonitorConstants.rowCornerRadius))
            #expect(aura.style.panelRadius == CGFloat(MonitorConstants.panelCornerRadius))
            #expect(aura.windowOutlineWidth == 0.7)
            #expect(aura.auraWashOpacity(reduceTransparency: true) == 1)
            #expect(aura.moduleTint(for: .cpu) == current.moduleTint(for: .cpu))
            #expect(vibrant.moduleTint(for: .cpu) != balanced.moduleTint(for: .cpu))
            #expect(enamel.moduleTint(for: .cpu) != vibrant.moduleTint(for: .cpu))
            #expect(enamel.moduleTint(for: .cpu) != balanced.moduleTint(for: .cpu))
            #expect(enamel.moduleTint(for: .cpu) != current.moduleTint(for: .cpu))
            for palette in [current, vibrant, enamel, aura, balanced, current] {
                view.update(kind: .cpu, palette: palette)
                #expect(view.layer?.cornerRadius == palette.style.rowRadius)
                #expect(view.subviews.count == (palette.style.usesMaterialCard ? 1 : 0))
                if palette.style.usesMaterialCard {
                    let material = try #require(view.subviews.first as? NSVisualEffectView)
                    #expect(material.blendingMode == .withinWindow)
                    #expect(material.material == .menu)
                    #expect(material.layer?.cornerRadius == palette.style.rowRadius)
                    let expectedScale = NSScreen.main?.backingScaleFactor ?? 2
                    let sublayers = try #require(material.layer?.sublayers)
                    for sublayer in sublayers where sublayer is CAShapeLayer || sublayer is CAGradientLayer {
                        if let mask = sublayer.mask {
                            #expect(sublayer.contentsScale == expectedScale)
                            #expect(mask.contentsScale == expectedScale)
                        } else if sublayer is CAShapeLayer {
                            #expect(sublayer.contentsScale == expectedScale)
                        }
                    }
                }
            }
        }
    }
}
