import SpriteKit

/// A galvanised metal can with a hinged lid.
@MainActor
final class TrashCan: Prop {
    private static let height: CGFloat = 128
    private static let topHalf: CGFloat = 62
    private static let bottomHalf: CGFloat = 49
    private static let rim: CGFloat = 14
    private static let canvas = CGRect(x: -90, y: -20, width: 180, height: 180)

    private let body = SKNode()
    private let lid: SKSpriteNode
    private let shadow = Textures.groundShadow(width: 190)
    private var openAngle: CGFloat = 0

    override var mouth: CGPoint { CGPoint(x: 0, y: Self.height + 6) }
    override var readyDelay: TimeInterval { 0.34 }
    override var lingerTime: TimeInterval { 0.12 }

    override init() {
        lid = Self.drawLid()
        super.init()
        let back = Self.drawInside()
        let front = Self.drawFront()
        back.zPosition = 1
        lid.zPosition = 1.5
        front.zPosition = 3
        body.addChild(back)
        body.addChild(front)
        body.addChild(lid)
        addChild(shadow)
        addChild(body)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func appear(throwDirection: CGFloat) {
        // The hinge is on the far side, so the open lid backs the throw.
        lid.position = CGPoint(x: throwDirection * Self.topHalf, y: Self.height)
        lid.xScale = throwDirection
        openAngle = -throwDirection * 1.95
        body.setScale(0.01)
        shadow.alpha = 0
        shadow.run(.fadeAlpha(to: 0.45, duration: 0.2))
        body.run(.popIn(duration: 0.28))
        lid.zPosition = 4
        lid.run(.sequence([
            .wait(forDuration: 0.16),
            .run { [lid] in lid.zPosition = 1.5 },
            .rotate(toAngle: openAngle * 1.1, duration: 0.15).eased(.easeOut),
            .rotate(toAngle: openAngle, duration: 0.1).eased(.easeInEaseOut),
        ]))
    }

    override func swallow(_ icon: SKSpriteNode) {
        icon.move(toParent: body)
        icon.zPosition = 2
        icon.run(.sequence([
            .group([
                .move(to: CGPoint(x: 0, y: 48), duration: 0.13),
                .scale(to: 0.55, duration: 0.13),
            ]),
            .removeFromParent(),
        ]))
        body.run(.sequence([
            .wait(forDuration: 0.1),
            .run { [weak self] in
                self?.cue(.thunk)
                self?.kickUpScraps()
            },
            .group([.scaleX(to: 1.07, duration: 0.05), .scaleY(to: 0.9, duration: 0.05)]),
            .group([.scaleX(to: 0.97, duration: 0.08), .scaleY(to: 1.05, duration: 0.08)]),
            .scale(to: 1, duration: 0.08),
        ]))
    }

    override func leave(done: @escaping () -> Void) {
        lid.run(.sequence([
            .rotate(toAngle: 0, duration: 0.15).eased(.easeIn),
            .run { [weak self] in
                guard let self else { return }
                lid.zPosition = 4
                cue(.clang)
                puffDust()
                rattle()
            },
            .rotate(toAngle: openAngle * 0.07, duration: 0.07).eased(.easeOut),
            .rotate(toAngle: 0, duration: 0.07).eased(.easeIn),
        ]))
        run(.sequence([
            .wait(forDuration: 0.75),
            .run { [shadow, body] in
                shadow.run(.fadeOut(withDuration: 0.2))
                body.run(.sequence([
                    .scale(to: 1.08, duration: 0.08).eased(.easeOut),
                    .group([.scale(to: 0.01, duration: 0.17).eased(.easeIn), .fadeOut(withDuration: 0.17)]),
                ]))
            },
            .wait(forDuration: 0.28),
            .run(done),
        ]))
    }

    private func rattle() {
        body.run(.sequence([
            .group([.scaleX(to: 1.05, duration: 0.04), .scaleY(to: 0.94, duration: 0.04)]),
            .scale(to: 1, duration: 0.08),
        ]))
        let swings: [CGFloat] = [0.05, -0.04, 0.025, -0.012, 0]
        body.run(.sequence(swings.map { .rotate(toAngle: $0, duration: 0.06).eased(.easeInEaseOut) }))
    }

    /// Little bits of paper thrown out by the landing.
    private func kickUpScraps() {
        for _ in 0..<9 {
            let scrap = SKSpriteNode(color: NSColor(white: .random(in: 0.82...1), alpha: 1),
                                     size: CGSize(width: .random(in: 5...10), height: .random(in: 4...8)))
            scrap.position = CGPoint(x: .random(in: -30...30), y: Self.height)
            scrap.zPosition = 2
            body.addChild(scrap)
            let start = scrap.position
            let vx = CGFloat.random(in: -130...130), vy = CGFloat.random(in: 200...390)
            let life = TimeInterval.random(in: 0.5...0.75)
            scrap.run(.sequence([
                .group([
                    .customAction(withDuration: life) { node, t in
                        node.position = CGPoint(x: start.x + vx * t, y: start.y + vy * t - 520 * t * t)
                    },
                    .rotate(byAngle: .random(in: -9...9), duration: life),
                    .sequence([.wait(forDuration: life * 0.6), .fadeOut(withDuration: life * 0.4)]),
                ]),
                .removeFromParent(),
            ]))
        }
    }

    private func puffDust() {
        for i in 0..<12 {
            let side: CGFloat = i.isMultiple(of: 2) ? 1 : -1
            let puff = SKSpriteNode(texture: Textures.softDot, size: CGSize(width: 26, height: 26))
            puff.color = NSColor(white: 0.72, alpha: 1)
            puff.colorBlendFactor = 1
            puff.alpha = 0.55
            puff.position = CGPoint(x: side * Self.topHalf * .random(in: 0.5...0.95), y: Self.height + .random(in: -4...6))
            puff.zPosition = 5
            body.addChild(puff)
            let life = TimeInterval.random(in: 0.3...0.5)
            puff.run(.sequence([
                .group([
                    .moveBy(x: side * .random(in: 18...62), y: .random(in: 2...30), duration: life).eased(.easeOut),
                    .scale(to: .random(in: 1.2...2), duration: life),
                    .fadeOut(withDuration: life),
                ]),
                .removeFromParent(),
            ]))
        }
    }

    // MARK: Art

    static func appIcon() -> CGImage {
        drawnImage(CGRect(x: 0, y: 0, width: 1024, height: 1024), scale: 1) { ctx in
            let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
            ctx.fill(tile, with: [(0, rgb(0xE4481F)), (0.55, rgb(0xFB8A2E)), (1, rgb(0xFFC65C))],
                     from: CGPoint(x: 512, y: 100), to: CGPoint(x: 512, y: 924))
            let scale: CGFloat = 3.5
            let place = CGRect(x: 512 + canvas.minX * scale, y: 190 + canvas.minY * scale, width: canvas.width * scale, height: canvas.height * scale)
            ctx.draw(drawInside().texture!.cgImage(), in: place)
            ctx.saveGState()
            ctx.translateBy(x: 530, y: 690)
            ctx.rotate(by: 0.22)
            let page = CGPath(roundedRect: CGRect(x: -120, y: -170, width: 240, height: 320), cornerWidth: 22, cornerHeight: 22, transform: nil)
            ctx.fill(page, with: [(0, rgb(0xD5DBE2)), (1, rgb(0xFFFFFF))], from: CGPoint(x: 0, y: -170), to: CGPoint(x: 0, y: 150))
            ctx.setFillColor(rgb(0xA9B4C0))
            for (i, width) in [150, 150, 95].enumerated() {
                ctx.fill([CGRect(x: -75, y: 80 - i * 48, width: width, height: 18)])
            }
            ctx.restoreGState()
            ctx.draw(drawFront().texture!.cgImage(), in: place)
        }
    }

    private static let steel: [(CGFloat, CGColor)] = [
        (0, rgb(0x6D7680)), (0.14, rgb(0xA9B2BB)), (0.3, rgb(0xE9EEF2)), (0.46, rgb(0xB7C0C8)),
        (0.72, rgb(0x8A949E)), (0.9, rgb(0x69727C)), (1, rgb(0x818B95)),
    ]

    private static var mouthRect: CGRect {
        CGRect(x: -topHalf, y: height - rim, width: topHalf * 2, height: rim * 2)
    }

    private static func drawInside() -> SKSpriteNode {
        drawnSprite(canvas) { ctx in
            let mouth = CGPath(ellipseIn: mouthRect, transform: nil)
            ctx.fill(mouth, with: [(0, rgb(0x15181C)), (1, rgb(0x4A525B))],
                     from: CGPoint(x: 0, y: height - rim), to: CGPoint(x: 0, y: height + rim))
            ctx.addPath(mouth)
            ctx.setStrokeColor(rgb(0xC9D1D8))
            ctx.setLineWidth(4)
            ctx.strokePath()
        }
    }

    /// Half width of the can at `y`.
    private static func half(at y: CGFloat) -> CGFloat {
        bottomHalf + (topHalf - bottomHalf) * y / height
    }

    /// The near half of an ellipse around the can at `y`, left to right.
    private static func hoop(at y: CGFloat) -> CGPath {
        let path = CGMutablePath(), h = half(at: y)
        path.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 0, clockwise: false,
                    transform: CGAffineTransform(a: h, b: 0, c: 0, d: rim * h / topHalf, tx: 0, ty: y))
        return path
    }

    private static func drawFront() -> SKSpriteNode {
        drawnSprite(canvas) { ctx in
            // Handles, behind the body.
            ctx.setLineCap(.round)
            for side: CGFloat in [-1, 1] {
                let handle = CGMutablePath()
                handle.move(to: CGPoint(x: side * (half(at: 100) - 2), y: 100))
                handle.addCurve(to: CGPoint(x: side * (half(at: 72) - 2), y: 72),
                                control1: CGPoint(x: side * (half(at: 100) + 19), y: 102),
                                control2: CGPoint(x: side * (half(at: 72) + 19), y: 72))
                ctx.addPath(handle)
                ctx.setStrokeColor(rgb(0x4B545D))
                ctx.setLineWidth(7)
                ctx.strokePath()
                ctx.addPath(handle)
                ctx.setStrokeColor(rgb(0xAEB7BF))
                ctx.setLineWidth(3.5)
                ctx.strokePath()
            }

            let shell = CGMutablePath()
            shell.addPath(hoop(at: height))
            shell.addLine(to: CGPoint(x: bottomHalf, y: 0))
            shell.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: true,
                         transform: CGAffineTransform(a: bottomHalf, b: 0, c: 0, d: rim * bottomHalf / topHalf, tx: 0, ty: 0))
            shell.closeSubpath()
            ctx.fill(shell, with: steel, from: CGPoint(x: -topHalf, y: 0), to: CGPoint(x: topHalf, y: 0))

            ctx.saveGState()
            ctx.addPath(shell)
            ctx.clip()
            // Pressed ribs, closer together near the edges as the can curves away.
            for i in -4...4 {
                let angle = CGFloat(i) / 4.6 * .pi / 2
                let topX = sin(angle) * topHalf, bottomX = sin(angle) * bottomHalf
                let drop = cos(angle) * rim
                let from = CGPoint(x: topX * 0.985, y: height - 24 - drop), to = CGPoint(x: bottomX * 1.02, y: 17 - drop)
                let width = 6.5 * cos(angle) + 1
                for (dx, color, w) in [(0, rgb(0x3E464E, 0.5), width), (width * 0.32, rgb(0xFFFFFF, 0.4), width * 0.35)] as [(CGFloat, CGColor, CGFloat)] {
                    ctx.move(to: CGPoint(x: from.x + dx, y: from.y))
                    ctx.addLine(to: CGPoint(x: to.x + dx, y: to.y))
                    ctx.setStrokeColor(color)
                    ctx.setLineWidth(w)
                    ctx.strokePath()
                }
            }
            // Darker toward the ground.
            ctx.drawLinearGradient(gradient([(0, rgb(0x1B2026, 0.42)), (1, rgb(0x1B2026, 0))]),
                                   start: CGPoint(x: 0, y: -14), end: CGPoint(x: 0, y: 70), options: [])
            for y: CGFloat in [height - 17, 9] {
                ctx.addPath(hoop(at: y))
                ctx.setStrokeColor(rgb(0x434C55, 0.75))
                ctx.setLineWidth(5)
                ctx.strokePath()
                ctx.addPath(hoop(at: y + 1.5))
                ctx.setStrokeColor(rgb(0xF4F7F9, 0.6))
                ctx.setLineWidth(1.6)
                ctx.strokePath()
            }
            ctx.restoreGState()

            // Rolled rim.
            ctx.addPath(hoop(at: height))
            ctx.setStrokeColor(rgb(0x5C656E))
            ctx.setLineWidth(7)
            ctx.strokePath()
            ctx.addPath(hoop(at: height + 0.8))
            ctx.setStrokeColor(rgb(0xE6EBEF))
            ctx.setLineWidth(3.6)
            ctx.strokePath()
        }
    }

    /// Drawn with the hinge at the origin and the lid reaching left.
    private static func drawLid() -> SKSpriteNode {
        let w = topHalf + 5, ry = rim + 2
        return drawnSprite(CGRect(x: -2 * w - 6, y: -26, width: 2 * w + 20, height: 80)) { ctx in
            let cx = -topHalf
            let grip = CGMutablePath()
            grip.move(to: CGPoint(x: cx - 17, y: 27))
            grip.addCurve(to: CGPoint(x: cx + 17, y: 27), control1: CGPoint(x: cx - 15, y: 47), control2: CGPoint(x: cx + 15, y: 47))
            ctx.setLineCap(.round)
            ctx.addPath(grip)
            ctx.setStrokeColor(rgb(0x4B545D))
            ctx.setLineWidth(8)
            ctx.strokePath()
            ctx.addPath(grip)
            ctx.setStrokeColor(rgb(0xBCC5CD))
            ctx.setLineWidth(4)
            ctx.strokePath()

            let dome = CGMutablePath()
            dome.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 0, clockwise: false,
                        transform: CGAffineTransform(a: w, b: 0, c: 0, d: ry, tx: cx, ty: 0))
            dome.addCurve(to: CGPoint(x: cx - w, y: 0), control1: CGPoint(x: cx + w * 0.72, y: 42),
                          control2: CGPoint(x: cx - w * 0.72, y: 42))
            dome.closeSubpath()
            ctx.fill(dome, with: steel, from: CGPoint(x: cx - w, y: 0), to: CGPoint(x: cx + w, y: 0))
            ctx.fill(dome, with: [(0, rgb(0x1B2026, 0.35)), (0.5, rgb(0x1B2026, 0)), (1, rgb(0xFFFFFF, 0.3))],
                     from: CGPoint(x: 0, y: -ry), to: CGPoint(x: 0, y: 32))

            for (dy, color, width) in [(0, rgb(0x59626B), 6), (1, rgb(0xEDF1F4), 2.6)] as [(CGFloat, CGColor, CGFloat)] {
                ctx.addArc(center: .zero, radius: 0, startAngle: 0, endAngle: 0, clockwise: false)
                ctx.beginPath()
                let edge = CGMutablePath()
                edge.addArc(center: .zero, radius: 1, startAngle: .pi, endAngle: 0, clockwise: false,
                            transform: CGAffineTransform(a: w, b: 0, c: 0, d: ry, tx: cx, ty: dy))
                ctx.addPath(edge)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width)
                ctx.strokePath()
            }
        }
    }
}
