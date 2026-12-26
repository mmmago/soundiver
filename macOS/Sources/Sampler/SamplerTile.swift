/// How the sampler's window is cut: a module, or tiles in a row or in a column. A split has two tiles at least, none of them a split the same way.
indirect enum SamplerTile: Codable, Equatable {
    case module(SamplerModule)
    case split(SamplerTileAxis, [SamplerTile])

    /// The user's own: AMP and PITCH over the modulations and the piano at the left. Beside them, the waveform, what it's played with and the lines. Then the
    /// mixer and the effects. The velocity is hidden.
    static let standard = SamplerTile.split(.column, [
        .split(.row, [
            .split(.column, [.split(.row, [.module(.amp), .module(.pitch)]), .module(.modulations), .module(.keys)]),
            .split(.column, [.module(.waveform), .module(.playback), .module(.lines)]),
        ]),
        .module(.mixer),
        .module(.effects),
    ])

    var modules: [SamplerModule] {
        switch self {
        case .module(let module): [module]
        case .split(_, let tiles): tiles.flatMap(\.modules)
        }
    }

    /// One read from the preferences may be anything.
    var isValid: Bool {
        let modules = modules
        return Set(modules).count == modules.count && modules.contains(.waveform)
    }

    /// Without splits of one tile, nor rows in rows. nil: nothing is left.
    var normalized: SamplerTile? {
        guard case .split(let axis, let tiles) = self else { return self }
        let parts = tiles.compactMap(\.normalized).flatMap { tile in
            if case .split(axis, let inner) = tile { inner } else { [tile] }
        }
        return parts.count > 1 ? .split(axis, parts) : parts.first
    }

    func removing(_ module: SamplerModule) -> SamplerTile? {
        func without(_ tile: SamplerTile) -> SamplerTile? {
            switch tile {
            case .module(let other): other == module ? nil : tile
            case .split(let axis, let tiles): .split(axis, tiles.compactMap(without))
            }
        }
        return without(self)?.normalized
    }

    /// Each in the place of the other.
    func swapping(_ first: SamplerModule, _ second: SamplerModule) -> SamplerTile {
        switch self {
        case .module(first): .module(second)
        case .module(second): .module(first)
        case .module: self
        case .split(let axis, let tiles): .split(axis, tiles.map { $0.swapping(first, second) })
        }
    }

    /// A module that isn't there yet, beside the tile that has exactly these. nil: there's none.
    func inserting(_ module: SamplerModule, _ side: SamplerTileSide, of target: Set<SamplerModule>) -> SamplerTile? {
        func with(_ tile: SamplerTile) -> SamplerTile? {
            if Set(tile.modules) == target { return .split(side.axis, side.isBefore ? [.module(module), tile] : [tile, .module(module)]) }
            guard case .split(let axis, var tiles) = tile else { return nil }
            for index in tiles.indices {
                guard let changed = with(tiles[index]) else { continue }
                tiles[index] = changed
                return .split(axis, tiles)
            }
            return nil
        }
        return with(self)?.normalized
    }

    /// Something is at its left or at its right.
    func isBeside(_ module: SamplerModule) -> Bool {
        guard case .split(let axis, let tiles) = self, let tile = tiles.first(where: { $0.modules.contains(module) }) else { return false }
        return axis == .row || tile.isBeside(module)
    }

    /// These two are right in the same column.
    func hasColumn(with first: SamplerModule, _ second: SamplerModule) -> Bool {
        guard case .split(let axis, let tiles) = self else { return false }
        return axis == .column && tiles.contains(.module(first)) && tiles.contains(.module(second)) || tiles.contains { $0.hasColumn(with: first, second) }
    }
}
