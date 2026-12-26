import AppKit

/// Moves the controls on screen that the modulations move, as the audio thread moves them (`SamplerLFOTrace`): the LFOs always, the ENVs and what
/// is in the notes while the sampler is heard. The waveform's display link runs it (`tick`).
///
/// What a control shows is where it was during a short time, like a picture on film: a slow one is sharp. The faster it goes back and forth, the longer
/// that time, up to a quarter of a second: it's then a steady blur, never a flutter.
@MainActor
final class SamplerMotion {
    private static let shortest = 0.03, longest = 0.25
    /// How many times it goes across what it covers in the longest time: up to the first, it's followed; from the second on, it's all a blur.
    private static let slowPasses = 2.0, fastPasses = 6.0
    /// How long a control takes to go back to its own setting.
    private static let returnTime = 0.25
    /// Behind what was last written: the audio thread writes several steps at once.
    private static let margin = 0.012

    private struct Key: Hashable {
        let routes: [SamplerRoute]
        /// Where it's set, when that counts.
        let own: Double
        let isFree: Bool
        let steps: SamplerParameter.Steps
    }

    private struct Follower {
        weak var view: NSView?
        var target: SamplerTarget
        var moved: (ControlMotion?) -> Void
        var last: ControlMotion?
        var returnedAt: Double?
    }

    private struct Place: Hashable {
        let view: ObjectIdentifier
        let part: Int
    }

    private let trace: SamplerLFOTrace
    private var followers: [Place: Follower] = [:]
    /// What moves each control, as on the audio thread.
    private var routes: [SamplerTarget: [SamplerRoute]] = [:]
    /// The slots of each track that only run while something plays.
    private var ofNotes: [UInt64] = []
    private var strips: [SamplerTrack] = []
    private var room = SurroundState()
    /// The step of the trace that is shown, which goes with the time and not by blocks.
    private var head = 0.0
    private var lastTime: Double?
    /// A blur hardly changes: every other time is enough.
    private var isOdd = false
    /// How long what is shown of each lasts, which changes little by little.
    private var windows: [Key: Double] = [:]

    /// Shows a place on the travel of a plugin's setting in its window. nil when it isn't open.
    var pluginWindow: (SamplerTarget) -> ((Double) -> Void)? = { _ in nil }

    /// Where a setting of a plugin was before it was moved, on its travel.
    var pluginPosition: (SamplerTarget) -> Double? = { _ in nil }

    init(trace: SamplerLFOTrace) { self.trace = trace }

    /// None is on its way any more.
    var isSettled: Bool { followers.values.allSatisfy { $0.last == nil || $0.view == nil } }

    /// `moved` is told where to draw the control, and nil for where it's set. `part`: when a view has several.
    func follow(_ target: SamplerTarget, by view: NSView, part: Int = 0, _ moved: @escaping (ControlMotion?) -> Void) {
        let place = Place(view: ObjectIdentifier(view), part: part)
        if var follower = followers[place], follower.view === view, follower.target == target {
            follower.moved = moved
            followers[place] = follower
        } else {
            followers[place] = Follower(view: view, target: target, moved: moved)
            moved(nil)
        }
    }

    /// Something moves whether a note plays or not, as an LFO does.
    var movesWithoutNotes: Bool { routes.values.contains { $0.contains { ofNotes[$0.track] & 1 << UInt64($0.slot) == 0 } } }

    /// It shows something else.
    func unfollow(_ view: NSView, part: Int = 0) { followers[Place(view: ObjectIdentifier(view), part: part)] = nil }

    func setTracks(_ tracks: [SamplerTrack], master: SamplerTrack? = nil, room: SurroundState = .init()) {
        let patch = SamplerPatch(tracks, room: room)
        self.room = room
        routes = patch.routes
        ofNotes = tracks.indices.map(patch.ofNotes)
        strips = tracks + [master].compactMap(\.self)
    }

    /// `time`: of the display, in seconds. `isMoving`: an LFO is wired, or the sampler is heard (the ENVs).
    func tick(at time: Double, isMoving: Bool) {
        let elapsed = lastTime.map { time - $0 } ?? 0
        lastTime = isMoving ? time : nil
        isOdd.toggle()
        if isMoving { advance(elapsed) } else { windows = [:] }
        var shown: [Key: ControlMotion?] = [:]
        // The plugins draw one place: that of the LFO, or the middle of the blur.
        if isMoving, isOdd {
            for case .plugin(let slot, let strip, let parameter) in routes.keys {
                let target = SamplerTarget.plugin(slot: slot, strip: strip, parameter: parameter)
                guard let show = pluginWindow(target), let key = key(of: target) else { continue }
                let motion = shown[key] ?? self.motion(key, elapsed: elapsed)
                shown[key] = .some(motion)
                if let motion { show(Double(motion.mean)) }
            }
        }
        for (place, follower) in followers {
            guard follower.view != nil else {
                followers[place] = nil
                continue
            }
            var motion: ControlMotion?
            if isMoving, let key = key(of: follower.target) {
                motion = shown[key] ?? {
                    let motion = self.motion(key, elapsed: elapsed)
                    shown[key] = .some(motion)
                    return motion
                }()
            }
            if motion == nil, var last = follower.last {
                let start = follower.returnedAt ?? time, progress = min(1, (time - start) / Self.returnTime)
                followers[place]!.returnedAt = start
                last.rest = 1 - pow(1 - progress, 3)
                followers[place]!.last = progress < 1 ? follower.last : nil
                follower.moved(progress < 1 ? last : nil)
            } else if isOdd, follower.returnedAt == nil, let motion, let last = follower.last, motion.places.count > 1, last.places.count > 1 {
                continue
            } else if motion != follower.last {
                followers[place]!.returnedAt = nil
                followers[place]!.last = motion
                follower.moved(motion)
            } else if follower.returnedAt != nil {
                followers[place]!.returnedAt = nil
                follower.moved(motion)
            }
        }
    }

    private func key(of target: SamplerTarget) -> Key? {
        var target = target
        // A whole track with several channels: the first one speaks for all.
        if case .source(let parameter, let source) = target, source.side == .mono, routes[target] == nil,
           let first = SurroundSourceID.Side.allCases.lazy.map({ SamplerTarget.source(parameter, .init(track: source.track, side: $0)) }).first(where: { routes[$0] != nil }) { target = first }
        guard let routes = routes[target] else { return nil }
        // Its own setting only counts for what doesn't go all the way.
        let own = routes.allSatisfy { $0.amount == 1 } ? 0 : position(of: target)
        if case .source(let parameter, _) = target { return Key(routes: routes, own: own, isFree: false, steps: parameter.steps) }
        guard case .parameter(let parameter, _) = target else { return Key(routes: routes, own: own, isFree: false, steps: .none) }
        return Key(routes: routes, own: own, isFree: parameter.isReadAtStart, steps: parameter.steps)
    }

    private func position(of target: SamplerTarget) -> Double {
        switch target {
        case .parameter(let parameter, let strip): strips.indices.contains(strip) ? strips[strip].position(of: parameter) : 0
        case .lfo(let lfo, let parameter, let strip): strips.indices.contains(strip) ? strips[strip].position(ofLFO: lfo, parameter) : 0
        case .source(let parameter, let source): room[source].position(of: parameter)
        case .plugin: pluginPosition(target) ?? 0
        }
    }

    /// Goes with the time, and little by little to right behind what is written.
    private func advance(_ elapsed: Double) {
        let written = Double(trace.written), aim = written - Self.margin / trace.interval
        head += elapsed / trace.interval
        if abs(aim - head) * trace.interval > 0.2 { head = aim } else { head += (aim - head) * 0.1 }
        head = min(head, written - 1)
    }

    /// From the step shown back, the mean of what moves it, as it's taken. Empty when none runs.
    private func values(_ key: Key) -> [Double] {
        let places = key.routes.map { SamplerLFOTrace.place($0.slot, ofTrack: $0.track, isFree: key.isFree) }
        var result: [Double] = []
        let last = Int(head), count = min(Int(Self.longest / trace.interval), SamplerLFOTrace.length / 2)
        for step in stride(from: last, to: max(-1, last - count), by: -1) {
            var sum = 0.0, running = 0.0
            for (route, place) in zip(key.routes, places) {
                let value = trace.value(step, at: place)
                if !value.isNaN { (sum, running) = (sum + route.value(Double(value), own: key.own), running + 1) }
            }
            guard running > 0 else { break }
            result.append(key.steps.taken(sum / running))
        }
        return result
    }

    private func motion(_ key: Key, elapsed: Double) -> ControlMotion? {
        let values = values(key)
        guard let low = values.min(), let high = values.max() else { return nil }
        // How often it goes back and forth.
        let covered = high - low, way = zip(values, values.dropFirst()).reduce(0) { $0 + abs($1.0 - $1.1) }
        let speed = covered > 0.001 ? ((way / covered - Self.slowPasses) / (Self.fastPasses - Self.slowPasses)).clamped(0, 1) : 0
        let aim = Self.shortest + (Self.longest - Self.shortest) * speed * speed * (3 - 2 * speed)
        let window = windows[key].map { $0 + (aim - $0) * min(1, elapsed / 0.08) } ?? aim
        windows[key] = window
        // Slow: followed, one place.
        let isFollowed = window < Self.shortest * 1.1
        // The middle of that time counts the most: nothing comes in or goes out at once.
        let first = head - Double(Int(head))
        var lately: [(value: Double, weight: Double)] = []
        for (index, value) in values.enumerated() {
            let age = (Double(index) + first) * trace.interval / window
            guard age < 1 else { break }
            lately.append((value, 0.5 - 0.5 * cos(2 * .pi * age) + 1e-6))
        }
        let total = lately.reduce(0) { $0 + $1.weight }
        guard total > 0, let nearest = lately.map(\.value).min(), let farthest = lately.map(\.value).max() else { return nil }
        if isFollowed || farthest - nearest < 0.02 { return ControlMotion(places: [.init(position: lately.reduce(0) { $0 + $1.value * $1.weight } / total, weight: 1)]) }
        // As many places whatever it covers: just as smooth.
        var weights = [Double](repeating: 0, count: ControlMotion.most), sums = weights
        let size = (farthest - nearest) / Double(ControlMotion.most)
        for (index, (value, weight)) in lately.enumerated() {
            // From one step to the next, it goes through what is between them, unless it's a control that jumps.
            let next = key.steps == .none && index + 1 < lately.count ? lately[index + 1].value : value
            let low = min(value, next), high = max(value, next)
            let first = min(ControlMotion.most - 1, Int((low - nearest) / size)), last = min(ControlMotion.most - 1, Int((high - nearest) / size))
            for bin in first...last {
                let from = max(low, nearest + Double(bin) * size), to = min(high, nearest + Double(bin + 1) * size)
                let share = first == last ? weight : weight * max(0, to - from) / (high - low)
                weights[bin] += share
                sums[bin] += share * (first == last ? value : (from + to) / 2)
            }
        }
        // Not where it only jumps over, as a square does.
        let least = 0.04 * weights.max()!
        return ControlMotion(places: zip(sums, weights).compactMap { sum, weight in weight > least ? .init(position: sum / weight, weight: weight / total) : nil })
    }
}
