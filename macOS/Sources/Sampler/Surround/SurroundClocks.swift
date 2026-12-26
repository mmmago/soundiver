import Synchronization

/// Where the sources are along their lines, and where the modulations bring their settings, written by the audio thread for the panel. The values of one may be a moment
/// apart: it isn't seen.
final class SurroundClocks: @unchecked Sendable {
    private let values: UnsafeMutablePointer<Atomic<UInt64>>
    private let places: UnsafeMutablePointer<Atomic<UInt64>>
    private static let placeCount = SurroundSourceID.count * SurroundParameter.count

    init() {
        values = .allocate(capacity: 2 * SurroundSourceID.count)
        for index in 0..<2 * SurroundSourceID.count { (values + index).initialize(to: Atomic(0)) }
        places = .allocate(capacity: Self.placeCount)
        for index in 0..<Self.placeCount { (places + index).initialize(to: Atomic(Double.nan.bitPattern)) }
    }

    deinit {
        values.deinitialize(count: 2 * SurroundSourceID.count)
        values.deallocate()
        places.deinitialize(count: Self.placeCount)
        places.deallocate()
    }

    /// Where a setting of a source is moved, on its travel. NaN: it isn't.
    subscript(index: Int, parameter: Int) -> Double {
        get { Double(bitPattern: places[index * SurroundParameter.count + parameter].load(ordering: .relaxed)) }
        set { places[index * SurroundParameter.count + parameter].store(newValue.bitPattern, ordering: .relaxed) }
    }

    /// The source as it's heard now.
    func mover(of source: SurroundSource, at index: Int) -> SurroundMover {
        var mover = SurroundMover(source)
        for parameter in SurroundParameter.allCases {
            let place = self[index, parameter.rawValue]
            if !place.isNaN { mover.move(parameter, to: place) }
        }
        return mover
    }

    /// The line that it goes along now.
    func table(of source: SurroundSource, at index: Int) -> SurroundTable? {
        let place = self[index, SurroundParameter.line.rawValue]
        guard !place.isNaN else { return source.path?.table }
        let line = SamplerParameter.choice(place, of: SurroundPreset.allCases.count + 1)
        if line > 0 { return SurroundPreset.allCases[line - 1].table }
        if case .drawn(let table)? = source.path { return table }
        return nil
    }

    /// Something moves it.
    func isMoved(_ index: Int) -> Bool { SurroundParameter.allCases.contains { !self[index, $0.rawValue].isNaN } }

    subscript(index: Int) -> SurroundMover.Clock {
        get { .init(cycles: Double(bitPattern: values[2 * index].load(ordering: .relaxed)), turns: Double(bitPattern: values[2 * index + 1].load(ordering: .relaxed))) }
        set {
            values[2 * index].store(newValue.cycles.bitPattern, ordering: .relaxed)
            values[2 * index + 1].store(newValue.turns.bitPattern, ordering: .relaxed)
        }
    }
}
