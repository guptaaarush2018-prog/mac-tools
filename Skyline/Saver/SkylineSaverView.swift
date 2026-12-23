import ScreenSaver

/// Skyline as a screen saver: the same city as the live wallpaper, following the
/// real clock. The screen saver host drives the frames, so no display link here.
@objc(SkylineSaverView)
final class SkylineSaverView: ScreenSaverView {
    private var city: SkylineView?
    private var last: CFTimeInterval?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 60
        wantsLayer = true
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        city?.removeFromSuperview()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let v = SkylineView(frame: bounds, seed: UInt64.random(in: 1...10_000))
        v.autoresizingMask = [.width, .height]
        v.hourProvider = {
            let c = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
            return Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
        }
        v.step(dt: 0)
        addSubview(v)
        city = v
        last = nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { build() }
    }

    override func animateOneFrame() {
        let now = CACurrentMediaTime()
        let dt = last.map { min(now - $0, 0.1) } ?? 0
        last = now
        city?.step(dt: dt)
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
}
