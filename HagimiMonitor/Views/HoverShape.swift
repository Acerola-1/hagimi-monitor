import SwiftUI

/// 悬停高亮按控件尺寸分档，与窗口、行卡和数据图形的圆角独立。
enum HoverShape {
    static let compactRadius: CGFloat = 4
    static let controlRadius: CGFloat = 6
    static let cardRadius: CGFloat = 8

    static var compact: RoundedRectangle { RoundedRectangle(cornerRadius: compactRadius, style: .continuous) }
    static var control: RoundedRectangle { RoundedRectangle(cornerRadius: controlRadius, style: .continuous) }
    static var card: RoundedRectangle { RoundedRectangle(cornerRadius: cardRadius, style: .continuous) }
}
