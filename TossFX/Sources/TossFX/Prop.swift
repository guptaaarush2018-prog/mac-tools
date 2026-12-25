import SpriteKit

enum SoundCue: String, CaseIterable, Sendable {
    case whoosh, thunk, clang, ignite, burn
}

/// The thing a file gets thrown into. Its origin is the point it stands on.
@MainActor
class Prop: SKNode {
    var cue: (SoundCue) -> Void = { _ in }

    /// Where a thrown icon should arrive.
    var mouth: CGPoint { .zero }
    /// Seconds between showing up and being ready to catch something.
    var readyDelay: TimeInterval { 0.3 }
    /// Seconds to stay around after the last catch.
    var lingerTime: TimeInterval { 0.3 }

    /// `throwDirection` is 1 when icons arrive travelling right, -1 for left.
    func appear(throwDirection: CGFloat) {}

    /// Called when `icon` reaches the mouth. The prop owns the icon from here on
    /// and must remove it.
    func swallow(_ icon: SKSpriteNode) {}

    /// Leaves the screen, then calls `done`.
    func leave(done: @escaping () -> Void) { done() }
}

enum Theme: String, CaseIterable, Identifiable, Sendable {
    case trashCan, bonfire

    var id: String { rawValue }
    var name: String {
        switch self {
        case .trashCan: "Trash Can"
        case .bonfire: "Bonfire"
        }
    }
    var symbol: String {
        switch self {
        case .trashCan: "trash"
        case .bonfire: "flame"
        }
    }

    @MainActor func makeProp() -> Prop {
        switch self {
        case .trashCan: TrashCan()
        case .bonfire: Bonfire()
        }
    }
}
