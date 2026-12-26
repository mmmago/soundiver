import Synchronization

/// What comes from outside of the sampler and moves its controls: MIDI, the mouse, the plugins' settings. From 0 to 1, written by the main thread, read by the
/// audio thread, which goes from one value to the next without a jump.
final class SamplerInputs: @unchecked Sendable {
    static let mouseX = 130, mouseY = 131
    private static let keys = 132, plugins = 260
    static let mostPlugins = 64
    private static let count = plugins + mostPlugins

    private let values: UnsafeMutablePointer<Atomic<UInt32>>

    init() {
        values = .allocate(capacity: Self.count)
        for index in 0..<Self.count { (values + index).initialize(to: Atomic(Float(0).bitPattern)) }
        // Where they are until they're moved.
        for (source, value) in [(SamplerMIDISource.bend, 0.5), (.controller(8), 0.5), (.controller(10), 0.5), (.controller(7), 1), (.controller(11), 1)] { self[Self.place(of: source)!] = value }
    }

    deinit {
        values.deinitialize(count: Self.count)
        values.deallocate()
    }

    subscript(place: Int) -> Double {
        get { Double(Float(bitPattern: values[place].load(ordering: .relaxed))) }
        set { values[place].store(Float(newValue.clamped(0, 1)).bitPattern, ordering: .relaxed) }
    }

    /// nil: each key has its own, see `place(ofKey:)`.
    static func place(of source: SamplerMIDISource) -> Int? {
        switch source {
        case .controller(let number): number.clamped(0, 127)
        case .bend: 128
        case .pressure: 129
        case .keyPressure: nil
        }
    }

    static func place(ofKey note: Int) -> Int { keys + note.clamped(0, 127) }
    static func place(ofPlugin index: Int) -> Int { plugins + index }
}
