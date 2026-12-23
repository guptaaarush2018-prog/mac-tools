import CoreGraphics

/// A color with components in 0...1.
struct RGB {
    var r, g, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    /// From 0...255 components.
    static func u(_ r: Double, _ g: Double, _ b: Double) -> RGB { RGB(r / 255, g / 255, b / 255) }

    func mix(_ o: RGB, _ t: Double) -> RGB {
        let t = min(1, max(0, t))
        return RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t)
    }
    func scaled(_ k: Double) -> RGB { RGB(r * k, g * k, b * k) }

    var packed: UInt32 {
        func c(_ v: Double) -> UInt32 { UInt32(min(255, max(0, v * 255 + 0.5))) }
        return 0xFF00_0000 | c(r) << 16 | c(g) << 8 | c(b)
    }
    init(packed p: UInt32) {
        self.init(Double((p >> 16) & 0xFF) / 255, Double((p >> 8) & 0xFF) / 255, Double(p & 0xFF) / 255)
    }
}

/// A small 32-bit pixel buffer that turns into a CGImage. Origin is top-left.
final class Canvas {
    let w: Int, h: Int
    let px: UnsafeMutablePointer<UInt32>
    private let ctx: CGContext

    init(w: Int, h: Int) {
        self.w = w; self.h = h
        px = .allocate(capacity: w * h)
        px.initialize(repeating: 0xFF00_0000, count: w * h)
        ctx = CGContext(data: px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    }
    deinit { px.deallocate() }

    func image() -> CGImage? { ctx.makeImage() }

    @inline(__always) func set(_ x: Int, _ y: Int, _ c: UInt32) {
        if x >= 0, y >= 0, x < w, y < h { px[y * w + x] = c }
    }
    @inline(__always) func get(_ x: Int, _ y: Int) -> UInt32 {
        (x >= 0 && y >= 0 && x < w && y < h) ? px[y * w + x] : 0
    }
    /// Alpha-blend a color over what's there. Over a transparent pixel it leaves a
    /// translucent one, so glows on layer edges don't turn into dark specks.
    func blend(_ x: Int, _ y: Int, _ c: RGB, _ a: Double) {
        guard x >= 0, y >= 0, x < w, y < h, a > 0 else { return }
        let i = y * w + x
        if px[i] >> 24 == 0 { put(x, y, c, a) } else { px[i] = RGB(packed: px[i]).mix(c, a).packed }
    }
    /// Write a color with partial alpha (premultiplied, as the bitmap expects).
    func put(_ x: Int, _ y: Int, _ c: RGB, _ a: Double) {
        guard x >= 0, y >= 0, x < w, y < h else { return }
        let a = min(1, max(0, a))
        func ch(_ v: Double) -> UInt32 { UInt32(min(255, max(0, v * a * 255 + 0.5))) }
        px[y * w + x] = UInt32(a * 255 + 0.5) << 24 | ch(c.r) << 16 | ch(c.g) << 8 | ch(c.b)
    }
    /// Fully transparent.
    func clear() { px.update(repeating: 0, count: w * h) }
    func rect(_ x: Int, _ y: Int, _ rw: Int, _ rh: Int, _ c: UInt32) {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(w, x + rw), y1 = min(h, y + rh)
        guard x0 < x1, y0 < y1 else { return }
        for yy in y0..<y1 {
            let row = px + yy * w
            for xx in x0..<x1 { row[xx] = c }
        }
    }
    func disc(_ cx: Double, _ cy: Double, _ r: Double, _ color: (Int, Int) -> UInt32?) {
        let ri = Int(r) + 1
        for dy in -ri...ri {
            for dx in -ri...ri where Double(dx * dx + dy * dy) <= r * r {
                let x = Int(cx) + dx, y = Int(cy) + dy
                if let c = color(dx, dy) { set(x, y, c) }
            }
        }
    }
}

/// Deterministic randomness: the same seed always builds the same city.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func int(_ lo: Int, _ hi: Int) -> Int { lo + Int(next() % UInt64(hi - lo + 1)) }
}

/// Stateless hash of a few ints to 0..<1, for flicker and twinkle that needs no storage.
@inline(__always) func hash01(_ a: Int, _ b: Int = 0, _ c: Int = 0, _ d: Int = 0) -> Double {
    var s = SplitMix(UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791 ^ d &* 2_654_435_761)))
    return s.unit()
}

/// 4x4 ordered dither threshold, 0..<1.
@inline(__always) func bayer(_ x: Int, _ y: Int) -> Double {
    let m: [Int] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
    return (Double(m[(y & 3) * 4 + (x & 3)]) + 0.5) / 16
}
