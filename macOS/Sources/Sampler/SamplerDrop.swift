import Foundation

/// What a module dropped somewhere would do: on the middle of another one, they change places. Near an edge, it goes on that side of it, or, closer to the
/// edge, on that side of the row or column that it's in, up to the whole window.
struct SamplerDrop: Equatable {
    let arrangement: SamplerArrangement
    /// Where it would be.
    let frame: CGRect
    /// The one it changes places with.
    let other: SamplerModule?

    /// How far from an edge each step outwards is.
    private static let step: CGFloat = 14, widestEdge: CGFloat = 80

    /// `largest`: what the window can be on this screen. nil: nothing would change, or it wouldn't fit.
    init?(_ module: SamplerModule, at point: CGPoint, in tiling: SamplerTiling, size: CGSize, largest: CGSize) {
        let arrangement = tiling.arrangement
        guard let (other, frame) = tiling.frames.first(where: { $0.value.insetBy(dx: -SamplerTiling.rowSpacing / 2, dy: -SamplerTiling.columnSpacing / 2).contains(point) }), other != module else { return nil }
        func result(_ tile: SamplerTile?) -> (SamplerArrangement, SamplerTiling)? {
            guard let tile, tile != arrangement.tile, let new = arrangement.with(tile) else { return nil }
            let placed = SamplerTiling(new, tiling.state, in: size)
            return placed.minimum.width <= largest.width && placed.minimum.height <= largest.height ? (new, placed) : nil
        }
        // From each edge, and how much of its band that is.
        let edges = SamplerTileSide.allCases.map { side in
            let distance: CGFloat = switch side {
            case .left: point.x - frame.minX
            case .right: frame.maxX - point.x
            case .top: point.y - frame.minY
            case .bottom: frame.maxY - point.y
            }
            // Between two modules, it's on the edge of one of them.
            return (side: side, distance: max(0, distance), band: min(Self.widestEdge, (side.axis == .row ? frame.width : frame.height) * 0.3))
        }
        let nearest = edges.min { $0.distance / $0.band < $1.distance / $1.band }!
        guard nearest.distance < nearest.band else {
            guard let (new, _) = result(arrangement.tile.swapping(module, other)) else { return nil }
            (self.arrangement, self.frame, self.other) = (new, frame, other)
            return
        }
        func edge(_ frame: CGRect) -> CGFloat {
            switch nearest.side {
            case .left: frame.minX
            case .right: frame.maxX
            case .top: frame.minY
            case .bottom: frame.maxY
            }
        }
        // Those that share this edge, from the window in.
        let rest = arrangement.tile.removing(module)
        var results: [(SamplerArrangement, SamplerTiling)] = []
        for (tile, place) in tiling.tiles where tile.modules.contains(other) && abs(edge(place) - edge(frame)) < 1 {
            guard let new = result(rest?.inserting(module, nearest.side, of: Set(tile.modules).subtracting([module]))), !results.contains(where: { $0.0 == new.0 }) else { continue }
            results.append(new)
        }
        guard !results.isEmpty else { return nil }
        let step = min(Self.step, nearest.band / CGFloat(results.count)), (new, placed) = results[min(results.count - 1, Int(nearest.distance / step))]
        (self.arrangement, self.frame, self.other) = (new, placed.frames[module] ?? frame, nil)
    }
}
