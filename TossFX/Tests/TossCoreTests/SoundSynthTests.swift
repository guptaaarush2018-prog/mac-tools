import Testing
@testable import TossCore

@Suite struct SoundSynthTests {
    @Test(arguments: [SoundSynth.whoosh, SoundSynth.thunk, SoundSynth.clang, SoundSynth.ignite, SoundSynth.burn])
    func audibleCleanAndEndsQuietly(make: @Sendable () -> [Float]) {
        let s = make()
        let peak = s.map(abs).max()!
        #expect(s.allSatisfy { $0.isFinite })
        #expect(peak > 0.3 && peak <= 0.61)
        // No click at either end.
        #expect(abs(s[0]) < 0.06)
        #expect(s.suffix(20).allSatisfy { abs($0) < 0.02 })
        #expect(SoundSynth.wav(s).count == 44 + s.count * 2)
    }
}
