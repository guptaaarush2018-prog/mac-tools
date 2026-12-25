import Foundation

/// Builds every sound effect from noise and sine waves, so there are no audio files.
public enum SoundSynth {
    public static let sampleRate = 44_100.0

    /// Air moving past a thrown file.
    public static func whoosh() -> [Float] {
        var noise = Noise(seed: 11), filter = BandPass()
        return render(0.42, peak: 0.4) { t in
            let k = t / 0.42
            return filter.next(noise.next(), center: 350 + 1500 * sin(.pi * k), q: 1.6) * pow(sin(.pi * k), 2)
        }
    }

    /// Something landing at the bottom of the can.
    public static func thunk() -> [Float] {
        var noise = Noise(seed: 23), filter = BandPass()
        return render(0.3, peak: 0.6) { t in
            sin(2 * .pi * (92 * t + 2.2 * (1 - exp(-t * 32)))) * exp(-t * 17)
                + 0.9 * filter.next(noise.next(), center: 620, q: 1.2) * exp(-t * 42)
                + 0.12 * sin(2 * .pi * 431 * t) * exp(-t * 19)
        }
    }

    /// The lid slamming, with a second lighter hit as it bounces.
    public static func clang() -> [Float] {
        let partials: [(hz: Double, level: Double, decay: Double)] = [
            (317, 0.8, 9), (522, 1, 8), (811, 0.75, 10), (1187, 0.6, 12), (1693, 0.45, 15), (2411, 0.3, 20), (3380, 0.18, 27),
        ]
        var noise = Noise(seed: 37), filter = BandPass()
        func hit(_ t: Double) -> Double {
            guard t >= 0 else { return 0 }
            return partials.reduce(0) { $0 + $1.level * sin(2 * .pi * $1.hz * t) * exp(-t * $1.decay) } * min(t * 1500, 1)
        }
        return render(0.8, peak: 0.6) { t in
            hit(t) + 0.3 * hit(t - 0.14) + 1.6 * filter.next(noise.next(), center: 2300, q: 0.8) * exp(-t * 65)
        }
    }

    /// Fire catching.
    public static func ignite() -> [Float] {
        var noise = Noise(seed: 41), filter = BandPass(), crackle = Crackle(seed: 5, perSecond: 26)
        return render(1.1, peak: 0.5) { t in
            let swell = min(t / 0.1, 1) * exp(-max(0, t - 0.1) * 3.6)
            return filter.next(noise.next(), center: 130 + 330 * swell, q: 0.7) * swell + 0.22 * crackle.next() * min(t * 4, 1) * min((1.1 - t) * 4, 1)
        }
    }

    /// A file going up in flames: a flare, then crackling.
    public static func burn() -> [Float] {
        var noise = Noise(seed: 53), filter = BandPass(), crackle = Crackle(seed: 9, perSecond: 42)
        return render(1.3, peak: 0.5) { t in
            let fade = min((1.3 - t) * 2.2, 1)
            return filter.next(noise.next(), center: 480, q: 0.6) * (0.9 * exp(-t * 5) + 0.12) * min(t * 25, 1) * fade
                + 0.4 * crackle.next() * fade
        }
    }

    /// Mono 16-bit WAV file.
    public static func wav(_ samples: [Float]) -> Data {
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8); add(36 + bytes); data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(sampleRate)); add(UInt32(sampleRate) * 2)
        add(UInt16(2)); add(UInt16(16)); data.append(contentsOf: "data".utf8); add(bytes)
        for s in samples { add(Int16(max(-1, min(1, s)) * 32_767)) }
        return data
    }

    private static func render(_ seconds: Double, peak: Double, _ sample: (Double) -> Double) -> [Float] {
        let raw = (0..<Int(seconds * sampleRate)).map { sample(Double($0) / sampleRate) }
        let top = raw.reduce(0) { max($0, abs($1)) }
        return raw.map { Float($0 / max(top, 1e-9) * peak) }
    }
}

/// Repeatable white noise.
private struct Noise {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state >> 11) / Double(1 << 52) - 1
    }
}

/// State variable band-pass filter whose centre can move on every sample.
private struct BandPass {
    var low = 0.0, band = 0.0

    mutating func next(_ input: Double, center: Double, q: Double) -> Double {
        let f = 2 * sin(.pi * min(center, 7000) / SoundSynth.sampleRate)
        low += f * band
        band += f * (input - low - band / q)
        return band
    }
}

/// Random short pops.
private struct Crackle {
    var noise: Noise
    var level = 0.0
    let chance: Double

    init(seed: UInt64, perSecond: Double) {
        noise = Noise(seed: seed)
        chance = perSecond / SoundSynth.sampleRate
    }

    mutating func next() -> Double {
        if abs(noise.next()) < chance { level = 0.25 + 0.75 * abs(noise.next()) }
        level *= 0.988
        return level * noise.next()
    }
}
