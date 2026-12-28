import SwiftUI

nonisolated enum PanelStyle: String, CaseIterable, Identifiable, Sendable {
    case jetBrains, vibrant, enamel, aura, balanced

    var id: String { rawValue }
    var title: String {
        switch self {
        case .jetBrains: String(localized: "settings.panelStyle.jetBrains")
        case .vibrant: String(localized: "settings.panelStyle.vibrant")
        case .enamel: String(localized: "settings.panelStyle.enamel")
        case .aura: String(localized: "settings.panelStyle.aura")
        case .balanced: String(localized: "settings.panelStyle.balanced")
        }
    }

    var isClassic: Bool { self == .vibrant || self == .balanced }
    var isEnamel: Bool { self == .enamel }
    var isAura: Bool { self == .aura }
    /// 除 JetBrains 外均在行卡内挂载窗口内毛玻璃。
    var usesMaterialCard: Bool { self != .jetBrains }
    var rowRadius: CGFloat { isClassic ? MonitorConstants.classicCornerRadius : MonitorConstants.rowCornerRadius }
    var panelRadius: CGFloat { isClassic ? MonitorConstants.classicCornerRadius : MonitorConstants.panelCornerRadius }
}

extension EnvironmentValues {
    @Entry var panelStyle: PanelStyle = .jetBrains
}

struct MonitorPalette: Equatable {
    /// 模块实色上的控件前景，明暗外观共用以稳定对比。
    static let selectedControlForeground = Color(hex: 0x171D2A)

    let colorScheme: ColorScheme
    let style: PanelStyle

    init(colorScheme: ColorScheme, style: PanelStyle = .jetBrains) {
        self.colorScheme = colorScheme
        self.style = style
    }

    private var isDark: Bool {
        colorScheme == .dark
    }

    var primaryText: Color {
        if style == .enamel { return isDark ? Color(hex: 0xF5F3EF) : Color(hex: 0x19171F) }
        if style == .aura { return isDark ? Color(hex: 0xF7F6FA) : Color(hex: 0x202436) }
        if style.isClassic { return isDark ? Color.white.opacity(0.96) : Color(hex: 0x171D2A) }
        return isDark ? Color(hex: 0xEFEFF0) : Color(hex: 0x32394E)
    }

    /// 读数接近主文字，次要文字和标签逐级降低对比。
    var valueText: Color {
        if style == .enamel { return isDark ? Color(hex: 0xF5F3EF) : Color(hex: 0x19171F) }
        if style == .aura { return isDark ? Color.white : Color(hex: 0x181C2B) }
        if style.isClassic { return isDark ? Color.white.opacity(0.90) : Color(hex: 0x222938) }
        return isDark ? Color(hex: 0xF2F1F7) : Color(hex: 0x394155)
    }

    var secondaryText: Color {
        if style == .enamel { return isDark ? Color(hex: 0xE3DEE3) : Color(hex: 0x393540) }
        if style == .aura { return isDark ? Color(hex: 0xD2CFE0) : Color(hex: 0x454A5F) }
        if style.isClassic { return isDark ? Color.white.opacity(0.82) : Color(hex: 0x343C4A) }
        return isDark ? Color(hex: 0xE1DFEB) : Color(hex: 0x53586E)
    }

    var captionText: Color {
        if style == .enamel { return isDark ? Color(hex: 0xBFB9C4) : Color(hex: 0x605969) }
        if style == .aura { return isDark ? Color(hex: 0xA8ABBE) : Color(hex: 0x595F73) }
        if style.isClassic { return isDark ? Color.white.opacity(0.78) : Color(hex: 0x4A5362) }
        return isDark ? Color(hex: 0xCBC8DA) : Color(hex: 0x666A7E)
    }

    /// 指标格、进度槽和展开区内衬共用。
    /// 调试构建可用 `-HagimiTrackFill` 覆盖当前外观下的浓度。
    var trackFill: Color {
        if let override = TemporaryInstanceOverrides.trackFillOpacity {
            return isDark ? Color.white.opacity(override) : Color(hex: 0x3C485A).opacity(override)
        }
        if style == .aura {
            return isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.045)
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

    /// 毛玻璃按钮描边。明暗和所有主题共用 10% 白。
    var materialButtonStroke: Color {
        Color.white.opacity(0.10)
    }

    func liveDot(for loadLevel: MenuBarComputeLoadLevel) -> Color {
        Color(nsColor: loadLevel.coreColor(darkMode: isDark))
    }

    var displayTint: Color {
        switch style {
        case .enamel:
            return Color(hex: isDark ? 0xE26EB2 : 0xAC327F)
        case .balanced:
            return Color(hex: isDark ? 0x7D92B5 : 0x526787)
        case .vibrant, .jetBrains, .aura:
            // 中性蓝灰作为附属信息行色相，浅色下压深以保证对比度。
            return Color(hex: isDark ? 0x64748B : 0x52637A)
        }
    }

    func moduleTint(for kind: MonitorKind) -> Color {
        switch style {
        case .enamel:
            enamelModuleTint(for: kind)
        case .balanced:
            balancedModuleTint(for: kind)
        case .vibrant:
            vibrantModuleTint(for: kind)
        case .jetBrains, .aura:
            jetBrainsModuleTint(for: kind)
        }
    }

    /// 釉彩模块色相取自 Enamel 预览的 OKLCH 色轮（浅 L=0.525/C=0.176，深 L=0.695/C=0.163）。
    private func enamelModuleTint(for kind: MonitorKind) -> Color {
        switch kind {
        case .cpu: Color(hex: isDark ? 0xEF734C : 0xB73800)
        case .gpu: Color(hex: isDark ? 0xB081F0 : 0x7F49BD)
        case .fan: Color(hex: isDark ? 0x00B1C5 : 0x007886)
        case .memory: Color(hex: isDark ? 0x00B888 : 0x007E5C)
        case .storage: Color(hex: isDark ? 0xD28D00 : 0x905F00)
        case .network: Color(hex: isDark ? 0x2CA4FB : 0x006FB3)
        case .battery: Color(hex: isDark ? 0x6BB343 : 0x3B7D00)
        case .bluetooth: Color(hex: isDark ? 0x8192FF : 0x515ACD)
        }
    }

    private func jetBrainsModuleTint(for kind: MonitorKind) -> Color {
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
        if style == .enamel {
            switch severity {
            case .calm: return Color(hex: isDark ? 0x46C398 : 0x00684B)
            case .warning: return Color(hex: isDark ? 0xF2B94B : 0x8B4E05)
            case .critical: return Color(hex: isDark ? 0xFF7781 : 0xB31538)
            }
        }
        if isDark {
            switch style {
            case .jetBrains, .aura:
                switch severity {
                case .calm: return Color(hex: 0x74CA80)
                case .warning: return Color(hex: 0xF4BD65)
                case .critical: return Color(hex: Self.criticalTintHex)
                }
            case .balanced:
                // 平衡深色使用高辨识度状态强调色，区分三档严重度。
                switch severity {
                case .calm: return Color(hex: 0x36B370)
                case .warning: return Color(hex: 0xD4982A)
                case .critical: return Color(hex: 0xE85454)
                }
            case .vibrant:
                // 活力深色使用克制饱和度状态色，与高饱和模块底色保持平衡。
                switch severity {
                case .calm: return Color(hex: 0x2F9E64)
                case .warning: return Color(hex: 0xB8872E)
                case .critical: return Color(hex: Self.criticalTintHex)
                }
            case .enamel:
                return Color(hex: Self.criticalTintHex)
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

    /// 釉彩与浮光的核心组卡片带同色相斜向微晕与细描边；其余主题维持中性内衬。
    func coreClusterFill(for tint: Color) -> AnyShapeStyle {
        if style == .enamel {
            return AnyShapeStyle(LinearGradient(
                colors: [tint.opacity(isDark ? 0.22 : 0.14), tint.opacity(isDark ? 0.10 : 0.055)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        }
        if style == .aura {
            return AnyShapeStyle(LinearGradient(
                colors: [tint.opacity(isDark ? 0.18 : 0.12), tint.opacity(isDark ? 0.06 : 0.04)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        }
        return AnyShapeStyle(coreSurface)
    }

    func coreClusterBorder(for tint: Color) -> Color {
        if style == .enamel { return tint.opacity(0.22) }
        if style == .aura { return tint.opacity(isDark ? 0.24 : 0.20) }
        return .clear
    }

    var detailTrack: Color {
        if style == .enamel {
            return isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)
        }
        if style == .aura {
            return isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)
        }
        return Color(hex: isDark ? 0x55516E : 0xC6C4D8)
    }
    var performanceCoreTint: Color {
        switch style {
        case .jetBrains, .aura:
            Color(hex: isDark ? 0xBEACFF : 0x6C4BC4)
        case .enamel:
            Color(hex: isDark ? 0x548FEB : 0x375FB6)
        case .balanced:
            Color(hex: isDark ? 0xFF8F45 : 0xD25E28)
        case .vibrant:
            Color(hex: isDark ? 0x82BCFF : 0x1B57B5)
        }
    }

    /// 三组核心同时出现时，平衡配色的性能核改用冷蓝，避免和超核的橙色叠在一起。
    var secondaryPerformanceCoreTint: Color {
        switch style {
        case .jetBrains, .enamel, .aura, .vibrant:
            performanceCoreTint
        case .balanced:
            Color(hex: isDark ? 0x5C96FF : 0x2E64D4)
        }
    }

    var superCoreTint: Color {
        switch style {
        case .jetBrains, .aura:
            Color(hex: isDark ? 0xFFBC82 : 0xB65416)
        case .enamel:
            enamelModuleTint(for: .cpu)
        case .balanced:
            Color(hex: isDark ? 0xFF8F45 : 0xD25E28)
        case .vibrant:
            Color(hex: isDark ? 0xB07CFF : 0x6E3CC8)
        }
    }

    var efficiencyCoreTint: Color {
        switch style {
        case .jetBrains, .aura:
            Color(hex: isDark ? 0x80CBFF : 0x196AA9)
        case .enamel:
            Color(hex: isDark ? 0x10B499 : 0x007968)
        case .balanced:
            Color(hex: isDark ? 0x3DCC70 : 0x1A8A48)
        case .vibrant:
            Color(hex: isDark ? 0x38E0BD : 0x007963)
        }
    }

    var cpuUserTint: Color {
        if style == .enamel { return enamelModuleTint(for: .cpu) }
        if style == .jetBrains || style == .aura { return Color(hex: isDark ? 0xFFB174 : 0xCC5A17) }
        if isDark { return moduleTint(for: .cpu) }
        return Color(hex: style == .vibrant ? 0xED883D : 0xDE8249)
    }

    var cpuSystemTint: Color {
        if style == .enamel { return Color(hex: isDark ? 0xDE659A : 0xAC3370) }
        if style.isClassic { return Color(hex: isDark ? 0xF58FAB : 0xD86482) }
        return Color(hex: isDark ? 0xB8A8FF : 0x6F52C7)
    }

    var cpuIdleTint: Color {
        if style == .enamel { return captionText.opacity(0.29) }
        return Color(hex: isDark ? 0x585472 : 0xBEBBD0)
    }

    /// 分页选中态单独搭配文字和底色，不受下层渐变影响。
    var powerTabFill: Color { Color(hex: isDark ? 0x84CEAF : 0x23795F) }
    var powerTabText: Color { Color(hex: isDark ? 0x132E2B : 0xFFFFFF) }
    var powerTabTrack: Color {
        isDark ? Color.black.opacity(0.18) : Color(hex: 0x655B91).opacity(0.09)
    }
    var powerTabHover: Color {
        isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.48)
    }

    /// 原生行卡与 SwiftUI 预览共用行底色。
    var cardFill: Color {
        if style == .enamel {
            return (isDark ? Color(hex: 0x24232A) : Color(hex: 0xFFFDFA)).opacity(0.85)
        }
        if style == .aura {
            return Color.white.opacity(isDark ? 0.042 : 0.44)
        }
        return isDark ? Color.black.opacity(0.27) : Color.white.opacity(0.625)
    }

    /// 面板外层玻璃着色、反光与描边参数（集中给 NativePanelSurface 消费）。
    func windowGlassFill(reduceTransparency: Bool) -> Color {
        let base = isDark ? Color(hex: 0x121116) : Color(hex: 0xEAE6DF)
        return base.opacity(reduceTransparency ? 1 : (isDark ? 0.90 : 0.86))
    }

    func auraWashOpacity(reduceTransparency: Bool) -> CGFloat {
        reduceTransparency ? 1 : (isDark ? 0.38 : 0.48)
    }

    var auraSheenColors: [Color] {
        [
            Color.white.opacity(isDark ? 0.09 : 0.42),
            .clear,
            isDark ? Color(hex: 0x9B8CFF).opacity(0.06) : Color.white.opacity(0.16),
        ]
    }

    var auraOutlineColors: [Color] {
        isDark
            ? [Color.white.opacity(0.24), Color.white.opacity(0.07)]
            : [Color.white.opacity(0.90), Color.white.opacity(0.38)]
    }

    var windowOutlineColor: Color {
        if style == .enamel { return Color.white.opacity(isDark ? 0.22 : 0.92) }
        return isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.25)
    }

    var windowOutlineWidth: CGFloat {
        style == .enamel || style == .aura ? 0.7 : 0.5
    }

    /// 行卡片左缘微晕与斜向切边渐变，供 NativePanelCardBackdrop 与设置预览同源读取。
    func cardBorderGradientColors(for kind: MonitorKind?) -> [Color]? {
        guard style == .aura else { return nil }
        let tint = kind.map { moduleTint(for: $0) } ?? displayTint
        return isDark
            ? [tint.opacity(0.24), Color.white.opacity(0.06)]
            : [Color.white.opacity(0.80), Color.black.opacity(0.055)]
    }

    /// 展开区的分隔只表示层级，避免把各模块色延伸到整条横线。
    var detailRule: Color {
        Color(hex: isDark ? 0xD2CAFF : 0x615B86).opacity(isDark ? 0.14 : 0.15)
    }

    /// 行卡片表面渐变与填充规格：平衡为均布中性玻璃；釉彩为温润底色叠模块微染；浮光为轻透玻璃叠左缘横向微晕；活力按明暗分层竖向衰减。
    struct RowGlassSpec {
        struct HorizontalStop {
            let color: Color
            let location: CGFloat
        }

        let color: Color
        let fullOpacity: Double
        let faintOpacity: Double
        let fadeEnd: Double
        let isUniform: Bool
        var tintOverlay: Color? = nil
        var horizontalTintStops: [HorizontalStop]? = nil
    }

    func rowGlassSpec(for kind: MonitorKind?) -> RowGlassSpec {
        if style == .enamel {
            let tint = kind.map { moduleTint(for: $0) } ?? displayTint
            return RowGlassSpec(color: cardFill, fullOpacity: 1, faintOpacity: 1,
                                fadeEnd: MonitorConstants.rowTintFadeEnd, isUniform: true,
                                tintOverlay: tint.opacity(0.042))
        }
        if style == .aura {
            let tint = kind.map { moduleTint(for: $0) } ?? displayTint
            return RowGlassSpec(
                color: cardFill, fullOpacity: 1, faintOpacity: 1,
                fadeEnd: MonitorConstants.rowTintFadeEnd, isUniform: true,
                horizontalTintStops: [
                    .init(color: tint.opacity(isDark ? 0.14 : 0.085), location: 0),
                    .init(color: tint.opacity(isDark ? 0.04 : 0.025), location: 0.24),
                    .init(color: .clear, location: 0.52),
                ]
            )
        }
        if style != .vibrant {
            return RowGlassSpec(color: style == .jetBrains ? cardFill : neutralGlassTint, fullOpacity: 1, faintOpacity: 1,
                                fadeEnd: MonitorConstants.rowTintFadeEnd, isUniform: true)
        }
        if isDark {
            let tint = kind.map { moduleTint(for: $0) } ?? displayTint
            return RowGlassSpec(color: tint, fullOpacity: 0.16,
                                faintOpacity: MonitorConstants.rowTintFaintOpacity,
                                fadeEnd: MonitorConstants.rowTintFadeEnd, isUniform: false)
        }
        // 浅色活力：行头仅附轻度微晕（暖色使用解耦底色），在 108pt 处完全衰减至透明，保持展开区中性可读。
        let surface = kind.map { vibrantLightSurfaceTint(for: $0) } ?? displayTint
        let isWarm = kind == .cpu || kind == .storage
        return RowGlassSpec(color: surface, fullOpacity: isWarm ? 0.024 : 0.032,
                            faintOpacity: 0.0, fadeEnd: 108.0, isUniform: false)
    }

    /// 行玻璃填充:平衡为均布中性玻璃;釉彩叠加模块色轻染;浮光叠左缘横向微晕;活力按明暗分层衰减。
    @ViewBuilder
    func rowGlassFill(for kind: MonitorKind?) -> some View {
        let spec = rowGlassSpec(for: kind)
        if spec.isUniform {
            if let stops = spec.horizontalTintStops {
                spec.color.overlay {
                    LinearGradient(
                        stops: stops.map { .init(color: $0.color, location: $0.location) },
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
            } else if let overlay = spec.tintOverlay {
                spec.color.overlay(overlay)
            } else {
                spec.color
            }
        } else {
            RowGlassFadeFill(
                tint: spec.color,
                fullOpacity: spec.fullOpacity,
                faintOpacity: spec.faintOpacity,
                fadeEnd: spec.fadeEnd
            )
        }
    }

    /// 行卡白罩，内容和原生底座共用，保持材质层次一致。
    /// 调试构建可用 `-HagimiCardBrighten` 覆盖浅色这一层。
    var cardBrightenOpacity: Double {
        if !isDark, let override = TemporaryInstanceOverrides.lightCardBrightenOpacity {
            return override
        }
        switch style {
        case .enamel, .aura:
            return 0
        case .balanced:
            return isDark ? 0.01 : 0.08
        case .vibrant, .jetBrains:
            return isDark ? 0.01 : 0.10
        }
    }

    func rowSeparator(for kind: MonitorKind) -> Color {
        switch style {
        case .jetBrains:
            return detailRule
        case .aura:
            return isDark ? Color.white.opacity(0.09) : Color(hex: 0x615B86).opacity(0.14)
        case .enamel:
            return moduleTint(for: kind).opacity(0.23)
        case .balanced:
            return neutralSeparator
        case .vibrant:
            return moduleTint(for: kind).opacity(isDark ? 0.28 : 0.11)
        }
    }

    var displaySeparator: Color {
        switch style {
        case .jetBrains:
            return detailRule
        case .aura:
            return isDark ? Color.white.opacity(0.09) : Color(hex: 0x615B86).opacity(0.14)
        case .enamel:
            return displayTint.opacity(0.23)
        case .balanced:
            return neutralSeparator
        case .vibrant:
            return isDark ? displayTint.opacity(0.28) : Color.black.opacity(0.08)
        }
    }

    var displayBadgeFill: Color {
        switch style {
        case .balanced:
            if isDark {
                return Color(hex: 0x7A91B4).opacity(0.16)
            }
            return displayTint.opacity(0.11)
        case .vibrant, .jetBrains, .enamel, .aura:
            return displayTint.opacity(isDark ? 0.18 : 0.11)
        }
    }

    func badgeFill(for kind: MonitorKind) -> Color {
        switch style {
        case .balanced:
            moduleTint(for: kind).opacity(isDark ? 0.18 : 0.10)
        case .vibrant, .jetBrains, .enamel, .aura:
            moduleTint(for: kind).opacity(isDark ? 0.20 : 0.12)
        }
    }

    /// 平衡行的中性玻璃。
    var neutralGlassTint: Color {
        if isDark { return Color.black.opacity(0.22) }
        return Color.white.opacity(0.18)
    }

    private var neutralSeparator: Color {
        if isDark {
            return Color(hex: 0x7A91B4).opacity(0.22)
        }
        return Color.black.opacity(0.08)
    }

    private func balancedModuleTint(for kind: MonitorKind) -> Color {
        switch kind {
        case .cpu:
            return Color(hex: isDark ? 0xE08355 : 0xC25E2E)
        case .gpu:
            return Color(hex: isDark ? 0x7E82F2 : 0x5B5FD1)
        case .memory:
            return Color(hex: isDark ? 0x45B2A5 : 0x22877C)
        case .storage:
            return Color(hex: isDark ? 0xB89D6E : 0x8A6F44)
        case .network:
            return Color(hex: isDark ? 0x47A8D4 : 0x1E7CA6)
        case .battery:
            return Color(hex: isDark ? 0x4CC275 : 0x2FA85F)
        case .fan:
            return Color(hex: isDark ? 0x64B5CC : 0x368199)
        case .bluetooth:
            return Color(hex: isDark ? 0x5594E8 : 0x2F6BC0)
        }
    }

    private func vibrantModuleTint(for kind: MonitorKind) -> Color {
        if isDark {
            // 深色活力使用高饱和前景，适配暗底发光层次。
            switch kind {
            case .cpu: return Color(hex: 0xF97316)
            case .gpu: return Color(hex: 0xA855F7)
            case .memory: return Color(hex: 0x1192E8)
            case .storage: return Color(hex: 0xB28600)
            case .network: return Color(hex: 0x009D9A)
            case .battery: return Color(hex: 0x2AB55E)
            case .fan: return Color(hex: 0x6366F1)
            case .bluetooth: return Color(hex: 0x0082FC)
            }
        }
        // 浅色活力使用压深提纯前景，确保浅底下的图形与文字对比度。
        switch kind {
        case .cpu: return Color(hex: 0xD95B08)
        case .gpu: return Color(hex: 0x8B3DFF)
        case .memory: return Color(hex: 0x0B7AD1)
        case .storage: return Color(hex: 0x9C6B00)
        case .network: return Color(hex: 0x008280)
        case .battery: return Color(hex: 0x26AD59)
        case .fan: return Color(hex: 0x5254E8)
        case .bluetooth: return Color(hex: 0x0072E3)
        }
    }

    /// 浅色活力底色解耦：暖色向清透蜜柑/琥珀偏移，避开肉粉与泥黄。
    private func vibrantLightSurfaceTint(for kind: MonitorKind) -> Color {
        switch kind {
        case .cpu: Color(hex: 0xF58220)
        case .storage: Color(hex: 0xC88A14)
        default: vibrantModuleTint(for: kind)
        }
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

/// 活力行玻璃的垂直衰减填充:停靠点按实际行高换算,收起的行整卡落在
/// plateau 满浓度段;展开时底部衰减到近中性。GeometryReader 随行高补间
/// 逐帧重算,展开动画期间渐变同步滑动,不产生跳变。
private struct RowGlassFadeFill: View {
    var tint: Color
    var fullOpacity: Double
    var faintOpacity: Double = MonitorConstants.rowTintFaintOpacity
    var fadeEnd: Double = MonitorConstants.rowTintFadeEnd

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            LinearGradient(
                stops: [
                    .init(color: tint.opacity(fullOpacity), location: 0),
                    .init(color: tint.opacity(fullOpacity),
                          location: min(MonitorConstants.rowTintPlateau / height, 1)),
                    .init(color: tint.opacity(faintOpacity),
                          location: min(fadeEnd / height, 1))
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}
