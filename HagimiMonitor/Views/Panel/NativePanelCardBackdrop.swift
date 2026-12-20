import AppKit
import SwiftUI

/// 卡片是单层中性透明色，颜色来自下方的整窗渐变。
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

    private var scheme: ColorScheme?

    func update(palette: MonitorPalette) {
        guard scheme != palette.colorScheme else { return }
        scheme = palette.colorScheme
        layer?.backgroundColor = NSColor(palette.cardFill).cgColor
    }
}
