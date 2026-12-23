import AppKit
import SwiftUI

/// 渐变主题只需中性透明底，经典主题按需挂载窗口内材质。
final class NativePanelCardBackdropView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = MonitorConstants.rowCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityElement(false)
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var palette: MonitorPalette?
    private var kind: MonitorKind?
    private var glass: ClassicPanelCardBackdrop?

    func update(kind: MonitorKind? = nil, palette: MonitorPalette) {
        guard self.palette != palette || self.kind != kind else { return }
        self.palette = palette
        self.kind = kind
        layer?.cornerRadius = palette.style.rowRadius
        if palette.style.usesMaterialCard {
            layer?.backgroundColor = nil
            let view = glass ?? ClassicPanelCardBackdrop(frame: bounds)
            if glass == nil {
                view.autoresizingMask = [.width, .height]
                addSubview(view)
                glass = view
            }
            view.update(kind: kind, palette: palette)
        } else {
            glass?.removeFromSuperview()
            glass = nil
            layer?.backgroundColor = NSColor(palette.cardFill).cgColor
        }
    }
}

/// 静态行材质直接由 AppKit 承载，避免为每张卡片保留另一棵 SwiftUI 视图树。
/// 层次与内容侧一致：窗口内材质、主题填充、可选叠染/左缘微晕、白色提亮、0.5pt 细描边或渐变切边；轮廓仍由外层共享轨迹裁剪。
private final class ClassicPanelCardBackdrop: NSVisualEffectView {
    private let tint = CAGradientLayer()
    private let overlayTint = CALayer()
    private let horizontalTint = CAGradientLayer()
    private let brighten = CALayer()
    private let borderLayer = CAShapeLayer()
    private let borderGradient = CAGradientLayer()
    private let borderGradientMask = CAShapeLayer()
    private var fadeEnd: CGFloat = CGFloat(MonitorConstants.rowTintFadeEnd)
    private var currentCornerRadius: CGFloat = CGFloat(MonitorConstants.classicCornerRadius)
    private var isUniformFill = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .menu
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = currentCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        tint.startPoint = CGPoint(x: 0.5, y: 0)
        tint.endPoint = CGPoint(x: 0.5, y: 1)
        horizontalTint.startPoint = CGPoint(x: 0, y: 0.5)
        horizontalTint.endPoint = CGPoint(x: 1, y: 0.5)
        horizontalTint.isHidden = true
        borderGradient.startPoint = CGPoint(x: 0, y: 0)
        borderGradient.endPoint = CGPoint(x: 1, y: 1)
        borderGradientMask.fillColor = NSColor.clear.cgColor
        borderGradientMask.strokeColor = NSColor.white.cgColor
        borderGradientMask.lineWidth = 0.5
        borderGradient.mask = borderGradientMask
        borderGradient.isHidden = true
        layer?.addSublayer(tint)
        layer?.addSublayer(overlayTint)
        layer?.addSublayer(horizontalTint)
        layer?.addSublayer(brighten)
        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.lineWidth = 0.5
        layer?.addSublayer(borderLayer)
        layer?.addSublayer(borderGradient)
        setAccessibilityElement(false)
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncContentsScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncContentsScale()
    }

    private func syncContentsScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        borderLayer.contentsScale = scale
        borderGradient.contentsScale = scale
        borderGradientMask.contentsScale = scale
    }

    func update(kind: MonitorKind?, palette: MonitorPalette) {
        appearance = NSAppearance(named: palette.colorScheme == .dark ? .darkAqua : .aqua)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncContentsScale()
        currentCornerRadius = palette.style.rowRadius
        layer?.cornerRadius = currentCornerRadius
        let spec = palette.rowGlassSpec(for: kind)
        isUniformFill = spec.isUniform
        fadeEnd = CGFloat(spec.fadeEnd)
        if spec.isUniform {
            let color = NSColor(spec.color).cgColor
            tint.colors = [color, color]
        } else {
            let full = NSColor(spec.color.opacity(spec.fullOpacity)).cgColor
            let faint = NSColor(spec.color.opacity(spec.faintOpacity)).cgColor
            tint.colors = [full, full, faint]
        }
        overlayTint.backgroundColor = spec.tintOverlay.map { NSColor($0).cgColor }
        if let stops = spec.horizontalTintStops {
            horizontalTint.isHidden = false
            horizontalTint.colors = stops.map { NSColor($0.color).cgColor }
            horizontalTint.locations = stops.map { NSNumber(value: Double($0.location)) }
        } else {
            horizontalTint.isHidden = true
            horizontalTint.colors = nil
            horizontalTint.locations = nil
        }
        brighten.backgroundColor = NSColor.white.withAlphaComponent(palette.cardBrightenOpacity).cgColor
        if let borderColors = palette.cardBorderGradientColors(for: kind) {
            borderLayer.isHidden = true
            borderGradient.isHidden = false
            borderGradient.colors = borderColors.map { NSColor($0).cgColor }
        } else {
            borderGradient.isHidden = true
            borderLayer.isHidden = false
            borderLayer.strokeColor = NSColor(palette.cardBorderColor).cgColor
        }
        updateLayerFrames()
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateLayerFrames()
        CATransaction.commit()
    }

    private func updateLayerFrames() {
        tint.frame = bounds
        overlayTint.frame = bounds
        horizontalTint.frame = bounds
        brighten.frame = bounds
        borderLayer.frame = bounds
        borderGradient.frame = bounds
        borderGradientMask.frame = bounds
        if bounds.width > 0.5 && bounds.height > 0.5 {
            let insetRect = bounds.insetBy(dx: 0.25, dy: 0.25)
            let radius = min(max(0, currentCornerRadius - 0.25), min(insetRect.width, insetRect.height) / 2)
            let path = Path(roundedRect: insetRect, cornerRadius: radius, style: .continuous).cgPath
            borderLayer.path = path
            borderGradientMask.path = path
        } else {
            borderLayer.path = nil
            borderGradientMask.path = nil
        }
        let height = max(1, bounds.height)
        tint.locations = isUniformFill
            ? [0, 1]
            : [0, NSNumber(value: Double(min(MonitorConstants.rowTintPlateau / height, 1))),
               NSNumber(value: Double(min(fadeEnd / height, 1)))]
    }
}
