import Cocoa
import QuartzCore

/// Shows a Scene as a stack of layers that the system compositor moves every
/// display frame (up to 60 fps), while the pixel art in each layer is redrawn
/// only a few times a second.
///
///   sky (gradient, stars, sun/moon)  ·  clouds  ·  shooting star
///   far skyline  ·  mid skyline  ·  haze (smog/fog)  ·  near skyline + street  ·  runner  ·  cars
///   rain/snow (two scrolling tiles)  ·  lightning flash
final class SkylineView: NSView {
    let scene: Scene
    let scale: CGFloat               // screen points per art pixel
    var hourProvider: () -> Double = { 12 }
    var maxFPS = 60

    private let root = CALayer()
    private let skyLayer: CALayer
    private let skyCanvas: Canvas
    private var strips: [CALayer] = []
    private var slices: [Canvas] = []
    private var cloudLayers: [CALayer] = []
    private var carLayers: [CALayer] = []
    private let runnerLayer: CALayer
    private let shootLayer: CALayer
    private let hazeLayer: CALayer
    private let hazeCanvas: Canvas
    private let precipLayers: [CALayer]
    private let precipCanvas: Canvas
    private let flashLayer = CALayer()

    // Redraw bookkeeping
    private var lastSky = -1.0
    private var lastOrigin = [Int.min, Int.min, Int.min]
    private var lastSliceT = [-1.0, -1.0, -1.0]
    private let sliceEvery = [1.0, 0.5, 0.25]   // lights and blinkers: far, mid, near
    private var cloudKeys: [Int] = [], carKeys: [Int] = []
    private var cloudOffset: [(Double, Double)] = [], carOffset: [(Double, Double)] = []
    private var lastSprites = -1.0
    private var runnerKey = -1
    private var shootingDrawn = false
    private var lastHaze = -1.0
    private var precipKey = ""
    private var precipY = 0.0

    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    init(frame: NSRect, seed: UInt64) {
        scale = max(3, (frame.height / 230).rounded())
        scene = Scene(w: Int((frame.width / scale).rounded()), h: Int((frame.height / scale).rounded()), seed: seed)
        skyCanvas = Canvas(w: scene.w, h: scene.h)
        skyLayer = SkylineView.pixelLayer()
        runnerLayer = SkylineView.pixelLayer()
        shootLayer = SkylineView.pixelLayer()
        hazeLayer = SkylineView.pixelLayer()
        hazeCanvas = Canvas(w: scene.w, h: scene.h)
        precipLayers = [SkylineView.pixelLayer(), SkylineView.pixelLayer()]
        precipCanvas = Canvas(w: scene.w + 8, h: scene.h)
        super.init(frame: frame)

        root.backgroundColor = NSColor.black.cgColor
        layer = root                           // layer-hosting: we own the tree
        wantsLayer = true

        root.addSublayer(skyLayer)
        for _ in scene.clouds { let l = SkylineView.pixelLayer(); cloudLayers.append(l); root.addSublayer(l) }
        cloudKeys = Array(repeating: -1, count: scene.clouds.count)
        cloudOffset = Array(repeating: (0, 0), count: scene.clouds.count)
        root.addSublayer(shootLayer)
        for i in 0..<3 {
            let l = SkylineView.pixelLayer()
            strips.append(l)
            slices.append(Canvas(w: scene.w + 2, h: scene.h))
            if i == 2 { root.addSublayer(hazeLayer) }   // haze softens the background, not the near street
            root.addSublayer(l)
        }
        root.addSublayer(runnerLayer)
        for _ in scene.cars { let l = SkylineView.pixelLayer(); carLayers.append(l); root.addSublayer(l) }
        carKeys = Array(repeating: -1, count: scene.cars.count)
        carOffset = Array(repeating: (0, 0), count: scene.cars.count)
        precipLayers.forEach { root.addSublayer($0) }
        flashLayer.backgroundColor = NSColor(srgbRed: 0.92, green: 0.92, blue: 1, alpha: 1).cgColor
        flashLayer.actions = ["opacity": NSNull(), "frame": NSNull(), "bounds": NSNull(), "position": NSNull()]
        flashLayer.opacity = 0
        root.addSublayer(flashLayer)

        step(dt: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func pixelLayer() -> CALayer {
        let l = CALayer()
        l.magnificationFilter = .nearest
        l.contentsGravity = .resize
        l.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(),
                     "hidden": NSNull(), "opacity": NSNull(), "frame": NSNull()]
        return l
    }

    // MARK: Driving

    func start(lowPower: Bool) {
        if link == nil {
            let l = displayLink(target: self, selector: #selector(onFrame(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
        let fps = Float(lowPower ? min(30, maxFPS) : maxFPS)
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, fps), maximum: fps, preferred: fps)
        lastTimestamp = nil
        link?.isPaused = false
    }

    func stop() { link?.isPaused = true }

    func invalidate() { link?.invalidate(); link = nil }

    @objc private func onFrame(_ l: CADisplayLink) {
        let dt = lastTimestamp.map { min(0.1, max(0, l.timestamp - $0)) } ?? 1.0 / 60
        lastTimestamp = l.timestamp
        step(dt: dt)
    }

    // MARK: One frame

    func step(dt: Double) {
        scene.update(dt: dt, hour: hourProvider())
        let now = scene.t
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if now - lastSky >= 0.2 || lastSky < 0 {
            scene.drawSky(skyCanvas)
            skyLayer.contents = skyCanvas.image()
            place(skyLayer, 0, 0, skyCanvas.w, skyCanvas.h)
            lastSky = now
        }

        for i in 0..<3 {
            let offset = scene.layers[i].offset
            let origin = Int(offset.rounded(.down))
            if origin != lastOrigin[i] || now - lastSliceT[i] >= sliceEvery[i] {
                scene.drawSlice(i, into: slices[i], origin: origin)
                strips[i].contents = slices[i].image()
                lastOrigin[i] = origin
                lastSliceT[i] = now
            }
            place(strips[i], -(offset - Double(origin)), 0, slices[i].w, slices[i].h)
        }

        let refreshSprites = now - lastSprites >= 2 || lastSprites < 0   // colors follow the light
        if refreshSprites { lastSprites = now }

        for (i, cl) in scene.clouds.enumerated() {
            let key = cl.w * 1000 + cl.y
            if key != cloudKeys[i] || refreshSprites {
                let (c, x, y) = scene.cloudSprite(cl)
                cloudLayers[i].contents = c.image()
                cloudLayers[i].bounds.size = CGSize(width: CGFloat(c.w) * scale, height: CGFloat(c.h) * scale)
                cloudOffset[i] = (x - cl.x, y)
                cloudKeys[i] = key
            }
            move(cloudLayers[i], cl.x + cloudOffset[i].0, cloudOffset[i].1)
        }

        for (i, car) in scene.cars.enumerated() {
            let key = Int(car.dir) * 7 + Int(car.color.r * 255) * 31 + Int(car.color.b * 255)
            if key != carKeys[i] || refreshSprites {
                let (c, x, y) = scene.carSprite(car)
                carLayers[i].contents = c.image()
                carLayers[i].bounds.size = CGSize(width: CGFloat(c.w) * scale, height: CGFloat(c.h) * scale)
                carOffset[i] = (x - car.x, y)
                carKeys[i] = key
            }
            move(carLayers[i], car.x + carOffset[i].0, carOffset[i].1)
        }

        let r = scene.runner
        runnerLayer.isHidden = !r.active
        if r.active {
            if scene.runnerFrameKey != runnerKey {
                let (c, _, _) = scene.runnerSprite()
                runnerLayer.contents = c.image()
                runnerLayer.bounds.size = CGSize(width: CGFloat(c.w) * scale, height: CGFloat(c.h) * scale)
                runnerKey = scene.runnerFrameKey
            }
            move(runnerLayer, r.wx - scene.layers[2].offset - 1, r.y - 8)
        }

        if let s = scene.shooting {
            if !shootingDrawn {
                let (c, _, _) = scene.shootingSprite(s)
                shootLayer.contents = c.image()
                shootLayer.bounds.size = CGSize(width: CGFloat(c.w) * scale, height: CGFloat(c.h) * scale)
                shootingDrawn = true
            }
            shootLayer.isHidden = false
            shootLayer.opacity = Float(max(0, 1 - s.life / 1.2))
            move(shootLayer, s.x - 1, s.y - 10)
        } else {
            shootLayer.isHidden = true
            shootingDrawn = false
        }

        // Haze: redrawn twice a second (it drifts and eases slowly).
        if now - lastHaze >= 0.5 || lastHaze < 0 {
            hazeLayer.isHidden = !scene.drawHaze(hazeCanvas)
            if !hazeLayer.isHidden { hazeLayer.contents = hazeCanvas.image() }
            place(hazeLayer, 0, 0, hazeCanvas.w, hazeCanvas.h)
            lastHaze = now
        }

        // Rain/snow: one tile, drawn when the weather or its strength changes,
        // shown as two stacked copies that fall smoothly and wrap.
        let key = "\(scene.mood.weather.rawValue)\(Int(scene.mood.intensity * 12))\(Int(scene.light.night * 4))"
        if key != precipKey {
            let any = scene.drawPrecip(precipCanvas)
            precipLayers.forEach { $0.isHidden = !any; if any { $0.contents = precipCanvas.image() } }
            precipKey = key
        }
        if !precipLayers[0].isHidden {
            let H = Double(scene.h)
            precipY = (precipY + scene.precipSpeed * dt).truncatingRemainder(dividingBy: H)
            let x = -4 + (scene.mood.weather == .snow ? 3 * sin(now * 0.7) : 0)   // tile is 8 px wider than the screen
            place(precipLayers[0], x, precipY, precipCanvas.w, precipCanvas.h)
            place(precipLayers[1], x, precipY - H, precipCanvas.w, precipCanvas.h)
        }

        if flashLayer.frame != root.bounds { flashLayer.frame = bounds }
        let f = Float(scene.flash * 0.45)
        if flashLayer.opacity != f { flashLayer.opacity = f }

        CATransaction.commit()
    }

    /// Snap to the screen's real pixels: smooth, but never blurry.
    private func snap(_ v: Double) -> CGFloat {
        let bs = window?.backingScaleFactor ?? 2
        return (CGFloat(v) * scale * bs).rounded() / bs
    }

    // Art coordinates are top-left; Core Animation's are bottom-left (and stay that
    // way in snapshots, which ignore geometryFlipped), so flip y here.
    private func place(_ l: CALayer, _ x: Double, _ y: Double, _ w: Int, _ h: Int) {
        let f = CGRect(x: snap(x), y: snap(Double(scene.h) - y - Double(h)),
                       width: CGFloat(w) * scale, height: CGFloat(h) * scale)
        if l.frame != f { l.frame = f }   // untouched layers cost the compositor nothing
    }

    /// Move a layer whose bounds are already sized, by its top-left corner.
    /// Only when it lands on a different screen pixel: most frames, most layers stay put.
    private func move(_ l: CALayer, _ x: Double, _ y: Double) {
        if l.anchorPoint != .zero { l.anchorPoint = .zero }
        let h = Double(l.bounds.height / scale)
        let p = CGPoint(x: snap(x), y: snap(Double(scene.h) - y - h))
        if l.position != p { l.position = p }
    }

    // MARK: Stills

    /// The current frame composited at `size` pixels, for snapshots and previews.
    func still(size: CGSize) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.scaleBy(x: size.width / bounds.width, y: size.height / bounds.height)
        root.frame = bounds
        root.render(in: ctx)
        return ctx.makeImage()
    }
}
