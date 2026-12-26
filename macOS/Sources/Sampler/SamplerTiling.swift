import Foundation

/// The frames of the modules in a window of a given size. The widths come first, since a height may depend on them. Each module gets the size it was given;
/// what is left goes to those that stretch the most, which are also the first to give way in a smaller window.
struct SamplerTiling {
    static let rowSpacing: CGFloat = 10, columnSpacing: CGFloat = 8

    let arrangement: SamplerArrangement
    let state: SamplerModuleState
    /// What is shown of the arrangement.
    let tile: SamplerTile
    private(set) var frames: [SamplerModule: CGRect] = [:]
    /// Every tile, those that hold others before them.
    private(set) var tiles: [(tile: SamplerTile, frame: CGRect)] = []
    private(set) var bars: [SamplerTileBar] = []
    /// The narrowest that everything fits in, and the height it then needs: less in a wider window, but the height of the window can't depend on its width.
    private(set) var minimum = CGSize.zero
    private var widths: [SamplerModule: CGFloat] = [:]

    init(_ arrangement: SamplerArrangement, _ state: SamplerModuleState) {
        self.arrangement = arrangement
        self.state = state
        // The list of modulations takes the place of the piano and of its settings, when they're together.
        let isMerged = state.showsModulations && !state.isArranging && arrangement.tile.hasColumn(with: .keys, .velocity)
        tile = isMerged ? arrangement.tile.removing(.velocity) ?? arrangement.tile : arrangement.tile
        minimum = CGSize(width: minimumWidth(tile), height: minimumHeight(tile))
    }

    /// Never smaller than `minimum`.
    init(_ arrangement: SamplerArrangement, _ state: SamplerModuleState, in size: CGSize) {
        self.init(arrangement, state)
        let size = CGSize(width: max(size.width, minimum.width).rounded(.down), height: max(size.height, minimum.height).rounded(.down))
        measure(tile, width: size.width)
        place(tile, in: CGRect(origin: .zero, size: size))
    }

    func spec(_ module: SamplerModule) -> SamplerModuleSpec { SamplerModuleSpec(module: module, state: state, isAtSide: tile.isBeside(module)) }

    private static func spacing(_ axis: SamplerTileAxis) -> CGFloat { axis == .row ? rowSpacing : columnSpacing }

    /// Of a split: added along it, the largest across it.
    private func combine(_ tile: SamplerTile, along axis: SamplerTileAxis, _ length: (SamplerTile) -> CGFloat) -> CGFloat {
        guard case .split(let own, let tiles) = tile else { return length(tile) }
        let lengths = tiles.map { combine($0, along: axis, length) }
        return own == axis ? lengths.reduce(0, +) + CGFloat(lengths.count - 1) * Self.spacing(axis) : lengths.max() ?? 0
    }

    // MARK: Widths

    private func minimumWidth(_ tile: SamplerTile) -> CGFloat { combine(tile, along: .row) { spec($0.modules[0]).minimumWidth } }

    private func ownWidth(_ tile: SamplerTile) -> CGFloat {
        combine(tile, along: .row) {
            let module = $0.modules[0], spec = spec(module)
            return max(spec.minimumWidth, arrangement.sizes[module]?.width.map { CGFloat($0) } ?? spec.standardWidth)
        }
    }

    private func widthPart(_ tile: SamplerTile) -> Part {
        Part(minimum: minimumWidth(tile), own: ownWidth(tile), stretch: tile.modules.map { spec($0).widthStretch }.max() ?? 0)
    }

    private mutating func measure(_ tile: SamplerTile, width: CGFloat) {
        switch tile {
        case .module(let module): widths[module] = width
        case .split(.column, let tiles): for tile in tiles { measure(tile, width: width) }
        case .split(.row, let tiles): for (tile, width) in zip(tiles, share(width, .row, tiles)) { measure(tile, width: width) }
        }
    }

    // MARK: Heights

    /// Before it's measured, as high as it could need to be: at its narrowest.
    private func width(_ module: SamplerModule) -> CGFloat { widths[module] ?? spec(module).minimumWidth }

    private func minimumHeight(_ tile: SamplerTile) -> CGFloat {
        combine(tile, along: .column) { spec($0.modules[0]).minimumHeight(width: width($0.modules[0])) }
    }

    private func ownHeight(_ tile: SamplerTile) -> CGFloat {
        combine(tile, along: .column) {
            let module = $0.modules[0], spec = spec(module), minimum = spec.minimumHeight(width: width(module))
            if spec.isHeightFixed { return minimum }
            return max(minimum, arrangement.sizes[module]?.height.map { CGFloat($0) } ?? spec.standardHeight(width: width(module)))
        }
    }

    private func heightPart(_ tile: SamplerTile) -> Part {
        Part(minimum: minimumHeight(tile), own: ownHeight(tile), stretch: tile.modules.map { spec($0).heightStretch }.max() ?? 0)
    }

    // MARK: Sharing

    private struct Part {
        var minimum: CGFloat, own: CGFloat
        var stretch: Int
    }

    private func parts(_ axis: SamplerTileAxis, _ tiles: [SamplerTile]) -> [Part] { tiles.map(axis == .row ? widthPart : heightPart) }

    /// The lengths of the tiles of a split.
    private func share(_ length: CGFloat, _ axis: SamplerTileAxis, _ tiles: [SamplerTile]) -> [CGFloat] {
        Self.share(length - CGFloat(tiles.count - 1) * Self.spacing(axis), among: parts(axis, tiles))
    }

    private static func share(_ length: CGFloat, among parts: [Part]) -> [CGFloat] {
        var lengths = parts.map(\.own)
        var rest = length - lengths.reduce(0, +)
        if rest > 0, let top = parts.map(\.stretch).max(), top > 0 {
            // In proportion to their own, so that they stay as they were to each other.
            let taking = parts.indices.filter { parts[$0].stretch == top }, sum = taking.reduce(0) { $0 + parts[$1].own }
            for index in taking { lengths[index] += rest * (sum > 0 ? parts[index].own / sum : 1 / CGFloat(taking.count)) }
        }
        for stretch in Set(parts.map(\.stretch)).sorted(by: >) where rest < 0 {
            let giving = parts.indices.filter { parts[$0].stretch == stretch }, room = giving.reduce(0) { $0 + parts[$1].own - parts[$1].minimum }
            guard room > 0 else { continue }
            let given = min(room, -rest)
            for index in giving { lengths[index] -= given * (parts[index].own - parts[index].minimum) / room }
            rest += given
        }
        // Whole points, whose sum is right.
        var exact: CGFloat = 0, end: CGFloat = 0
        return lengths.map {
            exact += $0
            let start = end
            end = exact.rounded()
            return end - start
        }
    }

    private mutating func place(_ tile: SamplerTile, in frame: CGRect) {
        tiles.append((tile, frame))
        guard case .split(let axis, let children) = tile else {
            frames[tile.modules[0]] = frame
            return
        }
        let isRow = axis == .row, spacing = Self.spacing(axis), parts = parts(axis, children), lengths = share(isRow ? frame.width : frame.height, axis, children)
        let isFixed = parts.map { !isRow && $0.stretch == 0 }
        var start = isRow ? frame.minX : frame.minY
        for (index, child) in children.enumerated() {
            place(child, in: isRow ? CGRect(x: start, y: frame.minY, width: lengths[index], height: frame.height) : CGRect(x: frame.minX, y: start, width: frame.width, height: lengths[index]))
            start += lengths[index]
            if index + 1 < children.count, let before = (0...index).last(where: { !isFixed[$0] }), let after = (index + 1..<children.count).first(where: { !isFixed[$0] }) {
                bars.append(SamplerTileBar(axis: axis, tiles: children, lengths: lengths, minimums: parts.map(\.minimum), isFixed: isFixed, place: index, before: before, after: after,
                                           frame: isRow ? CGRect(x: start, y: frame.minY, width: spacing, height: frame.height) : CGRect(x: frame.minX, y: start, width: frame.width, height: spacing)))
            }
            start += spacing
        }
    }

    // MARK: Resizing

    /// The arrangement once a bar of this tiling is moved. Every tile of its split keeps the length it has on screen, so that the bar follows the mouse.
    func moving(_ bar: SamplerTileBar, by distance: CGFloat) -> SamplerArrangement {
        let least = bar.minimums[bar.before] - bar.lengths[bar.before], most = bar.lengths[bar.after] - bar.minimums[bar.after]
        let moved = distance.clamped(min(0, least), max(0, most)).rounded()
        var lengths = bar.lengths, result = arrangement
        lengths[bar.before] += moved
        lengths[bar.after] -= moved
        for (index, tile) in bar.tiles.enumerated() where !bar.isFixed[index] { give(lengths[index], to: tile, bar.axis, in: &result) }
        return result
    }

    /// The arrangement once the tiles on both sides of a bar have their standard size again.
    func resetting(_ bar: SamplerTileBar) -> SamplerArrangement {
        var result = arrangement
        for module in [bar.before, bar.after].flatMap({ bar.tiles[$0].modules }) {
            if bar.axis == .row { result.sizes[module]?.width = nil } else { result.sizes[module]?.height = nil }
        }
        return result
    }

    private func give(_ length: CGFloat, to tile: SamplerTile, _ axis: SamplerTileAxis, in result: inout SamplerArrangement) {
        switch tile {
        // The piano is only a part of what the modulations take: they aren't its own size.
        case .module(.keys) where axis == .column && self.tile != arrangement.tile:
            var whole = SamplerTiling(arrangement, SamplerModuleState())
            whole.widths = widths
            whole.widths[.velocity] = widths[.keys]
            whole.give(length, to: .split(.column, [.module(.keys), .module(.velocity)]), axis, in: &result)
        case .module(let module):
            if axis == .row { result.sizes[module, default: .init()].width = Double(length) }
            else if !spec(module).isHeightFixed { result.sizes[module, default: .init()].height = Double(length) }
        case .split(axis, let tiles):
            for (tile, length) in zip(tiles, share(length, axis, tiles)) { give(length, to: tile, axis, in: &result) }
        case .split(_, let tiles):
            for tile in tiles { give(length, to: tile, axis, in: &result) }
        }
    }
}
