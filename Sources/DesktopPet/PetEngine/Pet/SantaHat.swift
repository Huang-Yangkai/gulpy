import AppKit
import SpriteKit

/// The days it dresses up for.
enum Holiday {
    static func isChristmas(_ date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.dateComponents([.month, .day], from: date)
        return day.month == 12 && (18...26).contains(day.day ?? 0)
    }
}

/// A Santa hat, drawn from plain round shapes.
enum SantaHat {
    /// Where the middle of the brim is in the picture, as shares of its width and height.
    static let anchor = CGPoint(x: 0.44, y: 0.17)
    /// Width of the picture, in body heights.
    static let width: CGFloat = 0.62
    /// How far it rises over the head, in body heights.
    static let height: CGFloat = 0.37

    @MainActor static let texture: SKTexture = {
        let side = 256
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(in: context)
        let texture = SKTexture(cgImage: context.makeImage()!)
        texture.usesMipmaps = true
        return texture
    }()

    /// In a square of 256.
    static func draw(in context: CGContext) {
        func colour(_ hex: String) -> CGColor { NSColor(hex: hex)!.cgColor }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // The cap: up from the brim, over the top, and down to the side where the pompom hangs.
        let cap = CGMutablePath()
        cap.move(to: CGPoint(x: 36, y: 46))
        cap.addCurve(to: CGPoint(x: 134, y: 206), control1: CGPoint(x: 44, y: 120), control2: CGPoint(x: 80, y: 204))
        cap.addCurve(to: CGPoint(x: 226, y: 118), control1: CGPoint(x: 186, y: 208), control2: CGPoint(x: 220, y: 172))
        cap.addCurve(to: CGPoint(x: 176, y: 136), control1: CGPoint(x: 212, y: 126), control2: CGPoint(x: 194, y: 138))
        cap.addCurve(to: CGPoint(x: 188, y: 46), control1: CGPoint(x: 182, y: 110), control2: CGPoint(x: 188, y: 80))
        cap.closeSubpath()
        context.saveGState()
        context.addPath(cap)
        context.clip()
        let red = CGGradient(colorsSpace: space, colors: [colour("#FF6B6B"), colour("#E23B4A"), colour("#BC2438")] as CFArray, locations: [0, 0.5, 1])!
        context.drawLinearGradient(red, start: CGPoint(x: 70, y: 200), end: CGPoint(x: 200, y: 50), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // Light on the left shoulder, as on the body.
        let light = CGGradient(colorsSpace: space, colors: [CGColor(gray: 1, alpha: 0.5), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
        context.translateBy(x: 88, y: 146)
        context.rotate(by: 1.05)
        context.scaleBy(x: 1, y: 0.36)
        context.drawRadialGradient(light, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 46, options: [])
        context.restoreGState()

        func fluff(_ path: CGPath, _ box: CGRect) {
            context.saveGState()
            context.addPath(path)
            context.clip()
            let white = CGGradient(colorsSpace: space, colors: [colour("#FFFFFF"), colour("#F4F7FB"), colour("#CBD6E4")] as CFArray, locations: [0, 0.55, 1])!
            context.drawLinearGradient(white, start: CGPoint(x: box.minX + box.width * 0.4, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
        let ball = CGRect(x: 198, y: 78, width: 52, height: 52)
        fluff(CGPath(ellipseIn: ball, transform: nil), ball)
        let brim = CGRect(x: 16, y: 20, width: 194, height: 50)
        fluff(CGPath(roundedRect: brim, cornerWidth: 25, cornerHeight: 25, transform: nil), brim)
    }
}
