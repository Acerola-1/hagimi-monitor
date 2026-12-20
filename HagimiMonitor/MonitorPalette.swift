import SwiftUI

struct MonitorPalette {
    /// 模块实色上的控件前景，明暗外观共用以稳定对比。
    static let selectedControlForeground = Color(hex: 0x171D2A)

    let colorScheme: ColorScheme

    private var isDark: Bool {
        colorScheme == .dark
    }

    var primaryText: Color {
        isDark ? Color(hex: 0xEFEFF0) : Color(hex: 0x32394E)
    }

    /// 读数接近主文字，次要文字和标签逐级降低对比。
    var valueText: Color {
        isDark ? Color(hex: 0xF2F1F7) : Color(hex: 0x394155)
    }

    var secondaryText: Color {
        isDark ? Color(hex: 0xE1DFEB) : Color(hex: 0x53586E)
    }

    var captionText: Color {
        isDark ? Color(hex: 0xCBC8DA) : Color(hex: 0x666A7E)
    }

    /// 指标格、进度槽和展开区内衬共用。
    /// 调试构建可用 `-HagimiTrackFill` 覆盖当前外观下的浓度。
    var trackFill: Color {
        if let override = TemporaryInstanceOverrides.trackFillOpacity {
            return isDark ? Color.white.opacity(override) : Color(hex: 0x3C485A).opacity(override)
        }
        return isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.042)
    }

    /// 主行成对读数的浅底。
    var rowGrooveFill: Color {
        isDark ? trackFill : Color.black.opacity(0.058)
    }

    /// 卡片 0.5pt 细描边：浅色提供清晰物理边界，深色保持无边框。
    var cardBorderColor: Color {
        isDark ? .clear : Color.black.opacity(0.07)
    }

    /// 毛玻璃按钮描边。明暗和两种配色共用 10% 白。
    var materialButtonStroke: Color {
        Color.white.opacity(0.10)
    }

    func liveDot(for loadLevel: MenuBarComputeLoadLevel) -> Color {
        Color(nsColor: loadLevel.coreColor(darkMode: isDark))
    }

    var displayTint: Color {
        Color(hex: isDark ? 0x64748B : 0x52637A)
    }

    func moduleTint(for kind: MonitorKind) -> Color {
        switch kind {
        case .cpu: Color(hex: isDark ? 0xFF8B47 : 0xD35B19)
        case .gpu: Color(hex: isDark ? 0xBA89FF : 0x8051DB)
        case .memory: Color(hex: isDark ? 0x5EAAFF : 0x2878DB)
        case .storage: Color(hex: isDark ? 0xFF719B : 0xCD3E70)
        case .network: Color(hex: isDark ? 0x38D6C3 : 0x00877D)
        case .battery: Color(hex: isDark ? 0x76CE68 : 0x288443)
        case .fan: Color(hex: isDark ? 0x8B95F9 : 0x5969C5)
        case .bluetooth: Color(hex: isDark ? 0x729FFF : 0x416CCE)
        }
    }

    /// 严重档红:SwiftUI 侧经 `severityTint` 取色,AppKit 绘制路径(菜单栏红点)
    /// 数值同源,避免两套绘制各写一个红。
    static let criticalTintHex: UInt32 = 0xD94848

    func severityTint(for severity: MonitorSeverity) -> Color {
        if isDark {
            switch severity {
            case .calm: return Color(hex: 0x74CA80)
            case .warning: return Color(hex: 0xF4BD65)
            case .critical: return Color(hex: Self.criticalTintHex)
            }
        }
        switch severity {
        case .calm: return Color(hex: 0x1D854D)
        case .warning: return Color(hex: 0x9B6915)
        case .critical: return Color(hex: 0xC93838)
        }
    }

    func color(for tone: RowValueTone) -> Color {
        switch tone {
        case .neutral: return valueText
        case .severity(let severity): return severityTint(for: severity)
        }
    }

    /// 快捷功能统一强调色 Hex:全部工具共用一紫,激活状态一眼可辨,
    /// 供 SwiftUI 与 AppKit (如 MenuBarHUDBadge) 统一定义单源真理。
    static let quickToolTintHex: UInt32 = 0xA855F7

    /// 快捷功能统一强调色:全部工具共用一紫,激活状态一眼可辨,
    /// 不随主题切换漂移。
    var quickToolTint: Color {
        Color(hex: Self.quickToolTintHex)
    }

    /// 快捷功能磁贴点亮态底色:强调色低透明铺底,深色模式下稍亮
    /// 以维持可辨识度。
    var quickToolActiveFill: Color {
        quickToolTint.opacity(isDark ? 0.16 : 0.10)
    }

    /// 内衬不叠加核心组颜色；小圆环用实色区分负载和轨道。
    var coreSurface: Color {
        isDark ? Color(hex: 0xD6D2FF).opacity(0.078) : Color(hex: 0x565184).opacity(0.065)
    }
    var detailTrack: Color {
        Color(hex: isDark ? 0x55516E : 0xC6C4D8)
    }
    var performanceCoreTint: Color {
        Color(hex: isDark ? 0xBEACFF : 0x6C4BC4)
    }
    var secondaryPerformanceCoreTint: Color { performanceCoreTint }
    var superCoreTint: Color {
        Color(hex: isDark ? 0xFFBC82 : 0xB65416)
    }
    var efficiencyCoreTint: Color {
        Color(hex: isDark ? 0x80CBFF : 0x196AA9)
    }

    /// 分布条与图例共用实色。用户段呼应 CPU 主行，空闲段沿用中性的紫灰。
    var cpuUserTint: Color { Color(hex: isDark ? 0xFFB174 : 0xCC5A17) }
    var cpuSystemTint: Color { Color(hex: isDark ? 0xB8A8FF : 0x6F52C7) }
    var cpuIdleTint: Color { Color(hex: isDark ? 0x585472 : 0xBEBBD0) }

    /// 分页选中态单独搭配文字和底色，不受下层渐变影响。
    var powerTabFill: Color { Color(hex: isDark ? 0x84CEAF : 0x23795F) }
    var powerTabText: Color { Color(hex: isDark ? 0x132E2B : 0xFFFFFF) }
    var powerTabTrack: Color {
        isDark ? Color.black.opacity(0.18) : Color(hex: 0x655B91).opacity(0.09)
    }
    var powerTabHover: Color {
        isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.48)
    }

    /// 原生行卡与 SwiftUI 预览共用中性底色。
    var cardFill: Color {
        isDark ? Color.black.opacity(0.27) : Color.white.opacity(0.625)
    }

    var neutralGlassTint: Color {
        isDark ? Color.black.opacity(0.22) : Color.white.opacity(0.18)
    }

    var cardBrightenOpacity: Double {
        isDark ? 0.01 : TemporaryInstanceOverrides.lightCardBrightenOpacity ?? 0.10
    }

    /// 展开区的分隔只表示层级，避免把各模块色延伸到整条横线。
    var detailRule: Color {
        Color(hex: isDark ? 0xD2CAFF : 0x615B86).opacity(isDark ? 0.14 : 0.15)
    }
    func rowSeparator(for kind: MonitorKind) -> Color { detailRule }
    var displaySeparator: Color { detailRule }

    var displayBadgeFill: Color {
        displayTint.opacity(isDark ? 0.18 : 0.11)
    }

    func badgeFill(for kind: MonitorKind) -> Color {
        moduleTint(for: kind).opacity(isDark ? 0.20 : 0.12)
    }
}

/// 调试构建用来区分并排打开的临时实例。
/// `-HagimiInstanceLabel` 显示在面板标题旁；`-HagimiTrackFill` 覆盖当前外观下指标格和凹槽的浓度；
/// `-HagimiCardBrighten` 覆盖浅色行卡白罩。正式包不读这些参数。
enum TemporaryInstanceOverrides {
    static var label: String? {
        #if DEBUG
        let value = UserDefaults.standard.string(forKey: "HagimiInstanceLabel") ?? ""
        return value.isEmpty ? nil : value
        #else
        return nil
        #endif
    }

    static var trackFillOpacity: Double? {
        #if DEBUG
        guard UserDefaults.standard.object(forKey: "HagimiTrackFill") != nil else { return nil }
        let value = UserDefaults.standard.double(forKey: "HagimiTrackFill")
        guard value >= 0, value <= 1 else { return nil }
        return value
        #else
        return nil
        #endif
    }

    static var lightCardBrightenOpacity: Double? {
        #if DEBUG
        guard UserDefaults.standard.object(forKey: "HagimiCardBrighten") != nil else { return nil }
        let value = UserDefaults.standard.double(forKey: "HagimiCardBrighten")
        guard value >= 0, value <= 1 else { return nil }
        return value
        #else
        return nil
        #endif
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

}
