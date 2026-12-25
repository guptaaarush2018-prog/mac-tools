import SpriteKit

/// A ring of stones, a stack of logs and a fire that flares when fed.
@MainActor
final class Bonfire: Prop {
    private static let burnTime: TimeInterval = 1.05

    private let pit = SKNode()
    private let backFlame = Bonfire.flame(CGSize(width: 250, height: 330), seed: 1.7)
    private let frontFlame = Bonfire.flame(CGSize(width: 190, height: 105), seed: 8.2)
    private let glow = SKSpriteNode(texture: Textures.softDot, size: CGSize(width: 440, height: 400))
    private let shadow = Textures.groundShadow(width: 250)
    private let embers = Bonfire.makeEmbers()
    private let smoke = Bonfire.makeSmoke()
    private var power: CGFloat = 0

    override var mouth: CGPoint { CGPoint(x: 0, y: 104) }
    override var readyDelay: TimeInterval { 0.42 }
    override var lingerTime: TimeInterval { 0.8 }

    override init() {
        super.init()
        glow.color = NSColor(srgbRed: 1, green: 0.5, blue: 0.12, alpha: 1)
        glow.colorBlendFactor = 1
        glow.alpha = 0
        glow.position = CGPoint(x: 0, y: 95)
        glow.zPosition = 0.2
        smoke.position = CGPoint(x: 0, y: 130)
        smoke.zPosition = 0.6
        backFlame.position = CGPoint(x: 0, y: 14)
        backFlame.zPosition = 1
        let logs = Self.drawLogs()
        logs.zPosition = 1.5
        frontFlame.position = CGPoint(x: 0, y: 8)
        frontFlame.zPosition = 3
        let stones = Self.drawStones()
        stones.zPosition = 3.5
        embers.position = CGPoint(x: 0, y: 50)
        embers.zPosition = 4
        for node in [logs, stones] { pit.addChild(node) }
        for node in [shadow, glow, smoke, backFlame, pit, frontFlame, embers] { addChild(node) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func appear(throwDirection: CGFloat) {
        run(.repeatForever(.customAction(withDuration: 60) { [backFlame, frontFlame] _, elapsed in
            for flame in [backFlame, frontFlame] { flame.set("a_time", elapsed) }
        }))
        shadow.alpha = 0
        shadow.run(.fadeAlpha(to: 0.45, duration: 0.2))
        pit.setScale(0.01)
        pit.run(.popIn(duration: 0.26))
        run(.sequence([
            .wait(forDuration: 0.12),
            .run { [weak self] in
                self?.cue(.ignite)
                self?.embers.particleBirthRate = 45
            },
            burnTo(1.15, duration: 0.24),
            burnTo(0.95, duration: 0.2),
        ]), withKey: "power")
        glow.run(.repeatForever(.sequence([
            .scale(to: 1.05, duration: 0.09), .scale(to: 0.97, duration: 0.12),
            .scale(to: 1.02, duration: 0.07), .scale(to: 0.95, duration: 0.1),
        ])))
    }

    override func swallow(_ icon: SKSpriteNode) {
        icon.move(toParent: self)
        icon.zPosition = 2
        icon.shader = Shaders.burn
        icon.set("a_burn", 0)
        icon.set("a_seed", .random(in: 0...20))
        let time = Self.burnTime
        icon.run(.sequence([
            .group([
                .moveBy(x: .random(in: -10...10), y: 12, duration: 0.2).eased(.easeOut),
                .scale(to: 0.95, duration: 0.2),
                .rotate(byAngle: .random(in: -0.35...0.35), duration: time),
                .customAction(withDuration: time) { node, elapsed in
                    (node as? SKSpriteNode)?.set("a_burn", elapsed / time)
                },
            ]),
            .removeFromParent(),
        ]))
        cue(.burn)
        run(.sequence([burnTo(1.2, duration: 0.14), burnTo(1.1, duration: 0.3), burnTo(0.95, duration: 0.4)]), withKey: "power")
        embers.run(.sequence([
            .run { [embers] in embers.particleBirthRate = 260 },
            .wait(forDuration: 0.16),
            .run { [embers] in embers.particleBirthRate = 45 },
        ]), withKey: "burst")
        smoke.particleBirthRate = 16
    }

    override func leave(done: @escaping () -> Void) {
        embers.removeAction(forKey: "burst")
        embers.particleBirthRate = 0
        smoke.particleBirthRate = 26
        run(burnTo(0, duration: 0.5), withKey: "power")
        run(.sequence([
            .wait(forDuration: 0.42),
            .run { [shadow, pit, smoke] in
                smoke.particleBirthRate = 0
                shadow.run(.fadeOut(withDuration: 0.3))
                pit.run(.group([.scale(to: 0.8, duration: 0.32).eased(.easeIn), .fadeOut(withDuration: 0.32)]))
            },
            .wait(forDuration: 0.95),
            .run(done),
        ]))
    }

    private func burnTo(_ target: CGFloat, duration: TimeInterval) -> SKAction {
        var from: CGFloat?
        return .customAction(withDuration: duration) { [weak self] _, elapsed in
            guard let self else { return }
            let start = from ?? power
            from = start
            setPower(start + (target - start) * min(elapsed / duration, 1))
        }
    }

    private func setPower(_ value: CGFloat) {
        power = value
        backFlame.set("a_power", value)
        frontFlame.set("a_power", value * 0.9)
        glow.alpha = value * 0.3
    }

    // MARK: Pieces

    private static func flame(_ size: CGSize, seed: CGFloat) -> SKSpriteNode {
        let flame = SKSpriteNode(texture: Textures.softDot, size: size)
        flame.anchorPoint = CGPoint(x: 0.5, y: 0)
        flame.shader = Shaders.fire
        flame.set("a_seed", seed)
        flame.set("a_power", 0)
        return flame
    }

    private static func makeEmbers() -> SKEmitterNode {
        let e = SKEmitterNode()
        e.particleTexture = Textures.softDot
        e.particleBirthRate = 0
        e.particleLifetime = 1
        e.particleLifetimeRange = 0.7
        e.particlePositionRange = CGVector(dx: 84, dy: 30)
        e.emissionAngle = .pi / 2
        e.emissionAngleRange = 0.9
        e.particleSpeed = 230
        e.particleSpeedRange = 130
        e.yAcceleration = 40
        e.particleScale = 0.2
        e.particleScaleRange = 0.12
        e.particleScaleSpeed = -0.07
        e.particleColorBlendFactor = 1
        e.particleColorSequence = SKKeyframeSequence(
            keyframeValues: [NSColor(srgbRed: 1, green: 0.85, blue: 0.4, alpha: 1), NSColor(srgbRed: 1, green: 0.48, blue: 0.08, alpha: 1),
                             NSColor(srgbRed: 0.75, green: 0.15, blue: 0.03, alpha: 0)],
            times: [0, 0.4, 1])
        return e
    }

    private static func makeSmoke() -> SKEmitterNode {
        let e = SKEmitterNode()
        e.particleTexture = Textures.softDot
        e.particleBirthRate = 0
        e.particleLifetime = 1
        e.particleLifetimeRange = 0.4
        e.particlePositionRange = CGVector(dx: 50, dy: 20)
        e.emissionAngle = .pi / 2
        e.emissionAngleRange = 0.5
        e.particleSpeed = 110
        e.particleSpeedRange = 40
        e.xAcceleration = 25
        e.particleScale = 0.8
        e.particleScaleRange = 0.4
        e.particleScaleSpeed = 1.1
        e.particleColorBlendFactor = 1
        e.particleColor = NSColor(white: 0.42, alpha: 1)
        e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 0.26, 0], times: [0, 0.25, 1])
        return e
    }

    private static func drawLogs() -> SKSpriteNode {
        drawnSprite(CGRect(x: -100, y: -20, width: 200, height: 110)) { ctx in
            log(ctx, from: CGPoint(x: -14, y: 4), to: CGPoint(x: 10, y: 72), width: 19)
            log(ctx, from: CGPoint(x: 66, y: 4), to: CGPoint(x: -34, y: 52), width: 23)
            log(ctx, from: CGPoint(x: -68, y: 4), to: CGPoint(x: 36, y: 46), width: 25)
        }
    }

    /// The sawn end is at `from`.
    private static func log(_ ctx: CGContext, from: CGPoint, to: CGPoint, width: CGFloat) {
        let length = hypot(to.x - from.x, to.y - from.y), r = width / 2
        ctx.saveGState()
        ctx.translateBy(x: from.x, y: from.y)
        ctx.rotate(by: atan2(to.y - from.y, to.x - from.x))
        let bark = CGPath(roundedRect: CGRect(x: 0, y: -r, width: length, height: width), cornerWidth: 5, cornerHeight: 5, transform: nil)
        ctx.fill(bark, with: [(0, rgb(0x2A1710)), (0.45, rgb(0x5B3520)), (0.75, rgb(0x8A5732)), (1, rgb(0x5B3520))],
                 from: CGPoint(x: 0, y: -r), to: CGPoint(x: 0, y: r))
        // Charred toward the middle of the fire.
        ctx.fill(bark, with: [(0, rgb(0x120A07, 0)), (0.35, rgb(0x120A07, 0.1)), (1, rgb(0x120A07, 0.88))],
                 from: .zero, to: CGPoint(x: length, y: 0))
        for (i, y) in [-0.5, -0.1, 0.3, 0.62].enumerated() {
            ctx.move(to: CGPoint(x: 10 + CGFloat(i * 7), y: y * r))
            ctx.addLine(to: CGPoint(x: length * (0.55 + 0.1 * CGFloat(i % 3)), y: y * r + 1))
        }
        ctx.setStrokeColor(rgb(0x1C0F09, 0.6))
        ctx.setLineWidth(1.3)
        ctx.strokePath()
        for (k, color) in [(1, 0x6B4023), (0.86, 0xDDB27C), (0.58, 0xC08F58), (0.42, 0xDDB27C), (0.18, 0xB5834E)] as [(CGFloat, UInt32)] {
            ctx.setFillColor(rgb(color))
            ctx.fillEllipse(in: CGRect(x: -r * 0.62 * k, y: -r * k, width: r * 1.24 * k, height: width * k))
        }
        ctx.restoreGState()
    }

    private static func drawStones() -> SKSpriteNode {
        drawnSprite(CGRect(x: -115, y: -24, width: 230, height: 60)) { ctx in
            let stones: [(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, shade: UInt32)] = [
                (-86, 9, 34, 25, 0x7C7F86), (86, 9, 35, 26, 0x74777E), (-60, 0, 38, 28, 0x92959B), (61, 0, 37, 27, 0x8B8E95),
                (-23, -6, 42, 28, 0x7F8289), (22, -6, 44, 30, 0x999CA2),
            ]
            for s in stones {
                let box = CGRect(x: s.x - s.w / 2, y: s.y - s.h / 2, width: s.w, height: s.h)
                let shape = CGPath(roundedRect: box, cornerWidth: s.w * 0.4, cornerHeight: s.h * 0.46, transform: nil)
                ctx.fill(shape, with: [(0, rgb(0x33353B)), (0.55, rgb(s.shade)), (1, rgb(0xFFC58A))],
                         from: CGPoint(x: s.x, y: box.minY), to: CGPoint(x: s.x * 0.96, y: box.maxY + 3))
                ctx.addPath(shape)
                ctx.setStrokeColor(rgb(0x26282D, 0.55))
                ctx.setLineWidth(1.2)
                ctx.strokePath()
            }
        }
    }
}
