import SwiftUI

/// 按当前外观懒生成低分辨率渐变网格并缓存单份，交由图层线性插值放大。
@MainActor enum PanelWash {
    private static var cached: (dark: Bool, image: CGImage?)?
    static var night: CGImage? { cachedImage(dark: true) }
    static var day: CGImage? { cachedImage(dark: false) }

    private static func cachedImage(dark: Bool) -> CGImage? {
        if let cached, cached.dark == dark {
            return cached.image
        }
        let generated = image(dark: dark)
        cached = (dark: dark, image: generated)
        return generated
    }

    static func image(dark: Bool) -> CGImage? {
        let grid = dark ? [
            0x2A2739,0x2E2642,0x32244B,0x32264B,0x2D273F,
            0x2F2541,0x312347,0x30244C,0x30274A,0x2C2740,
            0x322347,0x33224C,0x2E274B,0x2A284A,0x292844,
            0x322346,0x30274B,0x302751,0x2E2855,0x302753,
            0x342446,0x30254A,0x322652,0x302758,0x322855,
            0x312441,0x322646,0x302749,0x2E284B,0x2C2749
        ] : [
            0xEDE4E9,0xEFDFE6,0xF5DBE0,0xF6DCE1,0xF2E2E4,
            0xE9DCEE,0xECD9EA,0xF2D8E4,0xF2DBE3,0xF0E0E8,
            0xE2D0F4,0xE0CEF6,0xEBD5F2,0xEBD7F2,0xEBDAEE,
            0xDBD5F6,0xDBCEF9,0xE4CEF8,0xEACDF3,0xECCFED,
            0xD6D6F6,0xD9CFF9,0xE5CEF7,0xEBCBF2,0xEECEE7,
            0xD8DAF4,0xD5D6F6,0xDED4F5,0xE6D4F2,0xEAD6ED
        ]
        let w = 40, h = 50
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let v = Double(y) * 5 / Double(h)
            let j = Int(v), ty = v - Double(j)
            for x in 0..<w {
                let u = Double(x) * 4 / Double(w)
                let i = Int(u), tx = u - Double(i)
                for channel in 0...2 {
                    func sample(_ a: Int, _ b: Int) -> Double {
                        Double((grid[b*5+a] >> ((2-channel)*8)) & 255)
                    }
                    let top = sample(i,j) * (1-tx) + sample(i+1,j) * tx
                    let bottom = sample(i,j+1) * (1-tx) + sample(i+1,j+1) * tx
                    rgba[(y*w+x)*4+channel] = UInt8((top*(1-ty)+bottom*ty).rounded())
                }
            }
        }
        guard let source = CGDataProvider(data: Data(rgba) as CFData),
              let rgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w*4, space: rgb,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
