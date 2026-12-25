import CoreGraphics
import Testing
@testable import TossCore

@Suite struct TossPathTests {
    @Test(arguments: [
        (CGPoint(x: 100, y: 600), CGPoint(x: 440, y: 140)),
        (CGPoint(x: 900, y: 20), CGPoint(x: 560, y: 140)),
        (CGPoint(x: 300, y: 140), CGPoint(x: 300, y: 140)),
        (CGPoint(x: 100, y: 975), CGPoint(x: 440, y: 140)),
    ])
    func startsEndsAndPeaks(start: CGPoint, end: CGPoint) {
        let path = TossPath(start: start, end: end, ceiling: 930)
        let first = path.point(at: 0), last = path.point(at: 1)
        #expect(abs(first.x - start.x) < 0.01 && abs(first.y - start.y) < 0.01)
        #expect(abs(last.x - end.x) < 0.01 && abs(last.y - end.y) < 0.01)
        let ys = (0...100).map { path.point(at: CGFloat($0) / 100).y }
        #expect(ys.allSatisfy { $0.isFinite && $0 <= path.peakY + 0.01 })
        #expect(path.peakY > max(start.y, end.y))
        #expect((0.62...0.95).contains(path.duration))
    }

    @Test func moreRoomSideAndOnScreen() {
        let usable = CGRect(x: 0, y: 70, width: 1512, height: 880)
        #expect(Placement.floorPoint(mouse: CGPoint(x: 200, y: 500), usable: usable).x == 540)
        #expect(Placement.floorPoint(mouse: CGPoint(x: 1500, y: 0), usable: usable).x == 1160)
        for x in stride(from: 0.0, through: 1512, by: 50) {
            let p = Placement.floorPoint(mouse: CGPoint(x: x, y: 0), usable: usable)
            #expect((130...1382).contains(p.x) && p.y >= 70)
        }
    }
}
