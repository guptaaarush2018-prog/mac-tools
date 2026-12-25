import CoreGraphics

/// A ballistic throw from `start` to `end`, passing through a peak above both.
public struct TossPath: Sendable {
    public let start: CGPoint
    public let end: CGPoint
    public let peakY: CGFloat
    public let duration: CGFloat
    /// Share of the flight spent going up. Falls out of constant gravity.
    private let riseShare: CGFloat

    public init(start: CGPoint, end: CGPoint, ceiling: CGFloat) {
        self.start = start
        self.end = end
        let distance = hypot(end.x - start.x, end.y - start.y)
        let top = max(start.y, end.y)
        let wanted = top + min(max(distance * 0.28, 110), 240)
        peakY = max(min(wanted, ceiling), top + 12)
        let up = sqrt(peakY - start.y), down = sqrt(peakY - end.y)
        riseShare = up / (up + down)
        duration = min(max((up + down) / 48, 0.62), 0.95)
    }

    /// Position at `t` in 0...1. Values past 1 keep falling along the same curve.
    public func point(at t: CGFloat) -> CGPoint {
        let x = start.x + (end.x - start.x) * t
        if t < riseShare {
            let k = 1 - t / riseShare
            return CGPoint(x: x, y: peakY - (peakY - start.y) * k * k)
        }
        let k = (t - riseShare) / (1 - riseShare)
        return CGPoint(x: x, y: peakY - (peakY - end.y) * k * k)
    }
}

public enum Placement {
    /// Where the target stands: on the bottom of the usable area, a throw's
    /// width away from the mouse, on whichever side has more room.
    public static func floorPoint(mouse: CGPoint, usable: CGRect, throwWidth: CGFloat = 340, margin: CGFloat = 130) -> CGPoint {
        let side: CGFloat = mouse.x < usable.midX ? 1 : -1
        let low = usable.minX + margin, high = usable.maxX - margin
        let x = low < high ? min(max(mouse.x + side * throwWidth, low), high) : usable.midX
        return CGPoint(x: x, y: usable.minY + 14)
    }
}
