import AppKit
import SpriteKit

/// Draws art into a texture. `rect` is in the prop's own coordinates, so pieces
/// drawn separately line up when their sprites share a position.
@MainActor
func drawnSprite(_ rect: CGRect, scale: CGFloat = 3, _ draw: (CGContext) -> Void) -> SKSpriteNode {
    let sprite = SKSpriteNode(texture: SKTexture(cgImage: drawnImage(rect, scale: scale, draw)), size: rect.size)
    sprite.anchorPoint = CGPoint(x: -rect.minX / rect.width, y: -rect.minY / rect.height)
    return sprite
}

func drawnImage(_ rect: CGRect, scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(
        data: nil, width: Int(rect.width * scale), height: Int(rect.height * scale),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -rect.minX, y: -rect.minY)
    draw(ctx)
    return ctx.makeImage()!
}

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray,
               locations: stops.map(\.0))!
}

extension CGContext {
    func fill(_ path: CGPath, with stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint) {
        saveGState()
        addPath(path)
        clip()
        drawLinearGradient(gradient(stops), start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }
}

@MainActor
enum Textures {
    /// Soft white dot, tinted by whoever uses it.
    static let softDot = SKTexture(cgImage: drawnImage(CGRect(x: 0, y: 0, width: 64, height: 64), scale: 1) { ctx in
        let c = CGPoint(x: 32, y: 32)
        ctx.drawRadialGradient(gradient([(0, rgb(0xFFFFFF)), (0.35, rgb(0xFFFFFF, 0.55)), (1, rgb(0xFFFFFF, 0))]),
                               startCenter: c, startRadius: 0, endCenter: c, endRadius: 32, options: [])
    })

    static func groundShadow(width: CGFloat) -> SKSpriteNode {
        let shadow = SKSpriteNode(texture: softDot, size: CGSize(width: width, height: width * 0.2))
        shadow.color = .black
        shadow.colorBlendFactor = 1
        shadow.alpha = 0.45
        return shadow
    }
}

extension SKAction {
    func eased(_ mode: SKActionTimingMode) -> SKAction {
        timingMode = mode
        return self
    }

    /// Scales up past the target and settles, for things popping into view.
    static func popIn(to scale: CGFloat = 1, duration: TimeInterval = 0.3) -> SKAction {
        .sequence([
            .scale(to: scale * 1.12, duration: duration * 0.6).eased(.easeOut),
            .scale(to: scale, duration: duration * 0.4).eased(.easeInEaseOut),
        ])
    }
}
