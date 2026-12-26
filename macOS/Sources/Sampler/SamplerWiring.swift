import Foundation

/// What the modulations move outside of the notes: the gain, fader, pan, mute and solo of a track or of the master, the sources in the room, and the parameters of the plugins, as
/// the audio thread reads them. It never changes; whoever hands its `reader` over keeps it alive, like the sounds.
final class SamplerWiring: @unchecked Sendable {
    /// `own`: where the control is set, on its travel.
    struct Strip: Equatable {
        let routes: [SamplerRoute], strip: Int, parameter: SamplerParameter
        var own = 0.0
    }

    struct Plugin: Equatable {
        let routes: [SamplerRoute], strip: Int, processor: ObjectIdentifier, parameter: EffectParameter.Travel
        var own = 0.0
    }

    /// `source`: its place among all of them (`SurroundSourceID.index`).
    struct Source: Equatable {
        let routes: [SamplerRoute], source: Int, parameter: SurroundParameter
        var own = 0.0
    }

    /// One of them for the audio thread: `routes` are pointers.
    struct Wire<Control> {
        let routes: UnsafeBufferPointer<SamplerRoute>
        let strip: Int
        let control: Control
        let own: Double
    }

    struct Processor {
        let id: ObjectIdentifier, parameter: EffectParameter.Travel
    }

    /// Only pointers. By itself, nothing is moved.
    struct Reader {
        fileprivate(set) var strips = UnsafeBufferPointer<Wire<SamplerParameter>>(start: nil, count: 0)
        fileprivate(set) var plugins = UnsafeBufferPointer<Wire<Processor>>(start: nil, count: 0)
        /// `strip`: which source.
        fileprivate(set) var sources = UnsafeBufferPointer<Wire<SurroundParameter>>(start: nil, count: 0)
        var isEmpty: Bool { strips.isEmpty && plugins.isEmpty && sources.isEmpty }
    }

    let reader: Reader
    private let routes: UnsafeMutableBufferPointer<SamplerRoute>

    init(strips: [Strip], plugins: [Plugin], sources: [Source] = []) {
        let routes = UnsafeMutableBufferPointer<SamplerRoute>.allocate(capacity: (strips.map(\.routes) + plugins.map(\.routes) + sources.map(\.routes)).reduce(0) { $0 + $1.count })
        var next = 0
        func store(_ values: [SamplerRoute]) -> UnsafeBufferPointer<SamplerRoute> {
            for (index, value) in values.enumerated() { routes.initializeElement(at: next + index, to: value) }
            defer { next += values.count }
            return UnsafeBufferPointer(rebasing: routes[next..<next + values.count])
        }
        func store<Value>(_ values: [Value]) -> UnsafeBufferPointer<Value> {
            let buffer = UnsafeMutableBufferPointer<Value>.allocate(capacity: values.count)
            _ = buffer.initialize(from: values)
            return UnsafeBufferPointer(buffer)
        }
        self.routes = routes
        reader = Reader(strips: store(strips.map { Wire(routes: store($0.routes), strip: $0.strip, control: $0.parameter, own: $0.own) }),
                        plugins: store(plugins.map { Wire(routes: store($0.routes), strip: $0.strip, control: Processor(id: $0.processor, parameter: $0.parameter), own: $0.own) }),
                        sources: store(sources.map { Wire(routes: store($0.routes), strip: $0.source, control: $0.parameter, own: $0.own) }))
    }

    // Plain values.
    deinit {
        reader.strips.deallocate()
        reader.plugins.deallocate()
        reader.sources.deallocate()
        routes.deallocate()
    }
}
