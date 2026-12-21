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
        #expect(PanelStyle.allCases == [.jetBrains, .vibrant, .balanced])
        for style in [PanelStyle.vibrant, .balanced, .jetBrains] {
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
            let balanced = MonitorPalette(colorScheme: scheme, style: .balanced)
            #expect(current.style == .jetBrains)
            #expect(current.rowGlassSpec(for: .cpu).color == current.cardFill)
            #expect(balanced.rowGlassSpec(for: .cpu).isUniform)
            #expect(!vibrant.rowGlassSpec(for: .cpu).isUniform)
            #expect(vibrant.moduleTint(for: .cpu) != balanced.moduleTint(for: .cpu))
            for palette in [current, vibrant, balanced, current] {
                view.update(kind: .cpu, palette: palette)
                #expect(view.layer?.cornerRadius == palette.style.rowRadius)
                #expect(view.subviews.count == (palette.style.isClassic ? 1 : 0))
                if palette.style.isClassic {
                    let material = try #require(view.subviews.first as? NSVisualEffectView)
                    #expect(material.blendingMode == .withinWindow)
                    #expect(material.material == .menu)
                }
            }
        }
    }
}
