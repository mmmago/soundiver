/// How the LFOs of a track are set, and what its modulations move in its notes, as the audio thread reads them. It never changes; whoever hands its
/// `reader` over keeps it alive, like the sounds. A set of slots has a bit for each (`SamplerSource`).
final class SamplerTrackWiring: @unchecked Sendable {
    fileprivate struct Span {
        var start: UInt16 = 0, count: UInt16 = 0
    }

    /// One for each parameter, then the four of each LFO (`Reader.mover`).
    private static let spanCount = 64 + 32

    /// Only plain values and pointers. By itself, nothing is moved.
    struct Reader {
        /// `SamplerLFO.count` of them, or none.
        fileprivate var waves: UnsafePointer<SamplerLFO.Wave>?
        /// The slots after the LFOs' and the ENVs'.
        fileprivate(set) var feeds = UnsafeBufferPointer<SamplerFeed>(start: nil, count: 0)
        fileprivate var routes: UnsafePointer<SamplerRoute>?
        /// Those that move each `SamplerParameter`, then the rate, the low end, the high end and the shape of each LFO.
        fileprivate var spans: UnsafePointer<Span>?
        /// Where each control is set, on its travel: the same as `spans`.
        fileprivate var places: UnsafePointer<Double>?
        /// All that is moved in the notes, a bit per `SamplerParameter`.
        fileprivate var moved: UInt64 = 0
        /// The slots that move something, here or elsewhere, and among them those that each note needs.
        fileprivate(set) var used: UInt64 = 0
        fileprivate(set) var usedByNotes: UInt64 = 0
        /// Those that only run while something plays.
        fileprivate(set) var ofNotes = SamplerLFOState.envs
        fileprivate(set) var movesLFOs = false

        /// One of them moves something, here or elsewhere.
        var isUsed: Bool { used != 0 }
        /// Something else than an LFO does.
        var usesOthers: Bool { used & ~SamplerLFOState.lfos != 0 }
        var usesENVs: Bool { used & SamplerLFOState.envs != 0 }
        /// Something that is followed while a note plays.
        var movesNotes: Bool { usedByNotes != 0 }
        func moves(_ bits: UInt64) -> Bool { moved & bits != 0 }

        @inline(__always)
        func wave(_ index: Int) -> SamplerLFO.Wave { waves.map { $0[index] } ?? SamplerLFO.Wave() }

        /// What moves a setting of an LFO.
        @inline(__always)
        private func mover(_ place: Int) -> Span { spans.map { $0[64 + place] } ?? Span() }

        func own(_ parameter: SamplerParameter) -> Double { places.map { $0[parameter.rawValue] } ?? 0 }

        /// Where a control goes, from what is in the slots. nil: nothing that runs moves it. Several: the mean of them.
        @inline(__always)
        func value(of parameter: SamplerParameter, _ state: SamplerLFOState, own: Double? = nil) -> Double? {
            guard let spans, moves(parameter.bit) else { return nil }
            return value(spans[parameter.rawValue], state, own: own ?? self.own(parameter))
        }

        /// The same for a setting of an LFO.
        @inline(__always)
        func value(ofLFO index: Int, _ place: Int, _ state: SamplerLFOState) -> Double? {
            let place = index * 4 + place, mover = mover(place)
            guard mover.count > 0 else { return nil }
            return value(mover, state, own: places.map { $0[64 + place] } ?? 0)
        }

        func own(ofLFO index: Int, _ place: Int) -> Double { places.map { $0[64 + index * 4 + place] } ?? 0 }

        func isMoved(_ lfo: Int) -> Bool { movesLFOs && (0..<4).contains { mover(lfo * 4 + $0).count > 0 } }

        @inline(__always)
        private func value(_ span: Span, _ state: SamplerLFOState, own: Double) -> Double? {
            guard let routes else { return nil }
            var sum = 0.0, count = 0.0
            for index in Int(span.start)..<Int(span.start) + Int(span.count) {
                let route = routes[index]
                guard state.isRunning(route.slot, self) else { continue }
                sum += route.value(state[route.slot], own: own)
                count += 1
            }
            return count > 0 ? sum / count : nil
        }
    }

    private(set) var reader = Reader()
    private let feeds: UnsafeMutableBufferPointer<SamplerFeed>, routes: UnsafeMutableBufferPointer<SamplerRoute>, own: UnsafeMutableBufferPointer<Double>
    private let waves: UnsafeMutablePointer<SamplerLFO.Wave>, spans: UnsafeMutablePointer<Span>

    /// `feed`: how a source is read. nil: it has nothing to give, its slot stays where it is.
    init(_ track: SamplerTrack, _ patch: SamplerPatch, feed: (SamplerSource) -> SamplerFeed?) {
        let index = track.id, isPatched = patch.extras.indices.contains(index)
        var routes: [SamplerRoute] = []
        waves = .allocate(capacity: SamplerLFO.count)
        waves.initialize(repeating: SamplerLFO.Wave(), count: SamplerLFO.count)
        spans = .allocate(capacity: Self.spanCount)
        spans.initialize(repeating: Span(), count: Self.spanCount)
        for lfo in track.lfos.prefix(SamplerLFO.count).indices { waves[lfo] = track.lfos[lfo].wave(lfo, ofTrack: index) }
        if isPatched {
            for lfo in 0..<SamplerLFO.count { waves[lfo].isRanged = patch.movedRanges[index] & 1 << UInt64(lfo) != 0 }
            for target in patch.targets {
                let span = Span(start: UInt16(routes.count), count: UInt16(patch.routes[target]!.count))
                switch target {
                case .parameter(let parameter, index) where !parameter.isOfStrip:
                    spans[parameter.rawValue] = span
                    reader.moved |= parameter.bit
                case .lfo(let lfo, let parameter, index):
                    guard let place = parameter.placeInLFO else { continue }
                    spans[64 + lfo * 4 + place] = span
                    reader.movesLFOs = true
                default: continue
                }
                routes += patch.routes[target]!
            }
            reader.used = patch.used[index]
            reader.ofNotes = patch.ofNotes(index)
        }
        feeds = .allocate(capacity: isPatched ? patch.extras[index].count : 0)
        if isPatched { _ = feeds.initialize(from: patch.extras[index].map { feed($0) ?? .constant }) }
        self.routes = .allocate(capacity: routes.count)
        _ = self.routes.initialize(from: routes)
        own = .allocate(capacity: Self.spanCount)
        own.initialize(repeating: 0)
        for parameter in SamplerParameter.allCases where parameter.placeInLFO == nil { own[parameter.rawValue] = track.position(of: parameter) }
        for lfo in track.lfos.prefix(SamplerLFO.count).indices {
            for (place, parameter) in SamplerParameter.ofLFO.enumerated() { own[64 + lfo * 4 + place] = track.position(ofLFO: lfo, parameter) }
        }
        reader.waves = UnsafePointer(waves)
        reader.spans = UnsafePointer(spans)
        reader.feeds = UnsafeBufferPointer(feeds)
        reader.routes = UnsafePointer(self.routes.baseAddress)
        reader.places = UnsafePointer(own.baseAddress)
        func slots(_ span: Span) -> UInt64 { routes[Int(span.start)..<Int(span.start) + Int(span.count)].reduce(0) { $0 | 1 << UInt64($1.slot) } }
        for parameter in SamplerParameter.allCases where parameter.bit & Self.ofNotes != 0 { reader.usedByNotes |= slots(spans[parameter.rawValue]) }
        // And those that move them, however far.
        for _ in 0..<SamplerLFO.count {
            for lfo in 0..<SamplerLFO.count where reader.usedByNotes & 1 << UInt64(lfo) != 0 {
                for place in 0..<4 { reader.usedByNotes |= slots(spans[64 + lfo * 4 + place]) }
            }
        }
    }

    // Plain values.
    deinit {
        feeds.deallocate()
        routes.deallocate()
        own.deallocate()
        waves.deallocate()
        spans.deallocate()
    }

    private static let ofNotes = SamplerParameter.bits(.ampLine ... .grainSpread)
    static let tuning = SamplerParameter.bits(.octave ... .cents)
    static let envelope = SamplerParameter.bits(.attack ... .release)
    static let loop = SamplerParameter.bits(.loop ... .crossfade)
    static let grain = SamplerParameter.bits(.grain ... .grainSpread)
    static let edges = SamplerParameter.bits(.start ... .fadeOut)
}
