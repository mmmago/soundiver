/// The side of a tile where another one is put.
enum SamplerTileSide: CaseIterable {
    case left, right, top, bottom

    var axis: SamplerTileAxis { self == .left || self == .right ? .row : .column }
    var isBefore: Bool { self == .left || self == .top }
}
