import CoreGraphics
import Foundation

/// The living city as a model, plus the pixel art for each moving part.
///
/// Positions are kept as fractional canvas pixels. The pixels themselves are only
/// redrawn when something changes on a whole-pixel boundary (or a light flickers);
/// SkylineView slides the drawn layers by the fractional remainder at the display's
/// refresh rate, so motion is smooth while the art stays crisp.
final class Scene {
    let w: Int, h: Int
    let groundY: Int
    private(set) var t: Double = 0
    private(set) var hour: Double = 12
    private(set) var light = Light(hour: 12)
    private var rng: SplitMix

    private(set) var layers: [Layer] = []
    private var roofAt: [Int] = []          // near layer: roof y for each strip x (groundY = no roof)
    private var stars: [(x: Int, y: Int, phase: Double, rate: Double, bright: Double)] = []
    private(set) var clouds: [Cloud] = []
    private(set) var cars: [Car] = []
    private(set) var runner = Runner()
    private(set) var shooting: Shooting?

    /// What the city should feel like; `mood` eases toward it over several seconds.
    var moodTarget = Mood()
    private(set) var mood = Mood()
    private(set) var flash = 0.0            // lightning, 0...1
    private var flashT = -1.0

    init(w: Int, h: Int, seed: UInt64) {
        self.w = w; self.h = h
        rng = SplitMix(seed)
        groundY = h - max(8, h / 26)
        build()
    }

    // MARK: Generation

    private func build() {
        let ground = Double(groundY)
        layers = [
            Layer(depth: 0, speed: 0.6, length: w * 3, minW: 6, maxW: 18, minGap: 0, maxGap: 1,
                  minH: ground * 0.28, maxH: ground * 0.58, maxStep: 999, rng: &rng),
            Layer(depth: 1, speed: 1.6, length: w * 3, minW: 10, maxW: 26, minGap: 0, maxGap: 2,
                  minH: ground * 0.18, maxH: ground * 0.44, maxStep: 999, rng: &rng),
            Layer(depth: 2, speed: 3.6, length: w * 3, minW: 16, maxW: 36, minGap: 3, maxGap: 7,
                  minH: ground * 0.10, maxH: ground * 0.30, maxStep: 14, rng: &rng),
        ]
        let near = layers[2]
        roofAt = Array(repeating: groundY, count: near.length)
        for b in near.buildings { for x in b.x..<min(near.length, b.x + b.w) { roofAt[x] = groundY - b.h } }

        stars = (0..<(w * groundY / 140)).map { _ in
            (rng.int(0, w - 1), rng.int(0, Int(Double(groundY) * 0.8)), rng.unit() * 6.28, 0.5 + rng.unit() * 2.5,
             0.35 + rng.unit() * 0.65)
        }
        clouds = (0..<max(3, w / 90)).map { _ in
            Cloud(x: Double(rng.int(0, w)), y: rng.int(h / 14, h / 3), w: rng.int(14, 34), speed: 0.5 + rng.unit() * 0.9)
        }
        cars = (0..<max(4, w / 45)).map { _ in Car.random(w: w, rng: &rng) }
        runner.nextSpawn = 4
    }

    // MARK: Simulation

    func update(dt: Double, hour: Double) {
        t += dt
        self.hour = hour
        easeMood(dt)
        light = Light(hour: hour).overcast(overcast)
        for i in layers.indices { layers[i].offset += layers[i].speed * dt }
        for i in clouds.indices {
            clouds[i].x += clouds[i].speed * dt
            if clouds[i].x > Double(w + 40) {
                clouds[i] = Cloud(x: -40, y: rng.int(h / 14, h / 3), w: rng.int(14, 34), speed: 0.5 + rng.unit() * 0.9)
            }
        }
        for i in cars.indices {
            cars[i].x += cars[i].speed * (1 + 1.3 * mood.busy) * cars[i].dir * dt   // rush hour when the CPU is busy
            if cars[i].x < -16 || cars[i].x > Double(w + 16) { cars[i] = Car.random(w: w, rng: &rng, offscreen: true) }
        }
        updateRunner(dt)
        if let s = shooting {
            shooting = s.life > 1.2 ? nil : Shooting(x: s.x + s.vx * dt, y: s.y + s.vy * dt, vx: s.vx, vy: s.vy, life: s.life + dt)
        } else if light.night > 0.6, overcast < 0.2, rng.unit() < dt / 35 {
            shooting = Shooting(x: Double(rng.int(w / 5, w - 20)), y: Double(rng.int(4, h / 4)),
                                vx: -(60 + rng.unit() * 50), vy: 22 + rng.unit() * 20, life: 0)
        }
    }

    /// Jump straight to a mood (previews and tests).
    func setMood(_ m: Mood) { moodTarget = m; mood = m }

    private func easeMood(_ dt: Double) {
        let k = min(1, dt / 6)
        mood.smog += (moodTarget.smog - mood.smog) * k
        mood.busy += (moodTarget.busy - mood.busy) * k
        if mood.weather != moodTarget.weather {
            mood.intensity -= dt / 4                     // let the old weather fade out first
            if mood.intensity <= 0 { mood.weather = moodTarget.weather; mood.intensity = 0 }
        } else {
            mood.intensity += (moodTarget.intensity - mood.intensity) * k
        }
        // Lightning: a bright flash, a gap, a second softer flash, then fade.
        if mood.weather == .storm, flashT < 0, rng.unit() < dt / 9 * mood.intensity { flashT = 0 }
        if flashT >= 0 {
            flashT += dt
            flash = flashT < 0.07 ? 1 : flashT < 0.16 ? 0 : flashT < 0.26 ? 0.7 : max(0, 0.7 - (flashT - 0.26) * 2)
            if flashT > 0.7 { flashT = -1; flash = 0 }
        }
    }

    /// How grey the sky goes for the weather.
    var overcast: Double {
        let base: [WeatherKind: Double] = [.clear: 0, .cloudy: 0.3, .fog: 0.6, .rain: 0.5, .snow: 0.35, .storm: 0.65]
        return (base[mood.weather] ?? 0) * mood.intensity
    }

    private func roof(_ wx: Double) -> Int {
        let L = roofAt.count
        let i = ((Int(wx.rounded(.down)) % L) + L) % L
        return roofAt[i]
    }

    private func updateRunner(_ dt: Double) {
        let off = layers[2].offset
        if !runner.active {
            runner.nextSpawn -= dt
            if runner.nextSpawn <= 0 {
                runner = Runner()
                runner.active = true
                var wx = off - 8           // start above the first rooftop just off-screen
                while roof(wx + 2) >= groundY { wx -= 1 }
                runner.wx = wx
                runner.y = Double(roof(wx + 2))
            }
            return
        }
        runner.wx += (layers[2].speed + 24) * dt
        runner.anim += dt
        let feet = runner.wx + 2
        let r = Double(roof(feet))
        if runner.onGround {
            if r > runner.y + 0.5 { runner.onGround = false; runner.vy = 0 }
            else {
                runner.y = r
                let ahead = Double(roof(feet + 5))
                if ahead != r { runner.onGround = false; runner.vy = ahead < r || ahead >= Double(groundY) ? -66 : -48 }
            }
        } else {
            runner.vy += 135 * dt
            runner.y += runner.vy * dt
            if runner.vy > 0, runner.y >= r { runner.y = r; runner.onGround = true; runner.vy = 0 }
        }
        if runner.wx - off > Double(w + 10) {
            runner.active = false
            runner.nextSpawn = 20 + rng.unit() * 40
        }
    }

    // MARK: Sky (sky gradient, stars, sun and moon)

    func drawSky(_ c: Canvas) {
        let bands = 20.0
        for y in 0..<min(c.h, groundY + 1) {
            let f = Double(y) / Double(groundY) * bands
            let lo = light.skyTop.mix(light.skyBottom, floor(f) / bands).packed
            let hi = light.skyTop.mix(light.skyBottom, (floor(f) + 1) / bands).packed
            let frac = f - floor(f)
            let row = c.px + y * c.w
            for x in 0..<c.w { row[x] = frac > bayer(x, y) ? hi : lo }
        }
        let starry = light.night * max(0, 1 - overcast * 1.6) * (1 - 0.75 * mood.smog)   // smog hides the stars
        if starry > 0.05 {
            let white = RGB.u(255, 250, 235)
            for s in stars {
                let tw = 0.55 + 0.45 * sin(t * s.rate + s.phase)
                c.blend(s.x, s.y, white, starry * tw * s.bright)
            }
        }
        drawSunMoon(c)
    }

    /// Sun/moon height as a fraction of the sky. Hangs among the far towers through
    /// sunrise and sunset, and only sinks out of sight in the last stretch.
    private func skyHeight(_ alt: Double) -> Double {
        alt < 0.1 ? alt / 0.1 * 0.62 : 0.62 + 0.38 * (alt - 0.1) / 0.9
    }

    private func halo(_ c: Canvas, _ cx: Double, _ cy: Double, _ r: Double, _ reach: Double, _ color: RGB, _ strength: Double) {
        let n = Int(r * reach)
        for dy in -n...n {
            for dx in -n...n {
                let d = sqrt(Double(dx * dx + dy * dy))
                if d > r, d < r * reach { c.blend(Int(cx) + dx, Int(cy) + dy, color, strength * (1 - (d - r) / (r * (reach - 1)))) }
            }
        }
    }

    private func drawSunMoon(_ c: Canvas) {
        let veil = min(0.85, overcast * 1.3)        // cloud, rain and fog dim the sun and moon
        let span = Double(groundY) * 0.78
        let r = Double(h) * 0.055
        if hour >= 6, hour <= 20 {
            let p = (hour - 6) / 14
            let alt = sin(Double.pi * p)
            let cx = Double(w) * (0.12 + 0.76 * p), cy = Double(groundY) - skyHeight(alt) * span + r * 0.6
            let top = RGB.u(255, 236, 130), bottom = RGB.u(255, 84, 140)
            let striped = alt < 0.38
            halo(c, cx, cy, r, 2.2, top, 0.12 * (1 - veil))
            let sky = light.skyBottom
            c.disc(cx, cy, r) { _, dy in
                if striped, dy > 0, (dy + Int(self.t * 3)) % 4 == 0 { return nil }  // retro sun stripes, drifting down
                return top.mix(bottom, (Double(dy) + r) / (2 * r)).mix(sky, veil).packed
            }
        }
        if hour >= 19.5 || hour <= 7.5 {   // rises on the left as the sun sets on the right
            let p = (hour >= 19.5 ? hour - 19.5 : hour + 4.5) / 12
            let alt = sin(Double.pi * p)
            let mr = r * 0.72
            let cx = Double(w) * (0.12 + 0.76 * p), cy = Double(groundY) - skyHeight(alt) * span + mr
            halo(c, cx, cy, mr, 3, RGB.u(200, 200, 255), 0.08 * (1 - veil))
            let face = RGB.u(238, 234, 220).mix(light.skyTop, veil).packed
            let crater = RGB.u(196, 192, 186).mix(light.skyTop, veil).packed
            let craters: [(Double, Double, Double)] = [(-0.35, -0.2, 0.25), (0.3, 0.25, 0.2), (0.1, -0.45, 0.13), (-0.2, 0.45, 0.12)]
            c.disc(cx, cy, mr) { dx, dy in
                for k in craters {
                    let ex = Double(dx) - k.0 * mr, ey = Double(dy) - k.1 * mr
                    if ex * ex + ey * ey <= (k.2 * mr) * (k.2 * mr) { return crater }
                }
                return face
            }
        }
    }

    // MARK: Skyline slices

    /// Draws layer `i` as it looks with its scroll position at whole pixel `origin`,
    /// onto a transparent canvas a little wider than the screen. The near layer
    /// also carries the street, so lane dashes scroll with it.
    func drawSlice(_ i: Int, into c: Canvas, origin: Int) {
        c.clear()
        let layer = layers[i]
        let deep = RGB.u(74, 80, 118).mix(RGB.u(16, 10, 34), light.night)
        let base = light.skyBottom.mix(deep, [0.45, 0.7, 0.9][layer.depth])
        let L = layer.length
        for b in layer.buildings {
            let sx = ((b.x - origin) % L + L) % L
            for x0 in [sx, sx - L] where x0 + b.w + 12 > 0 && x0 < c.w + 12 {
                drawBuilding(c, b, at: x0, depth: layer.depth, base: base)
            }
        }
        if layer.depth == 2 { drawStreet(c, origin: origin) }
    }

    private func drawBuilding(_ c: Canvas, _ b: Building, at x: Int, depth: Int, base: RGB) {
        let body = base.scaled(b.shade)
        let top = groundY - b.h
        c.rect(x, top, b.w, b.h, body.packed)
        let rim = body.mix(light.skyBottom, 0.3).packed
        c.rect(x, top, b.w, 1, rim)

        switch b.roof {
        case 1 where b.w >= 10:   // stepped crown
            c.rect(x + 2, top - 3, b.w - 4, 3, body.packed)
            c.rect(x + 2, top - 3, b.w - 4, 1, rim)
            if b.w >= 16 { c.rect(x + 5, top - 5, b.w - 10, 2, body.packed) }
        case 2:                   // antenna with a blinking light
            let ax = x + b.w / 2, ah = 4 + b.id % 6
            c.rect(ax, top - ah, 1, ah, body.packed)
            if (t + Double(b.id % 7) * 0.3).truncatingRemainder(dividingBy: 2.2) < 0.35 {
                let red = RGB.u(255, 60, 70)
                c.set(ax, top - ah - 1, red.packed)
                c.blend(ax - 1, top - ah - 1, red, 0.35)
                c.blend(ax + 1, top - ah - 1, red, 0.35)
            }
        default: break
        }

        // Windows. Far: scattered single lights. Mid: 1px grid. Near: 2px panes.
        let lit = min(0.92, 0.06 + 0.55 * light.night + 0.3 * mood.busy)   // busier Mac, busier city
        let period = 45 / (1 + 4 * mood.busy)
        let glass = body.mix(light.skyTop, 0.35 * (1 - light.night)).scaled(1 - 0.25 * light.night).packed
        let warm = b.windowColor
        let (cell, pane, margin) = depth == 2 ? (4, 2, 3) : (3, 1, 2)
        var j = 0
        var y = top + margin + (b.roof == 1 ? 0 : 1)
        while y + pane <= groundY - 2 {
            var i = 0
            var xx = x + margin
            while xx + pane <= x + b.w - margin {
                let stagger = hash01(b.id, i, j, 99) * 1000
                let on = hash01(b.id, i, j, Int(t / period + stagger)) < lit
                if depth == 0 {
                    if on && light.night > 0.3 && hash01(b.id, i, j, 3) < 0.35 { c.set(xx, y, warm.scaled(0.7).packed) }
                } else {
                    c.rect(xx, y, pane, pane == 2 && b.style == 1 ? 3 : pane, on ? warm.packed : glass)
                }
                xx += b.style == 2 && depth == 2 ? cell + 2 : cell
                i += 1
            }
            y += cell + (depth == 2 ? 1 : 0)
            j += 1
        }

        if depth == 2, let neon = b.neon { drawNeon(c, neon, x: x, top: top, b: b) }
    }

    private func drawNeon(_ c: Canvas, _ n: Neon, x: Int, top: Int, b: Building) {
        let nx = x + (n.left ? 1 : b.w - 3), ny = top + 4
        let flickerOff = hash01(b.id, Int(t * 4)) < 0.04
        let on = light.night > 0.15 && !flickerOff
        let tube = on ? n.color : n.color.mix(RGB.u(60, 60, 70), 0.6)
        if on {
            for yy in (ny - 1)...(ny + n.height) {
                for xx in (nx - 1)...(nx + 2) { c.blend(xx, yy, n.color, 0.3 * light.night) }
            }
        }
        for k in 0..<n.height where (k + 1) % 4 != 0 {   // stacked like letters
            c.rect(nx, ny + k, 2, 1, tube.packed)
        }
    }

    private func drawStreet(_ c: Canvas, origin: Int) {
        let road = RGB.u(70, 72, 84).mix(RGB.u(18, 14, 28), light.night)
        c.rect(0, groundY, c.w, h - groundY, road.packed)
        c.rect(0, groundY, c.w, 1, road.mix(RGB.u(200, 200, 210), 0.25).packed)   // curb
        let mid = groundY + (h - groundY) / 2
        let dash = road.mix(RGB.u(240, 220, 140), 0.45).packed
        for x in 0..<c.w where ((x + origin) % 8 + 8) % 8 < 3 { c.set(x, mid, dash) }
    }

    // MARK: Haze and weather

    /// Smog (memory) and fog (weather) as one low-lying haze, thickest at street
    /// level, dithered so it stays pixel art. Returns false when there's nothing to draw.
    @discardableResult
    func drawHaze(_ c: Canvas) -> Bool {
        let fog = mood.weather == .fog ? mood.intensity * 0.85 : 0
        let density = max(mood.smog, fog)
        c.clear()
        guard density > 0.02 else { return false }
        let fogShare = fog / max(0.001, fog + mood.smog)
        let smogColor = RGB.u(156, 128, 100).mix(RGB.u(128, 84, 66), light.night)   // at night it glows with city light
        let fogColor = RGB.u(196, 196, 208).mix(RGB.u(74, 70, 90), light.night)
        let color = smogColor.mix(fogColor, fogShare)
        let top = Double(h) * 0.08
        for y in Int(top)..<c.h {
            let ramp = pow(min(1, (Double(y) - top) / (Double(groundY) - top)), 1.1)
            for x in 0..<c.w {
                let wisp = 0.82 + 0.18 * sin(Double(x) * 0.045 + Double(y) * 0.12 + t * 0.15)
                let a = density * 0.8 * ramp * wisp
                let q = (a * 8 + bayer(x, y)).rounded(.down) / 8        // dithered alpha steps
                if q > 0 { c.put(x, y, color, q) }
            }
        }
        return true
    }

    /// One screen-sized tile of rain streaks or snowflakes; the view scrolls two copies.
    func drawPrecip(_ c: Canvas) -> Bool {
        c.clear()
        let kind = mood.weather
        guard kind == .rain || kind == .storm || kind == .snow, mood.intensity > 0.02 else { return false }
        var r = SplitMix(UInt64(kind == .snow ? 7 : 3))
        let n = Int(Double(c.w * c.h) / (kind == .snow ? 70 : 45) * mood.intensity)
        if kind == .snow {
            let flake = RGB.u(245, 245, 255)
            for _ in 0..<n {
                let x = r.int(0, c.w - 1), y = r.int(0, c.h - 1)
                c.put(x, y, flake, 0.7 + r.unit() * 0.3)
                if r.unit() < 0.25 { c.put(x + 1, y, flake, 0.6) }
            }
        } else {
            let drop = RGB.u(170, 184, 230).mix(RGB.u(120, 130, 180), light.night)
            for _ in 0..<n {
                let x = r.int(0, c.w - 1), y = r.int(0, c.h - 1)
                for k in 0..<4 { c.put(x, y + k, drop, 0.55 - Double(k) * 0.08) }   // straight down, so tiles wrap seamlessly
            }
        }
        return true
    }

    /// Falling speed in art pixels per second, and sideways sway for snow.
    var precipSpeed: Double { mood.weather == .snow ? 14 : 150 }

    // MARK: Sprites
    // Each returns its art plus where its top-left sits in canvas pixels (fractional).

    func cloudSprite(_ cl: Cloud) -> (Canvas, Double, Double) {
        let color = RGB.u(255, 248, 245).mix(light.skyBottom, 0.25).mix(RGB.u(70, 50, 110), light.night)
            .mix(RGB.u(110, 112, 128).mix(RGB.u(40, 36, 54), light.night), min(0.85, overcast * 1.4))   // storm clouds
        let alpha = 0.85 - 0.5 * light.night
        let pad = Int(Double(cl.w) * 0.3) + 2
        let c = Canvas(w: cl.w + pad * 2, h: pad + 4)
        c.clear()
        let puffs: [(Int, Int, Double)] = [(0, 0, Double(cl.w) * 0.22), (cl.w / 3, -3, Double(cl.w) * 0.3),
                                            (cl.w * 2 / 3, 0, Double(cl.w) * 0.24), (cl.w / 3, 1, Double(cl.w) * 0.22)]
        let ox = pad, oy = pad + 2
        for p in puffs {
            let r = p.2, ri = Int(r)
            for dy in -ri...0 {        // flat-bottomed puffs
                for dx in -ri...ri where Double(dx * dx + dy * dy) <= r * r { c.put(ox + p.0 + dx, oy + p.1 + dy, color, alpha) }
            }
        }
        return (c, cl.x - Double(ox), Double(cl.y - oy))
    }

    func carSprite(_ car: Car) -> (Canvas, Double, Double) {
        let c = Canvas(w: 15, h: 3)
        c.clear()
        let x = 5
        let body = car.color.mix(RGB.u(20, 16, 30), light.night * 0.75)
        c.rect(x, 1, 5, 2, body.packed)
        c.rect(x + 1, 0, 3, 1, body.mix(light.skyTop, 0.4).packed)  // cab
        if light.night > 0.3 {
            let front = car.dir > 0 ? x + 5 : x - 1, back = car.dir > 0 ? x - 1 : x + 5
            c.set(front, 1, RGB.u(255, 245, 210).packed)
            for k in 1...4 { c.put(front + (car.dir > 0 ? k : -k), 1, RGB.u(255, 240, 200), 0.3 * (1 - Double(k) / 5)) }
            c.set(back, 1, RGB.u(255, 50, 60).packed)
        }
        let lane = car.dir < 0 ? groundY + 2 : h - 3
        return (c, car.x - Double(x), Double(lane - 2))
    }

    private static let runFrames: [[String]] = [
        ["..##.", "..##.", "..#..", ".###.", "#.#.#", "..#..", ".#.#.", "#...#"],
        ["..##.", "..##.", "..#..", "..##.", "..#.#", "..#..", "..#..", "..##."],
        ["..##.", "..##.", "..#..", ".##..", "#.#..", "..#..", "..##.", ".#..#"],
        ["..##.", "..##.", "..#..", "..##.", "..#.#", "..#..", "..#..", ".##.."],
    ]
    private static let jumpFrame = ["..##.", "..##.", "#.#.#", ".###.", "..#..", ".###.", ".#..#", "#...."]

    /// Which runner frame is showing; the view only redraws the sprite when it changes.
    var runnerFrameKey: Int {
        (runner.onGround ? Int(runner.anim * 12) % 4 : 4) * 10 + Int(runner.anim * 10) % 2 + Int(light.night * 8) * 100
    }

    func runnerSprite() -> (Canvas, Double, Double) {
        let c = Canvas(w: 7, h: 8)
        c.clear()
        let figure = RGB.u(28, 22, 40).mix(RGB.u(235, 235, 250), light.night).packed
        let frame = runner.onGround ? Scene.runFrames[Int(runner.anim * 12) % 4] : Scene.jumpFrame
        for (dy, row) in frame.enumerated() {
            for (dx, ch) in row.enumerated() where ch == "#" { c.set(1 + dx, dy, figure) }
        }
        let scarf = RGB.u(255, 64, 86).packed      // red scarf streaming behind
        let wave = Int(runner.anim * 10) % 2
        c.set(2, 2, scarf)
        c.set(1, 2 + wave, scarf)
        c.set(0, 2 + (1 - wave), scarf)
        return (c, runner.wx - layers[2].offset - 1, runner.y - 8)
    }

    func shootingSprite(_ s: Shooting) -> (Canvas, Double, Double) {
        let c = Canvas(w: 12, h: 12)
        c.clear()
        let mag = sqrt(s.vx * s.vx + s.vy * s.vy)
        let ux = abs(s.vx) / mag, uy = s.vy / mag
        for k in 0..<9 {
            c.put(1 + Int(ux * Double(k)), 10 - Int(uy * Double(k)), RGB.u(255, 255, 240), 1 - Double(k) / 9)
        }
        return (c, s.x - 1, s.y - 10)
    }
}

// MARK: - Parts

struct Neon { var left: Bool; var height: Int; var color: RGB }

struct Building {
    var id: Int, x: Int, w: Int, h: Int
    var roof: Int          // 0 flat, 1 stepped, 2 antenna
    var style: Int         // window variant
    var shade: Double
    var windowColor: RGB
    var neon: Neon?
}

struct Layer {
    let depth: Int
    let speed: Double
    let length: Int
    var offset: Double = 0
    var buildings: [Building] = []

    init(depth: Int, speed: Double, length: Int, minW: Int, maxW: Int, minGap: Int, maxGap: Int,
         minH: Double, maxH: Double, maxStep: Int, rng: inout SplitMix) {
        self.depth = depth; self.speed = speed; self.length = length
        let warm = RGB.u(255, 208, 120), cyan = RGB.u(110, 235, 255), pink = RGB.u(255, 110, 210), white = RGB.u(240, 240, 255)
        let neons = [RGB.u(255, 60, 200), RGB.u(60, 240, 255), RGB.u(255, 210, 60), RGB.u(130, 255, 120)]
        var x = 0, lastH = Int((minH + maxH) / 2), id = depth * 10_000
        while x < length - minW {
            let bw = min(rng.int(minW, maxW), length - x)
            var bh = rng.int(Int(minH), Int(maxH))
            if bh - lastH > maxStep { bh = lastH + maxStep }
            let roll = rng.unit()
            let winRoll = rng.unit()
            buildings.append(Building(
                id: id, x: x, w: bw, h: bh,
                roof: roll < 0.2 ? 1 : roll < 0.38 ? 2 : 0,
                style: rng.int(0, 2),
                shade: 0.88 + rng.unit() * 0.22,
                windowColor: winRoll < 0.72 ? warm : winRoll < 0.84 ? cyan : winRoll < 0.92 ? pink : white,
                neon: depth == 2 && rng.unit() < 0.35 && bh > 22
                    ? Neon(left: rng.unit() < 0.5, height: rng.int(8, min(18, bh - 8)), color: neons[rng.int(0, neons.count - 1)])
                    : nil))
            lastH = bh
            id += 1
            x += bw + rng.int(minGap, maxGap)
        }
    }
}

struct Cloud { var x: Double, y: Int, w: Int, speed: Double }

struct Car {
    var x: Double, speed: Double, dir: Double, color: RGB
    static func random(w: Int, rng: inout SplitMix, offscreen: Bool = false) -> Car {
        let dir: Double = rng.unit() < 0.5 ? -1 : 1
        let colors = [RGB.u(230, 70, 80), RGB.u(70, 150, 240), RGB.u(250, 200, 70), RGB.u(220, 220, 230), RGB.u(90, 200, 140), RGB.u(170, 90, 230)]
        let x = offscreen ? (dir > 0 ? -14 - rng.unit() * 60 : Double(w) + 14 + rng.unit() * 60) : rng.unit() * Double(w)
        return Car(x: x, speed: 10 + rng.unit() * 14, dir: dir, color: colors[rng.int(0, colors.count - 1)])
    }
}

struct Runner {
    var active = false, onGround = true
    var wx = 0.0, y = 0.0, vy = 0.0, anim = 0.0
    var nextSpawn = 4.0
}

struct Shooting { var x, y, vx, vy, life: Double }

/// Sky colors and how "night" it is, from the hour (0..<24).
struct Light {
    var skyTop: RGB, skyBottom: RGB, night: Double

    /// Grey the sky out under cloud, rain or snow.
    func overcast(_ k: Double) -> Light {
        guard k > 0 else { return self }
        var l = self
        let grey = RGB.u(120, 124, 140).mix(RGB.u(28, 26, 40), night)
        l.skyTop = skyTop.mix(grey, k)
        l.skyBottom = skyBottom.mix(grey.scaled(1.1), k)
        return l
    }

    private static let keys: [(Double, RGB, RGB)] = [
        (0, .u(10, 8, 30), .u(42, 20, 72)),
        (4.5, .u(14, 10, 40), .u(56, 28, 88)),
        (6.0, .u(48, 34, 104), .u(240, 110, 120)),
        (7.2, .u(90, 120, 200), .u(255, 190, 150)),
        (9, .u(70, 140, 225), .u(170, 215, 245)),
        (16, .u(66, 130, 220), .u(185, 210, 240)),
        (18.2, .u(90, 80, 170), .u(255, 150, 120)),
        (19.4, .u(60, 28, 100), .u(255, 86, 120)),
        (20.8, .u(24, 14, 58), .u(86, 36, 108)),
        (24, .u(10, 8, 30), .u(42, 20, 72)),
    ]

    init(hour: Double) {
        let h = hour.truncatingRemainder(dividingBy: 24)
        var i = 0
        while i < Light.keys.count - 2, Light.keys[i + 1].0 <= h { i += 1 }
        let a = Light.keys[i], b = Light.keys[i + 1]
        let f = (h - a.0) / (b.0 - a.0)
        skyTop = a.1.mix(b.1, f)
        skyBottom = a.2.mix(b.2, f)
        func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (x - a) / (b - a))) }
        night = h < 12 ? 1 - ramp(h, 5.2, 7.4) : ramp(h, 18.4, 20.6)
    }
}
