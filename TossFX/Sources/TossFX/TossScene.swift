import SpriteKit
import TossCore

/// One prop on one screen, plus every icon currently in the air toward it.
@MainActor
final class TossScene: SKScene {
    static let iconSize: CGFloat = 76
    /// More than this at once is noise, so a big batch throws only the first few.
    static let maxIconsPerToss = 6

    var onFinished: () -> Void = {}
    /// Called once, when the view has had time to put real frames on screen.
    var onDrawn: (() -> Void)?
    private var framesUntilDrawn = 3
    /// False once the prop has started to leave. Later tosses need a new scene.
    private(set) var acceptsTosses = true

    private let prop: Prop
    private let usable: CGRect
    private var inFlight = 0

    init(size: CGSize, usable: CGRect, theme: Theme, cue: @escaping (SoundCue) -> Void) {
        self.usable = usable
        prop = theme.makeProp()
        prop.cue = cue
        super.init(size: size)
        backgroundColor = .clear
        scaleMode = .resizeFill
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func didFinishUpdate() {
        guard onDrawn != nil else { return }
        framesUntilDrawn -= 1
        if framesUntilDrawn < 0 {
            onDrawn?()
            onDrawn = nil
        }
    }

    func toss(_ icons: [SKTexture], from mouse: CGPoint) {
        guard acceptsTosses, !icons.isEmpty else { return }
        removeAction(forKey: "leave")
        var delay: TimeInterval = 0
        if prop.parent == nil {
            prop.position = Placement.floorPoint(mouse: mouse, usable: usable)
            addChild(prop)
            prop.appear(throwDirection: prop.position.x >= mouse.x ? 1 : -1)
            delay = max(0, prop.readyDelay - 0.2)
        }
        for (i, texture) in icons.prefix(Self.maxIconsPerToss).enumerated() {
            let spread = i == 0 ? .zero : CGPoint(x: .random(in: -34...34), y: .random(in: -26...26))
            launch(texture, from: CGPoint(x: mouse.x + spread.x, y: mouse.y + spread.y), after: delay + Double(i) * 0.1)
        }
    }

    private func launch(_ texture: SKTexture, from start: CGPoint, after delay: TimeInterval) {
        inFlight += 1
        let icon = SKSpriteNode(texture: texture, size: CGSize(width: Self.iconSize, height: Self.iconSize))
        icon.position = start
        // Between the prop's back (1) and front (3), so it can drop inside.
        icon.zPosition = 2
        icon.setScale(0.01)
        addChild(icon)

        let end = CGPoint(x: prop.position.x + prop.mouth.x, y: prop.position.y + prop.mouth.y)
        let path = TossPath(start: start, end: end, ceiling: size.height - 50)
        let direction: CGFloat = end.x >= start.x ? 1 : -1
        let spin = -direction * (2 * .pi + .random(in: -0.35...0.35))
        let duration = path.duration
        var lastGhost: CGFloat = 0

        let fly = SKAction.customAction(withDuration: TimeInterval(duration)) { [weak self] node, elapsed in
            let t = min(elapsed / duration, 1)
            node.position = path.point(at: t)
            node.zRotation = spin * t
            // Swells mid-air as if passing closer to the viewer.
            node.setScale((1 + 0.22 * sin(.pi * t)) * (1 - 0.24 * t * t))
            if t - lastGhost > 0.05, t < 0.9 {
                lastGhost = t
                self?.leaveGhost(of: node)
            }
        }
        icon.run(.sequence([
            .wait(forDuration: delay),
            .popIn(duration: 0.2),
            .run { [prop] in prop.cue(.whoosh) },
            fly,
            .run { [weak self, unowned icon] in self?.landed(icon) },
        ]))
    }

    private func leaveGhost(of node: SKNode) {
        guard let icon = node as? SKSpriteNode else { return }
        let ghost = SKSpriteNode(texture: icon.texture, size: CGSize(width: Self.iconSize, height: Self.iconSize))
        ghost.position = icon.position
        ghost.zRotation = icon.zRotation
        ghost.setScale(icon.xScale * 0.92)
        ghost.zPosition = 0.5
        ghost.alpha = 0.2
        addChild(ghost)
        ghost.run(.sequence([.fadeOut(withDuration: 0.16), .removeFromParent()]))
    }

    private func landed(_ icon: SKSpriteNode) {
        prop.swallow(icon)
        inFlight -= 1
        guard inFlight == 0 else { return }
        run(.sequence([
            .wait(forDuration: prop.lingerTime + 0.25),
            .run { [weak self] in
                guard let self else { return }
                acceptsTosses = false
                prop.leave { [weak self] in self?.onFinished() }
            },
        ]), withKey: "leave")
    }
}
