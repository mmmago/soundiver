import Foundation

/// The space between two tiles, dragged to make one larger and the other smaller.
struct SamplerTileBar: Identifiable, Equatable {
    /// The tiles of its split, with how long they are along it.
    let axis: SamplerTileAxis
    let tiles: [SamplerTile]
    let lengths: [CGFloat]
    let minimums: [CGFloat]
    let isFixed: [Bool]
    /// Which space of the split it is.
    let place: Int
    /// The tiles that it changes: the nearest ones that can.
    let before: Int
    let after: Int
    let frame: CGRect

    /// It stays the same one while it's dragged.
    var id: String { tiles.map { $0.modules.map(\.rawValue).joined(separator: ",") }.joined(separator: axis == .row ? "|" : "/") + "#\(place)" }
}
