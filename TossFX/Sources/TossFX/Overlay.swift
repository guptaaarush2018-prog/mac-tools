import AppKit
import SpriteKit

/// Transparent, click-through panel covering one screen. It can never take focus.
private final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Puts tosses on screen. Panels exist only while something is moving, so there
/// is nothing left to draw when idle.
@MainActor
final class Overlay {
    private struct Stage {
        let panel: NSPanel
        let view: SKView
        let scene: TossScene
        let display: CGDirectDisplayID
    }

    private var stages: [Stage] = []
    var isIdle: Bool { stages.isEmpty }

    func toss(_ icons: [NSImage], theme: Theme, cue: @escaping (SoundCue) -> Void) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        let origin = screen.frame.origin
        let local = CGPoint(x: mouse.x - origin.x, y: mouse.y - origin.y)
        let textures = icons.prefix(TossScene.maxIconsPerToss).map(Self.texture)
        let scene = stages.first { $0.display == screen.displayID && $0.scene.acceptsTosses }?.scene
            ?? openStage(on: screen, theme: theme, cue: cue)
        scene.toss(textures, from: local)
    }

    private func openStage(on screen: NSScreen, theme: Theme, cue: @escaping (SoundCue) -> Void) -> TossScene {
        let origin = screen.frame.origin
        let scene = TossScene(size: screen.frame.size, usable: screen.visibleFrame.offsetBy(dx: -origin.x, dy: -origin.y),
                              theme: theme, cue: cue)
        let panel = OverlayPanel(screen: screen)
        let view = SKView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.allowsTransparency = true
        view.ignoresSiblingOrder = true
        view.preferredFramesPerSecond = screen.maximumFramesPerSecond
        panel.contentView = view
        stages.append(Stage(panel: panel, view: view, scene: scene, display: screen.displayID))
        scene.onFinished = { [weak self, weak scene] in
            // Not from inside the scene's own update.
            DispatchQueue.main.async { if let scene { self?.close(scene) } }
        }
        // An SKView is a solid light sheet until its first frame arrives, which
        // flashes the whole screen, so stay invisible until then.
        panel.alphaValue = 0
        scene.onDrawn = { [weak panel] in
            DispatchQueue.main.async { panel?.alphaValue = 1 }
        }
        view.presentScene(scene)
        panel.orderFrontRegardless()
        return scene
    }

    private func close(_ scene: TossScene) {
        guard let i = stages.firstIndex(where: { $0.scene === scene }) else { return }
        let stage = stages.remove(at: i)
        stage.view.presentScene(nil)
        stage.panel.orderOut(nil)
        stage.panel.contentView = nil
        stage.panel.close()
    }

    static func texture(for image: NSImage) -> SKTexture {
        let side = TossScene.iconSize
        var rect = CGRect(x: 0, y: 0, width: side * 2.5, height: side * 2.5)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return SKTexture(image: image) }
        return SKTexture(cgImage: cg)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }
}
