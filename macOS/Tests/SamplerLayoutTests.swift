import Foundation
import Testing
@testable import Soundiver

/// Where the modules of the sampler go, without a window.
@MainActor @Suite struct SamplerLayoutTests {
    private let size = CGSize(width: 1160, height: 800), large = CGSize(width: 1700, height: 1100)

    /// Always true, whatever the arrangement: everything is in the window, large enough, and over nothing else.
    private func check(_ arrangement: SamplerArrangement, _ state: SamplerModuleState = .init(), in size: CGSize, _ comment: Comment? = nil) {
        let tiling = SamplerTiling(arrangement, state, in: size), least = tiling.minimum
        let window = CGRect(x: 0, y: 0, width: max(size.width, least.width), height: max(size.height, least.height)), frames = tiling.frames
        #expect(Set(frames.keys) == Set(tiling.tile.modules) && arrangement.tile.isValid && arrangement.tile.normalized == arrangement.tile, comment)
        for (module, frame) in frames {
            let spec = tiling.spec(module)
            #expect(window.contains(frame) && frame.width >= spec.minimumWidth - 1 && frame.height >= spec.minimumHeight(width: frame.width) - 1, "\(module) \(frame) in \(window)")
            #expect(frame == frame.integral, "\(module) \(frame)")
            for (other, place) in frames where other != module { #expect(!frame.intersects(place), "\(module) \(frame) over \(other) \(place)") }
        }
    }

    /// The user's own layout, in their window: the sizes are those that they gave.
    @Test func startsAsTheUserHadIt() throws {
        let size = CGSize(width: 1200, height: 807), tiling = SamplerTiling(SamplerArrangement(), .init(), in: size), frames = tiling.frames
        check(SamplerArrangement(), in: size)
        #expect(SamplerArrangement().hiddenModules == [.velocity])
        #expect(frames[.amp] == CGRect(x: 0, y: 0, width: 121, height: 256) && frames[.pitch] == CGRect(x: 131, y: 0, width: 69, height: 256))
        #expect(frames[.modulations] == CGRect(x: 0, y: 264, width: 200, height: 123) && frames[.keys] == CGRect(x: 0, y: 395, width: 200, height: 112))
        #expect(frames[.waveform] == CGRect(x: 210, y: 0, width: 990, height: 220) && frames[.playback] == CGRect(x: 210, y: 228, width: 990, height: 28))
        #expect(frames[.lines] == CGRect(x: 210, y: 264, width: 990, height: 243) && frames[.mixer] == CGRect(x: 0, y: 515, width: 1200, height: 262))
        // Folded, their room goes to the waveform.
        let folded = SamplerTiling(SamplerArrangement(), .init(isLineShown: false, isMixerShown: false), in: size).frames
        #expect(folded[.lines]?.height == 20 && folded[.mixer]?.height == 20 && folded[.waveform]!.height > 600)
        // It fits on a small laptop.
        let least = tiling.minimum
        #expect(least.width <= 1060 && least.height <= 750, "\(least)")
        for state in [SamplerModuleState(showsGrain: true), .init(isLineShown: false), .init(isMixerShown: false)] {
            for size in [least, size, large, CGSize(width: 900, height: 2000), CGSize(width: 3000, height: 700)] { check(SamplerArrangement(), state, in: size) }
        }
        // The velocity comes back under the piano, or beside the lines when that would be too high for the screen.
        let places = SamplerArrangement().adding(.velocity).map { SamplerTiling($0, .init()).minimum.height }
        #expect(places[0] == least.height + 150 && places[1] == least.height)
    }

    /// The list of modulations takes all of the left side, but while the modules are moved.
    @Test func modulationsTakeTheLeftSide() throws {
        let frames = SamplerTiling(.former, .init(), in: size).frames, list = SamplerTiling(.former, .init(showsModulations: true), in: size).frames
        #expect(list[.velocity] == nil && list[.keys]?.maxY == frames[.lines]?.maxY && list[.waveform] == frames[.waveform])
        #expect(SamplerTiling(.former, .init(showsModulations: true, isArranging: true), in: size).frames.count == 9)
        for size in [size, large] { check(.former, .init(showsModulations: true), in: size) }
    }

    /// At the left or at the right, the mixer's tracks are rows. It only takes the room of a side.
    @Test func mixerLiesAtASide() throws {
        func rows(_ arrangement: SamplerArrangement, in size: CGSize) throws -> (rows: Bool, frame: CGRect) {
            let tiling = SamplerTiling(arrangement, .init(), in: size), frame = try #require(tiling.frames[.mixer])
            check(arrangement, in: size)
            return (tiling.spec(.mixer).hasRows(width: frame.width), frame)
        }
        let start = SamplerArrangement(), all = Set(start.tile.modules).subtracting([.mixer])
        // Under everything, they stay side by side, also when they have to scroll.
        for size in [size, CGSize(width: 820, height: 800)] { #expect(try !rows(start, in: size).rows) }
        for side in [SamplerTileSide.left, .right] {
            let beside = try #require(start.with(start.tile.removing(.mixer)?.inserting(.mixer, side, of: all)))
            for size in [CGSize(width: 1200, height: 807), large] {
                let mixer = try rows(beside, in: size)
                #expect(mixer.rows && mixer.frame.width == 300 && mixer.frame.height == size.height, "\(mixer)")
            }
            // Made as wide as all the tracks side by side, they are.
            var wide = beside
            wide.sizes[.mixer, default: .init()].width = 1000
            #expect(try !rows(wide, in: CGSize(width: 2200, height: 1100)).rows)
        }
        // Dropped there with the mouse.
        let tiling = SamplerTiling(start, .init(isArranging: true), in: size), waveform = try #require(tiling.frames[.waveform])
        let drop = try #require(SamplerDrop(.mixer, at: CGPoint(x: waveform.maxX - 2, y: waveform.midY), in: tiling, size: size, largest: large))
        #expect(try rows(drop.arrangement, in: size).rows && drop.frame.height == size.height && drop.frame.maxX == size.width)
    }

    @Test func tilesGoAnywhere() throws {
        let standard = SamplerArrangement.former.tile
        // Swapped, twice as it was.
        let swapped = standard.swapping(.keys, .waveform)
        #expect(swapped != standard && swapped.swapping(.waveform, .keys) == standard)
        #expect(Set(swapped.modules) == Set(standard.modules))
        // What is left of a split of one tile is that tile, and a row in a row is one row.
        let without = try #require(standard.removing(.velocity))
        guard case .split(.column, let rows) = without, case .split(.row, let top) = rows[0] else { Issue.record(); return }
        #expect(top[0] == .module(.keys) && top.count == 2)
        #expect(without.inserting(.velocity, .bottom, of: [.keys]) == standard)
        let row = try #require(without.inserting(.velocity, .right, of: [.keys]))
        guard case .split(.column, let others) = row, case .split(.row, let three) = others[0] else { Issue.record(); return }
        #expect(three.count == 3 && three[1] == .module(.velocity))
        #expect(standard.inserting(.modulations, .left, of: [.keys, .mixer]) == nil, "they aren't together")
        #expect(SamplerTile.module(.waveform).removing(.waveform) == nil)
    }

    /// A bar goes where the mouse goes, and nothing else moves but what is on its two sides.
    @Test func barsFollowTheMouse() throws {
        let tiling = SamplerTiling(.former, .init(), in: size)
        #expect(tiling.bars.count == 7)
        for bar in tiling.bars {
            for distance in [-12.0, 9, 5000, -5000] {
                let moved = tiling.moving(bar, by: distance), after = SamplerTiling(moved, .init(), in: size)
                check(moved, in: size)
                let new = try #require(after.bars.first { $0.id == bar.id })
                let shift = bar.axis == .row ? new.frame.minX - bar.frame.minX : new.frame.minY - bar.frame.minY
                let least = bar.minimums[bar.before] - bar.lengths[bar.before], most = bar.lengths[bar.after] - bar.minimums[bar.after]
                #expect(abs(shift - distance.clamped(least, most)) <= 1, "\(bar.id) by \(distance): \(shift)")
                // The other lengths of its split are as they were.
                for index in bar.tiles.indices where index != bar.before && index != bar.after { #expect(new.lengths[index] == bar.lengths[index]) }
            }
        }
        // Its own size, which it keeps in a larger window, and elsewhere.
        let bar = try #require(tiling.bars.first { $0.axis == .column && $0.tiles.contains(.module(.playback)) })
        let higher = tiling.moving(bar, by: 60), waveform = try #require(SamplerTiling(higher, .init(), in: size).frames[.waveform])
        #expect(waveform.height == 316 && SamplerTiling(higher, .init(), in: CGSize(width: 1160, height: 950)).frames[.waveform]?.height == 316)
        #expect(SamplerTiling(higher, .init(), in: size).resetting(bar).sizes[.waveform]?.height == nil)
        // The piano doesn't get the height of the modulations.
        let list = SamplerTiling(.former, .init(showsModulations: true), in: size)
        let mixerBar = try #require(list.bars.first { $0.axis == .column && $0.tiles.contains(.module(.mixer)) })
        let piano = SamplerTiling(list.moving(mixerBar, by: -20), .init(), in: size).frames
        #expect(piano[.keys]!.height < 230 && piano[.velocity]!.height > 200, "\(piano[.keys]!) \(piano[.velocity]!)")
    }

    @Test func dropsSwapOrGoBeside() throws {
        let start = SamplerArrangement.former, tiling = SamplerTiling(start, .init(isArranging: true), in: size), frames = tiling.frames
        func drop(_ module: SamplerModule, _ x: CGFloat, _ y: CGFloat) -> SamplerDrop? { SamplerDrop(module, at: CGPoint(x: x, y: y), in: tiling, size: size, largest: large) }
        let waveform = frames[.waveform]!, lines = frames[.lines]!, keys = frames[.keys]!
        let swap = try #require(drop(.lines, waveform.midX, waveform.midY))
        #expect(swap.other == .waveform && swap.frame == waveform && swap.arrangement.tile == start.tile.swapping(.lines, .waveform))
        #expect(drop(.lines, lines.midX, lines.midY) == nil && drop(.lines, -300, 0) == nil)
        // Near an edge: beside it. The preview is where it will be.
        let beside = try #require(drop(.keys, waveform.maxX - 60, waveform.midY))
        #expect(beside.other == nil && beside.frame == SamplerTiling(beside.arrangement, .init(isArranging: true), in: size).frames[.keys] && beside.frame.maxX == size.width && beside.frame.height == waveform.height)
        // Closer to it: beside all that has this edge, then along the whole window.
        let outer = try #require(drop(.keys, waveform.maxX - 20, waveform.midY)), outermost = try #require(drop(.keys, waveform.maxX - 2, waveform.midY))
        #expect(outer.frame.height > waveform.height && outermost.frame.height == size.height && outermost.frame.maxX == size.width, "\(outer.frame) \(outermost.frame)")
        // Where it is already: nothing.
        #expect(drop(.velocity, keys.midX, keys.maxY - 30) == nil)
        // Not when the window couldn't be on the screen.
        #expect(SamplerDrop(.mixer, at: CGPoint(x: waveform.midX, y: waveform.maxY - 30), in: tiling, size: size, largest: CGSize(width: 700, height: 400)) == nil)
        // From everywhere to everywhere.
        for module in SamplerModule.allCases where frames[module] != nil {
            for x in stride(from: 1.0, to: size.width, by: 37) {
                for y in stride(from: 1.0, to: size.height, by: 41) {
                    guard let drop = drop(module, x, y) else { continue }
                    #expect(Set(drop.arrangement.tile.modules) == Set(start.tile.modules) && drop.arrangement.tile.isValid && drop.arrangement.tile != start.tile)
                }
            }
        }
    }

    /// Hundreds of changes, one after the other, as someone looking for the best place would do.
    @Test func anythingHolds() throws {
        var random = SplitMix(seed: 7), arrangement = SamplerArrangement()
        for step in 0..<400 {
            let state = SamplerModuleState(isLineShown: random.next() % 5 != 0, isMixerShown: random.next() % 5 != 0, showsGrain: random.next() % 3 == 0, showsModulations: random.next() % 3 == 0)
            let tiling = SamplerTiling(arrangement, state, in: size), all = arrangement.tile.modules
            switch random.next() % 5 {
            case 0, 1:
                let module = all.randomElement(using: &random)!, point = CGPoint(x: .random(in: 0...size.width, using: &random), y: .random(in: 0...size.height, using: &random))
                arrangement = SamplerDrop(module, at: point, in: tiling, size: size, largest: large)?.arrangement ?? arrangement
            case 2: if let bar = tiling.bars.randomElement(using: &random) { arrangement = tiling.moving(bar, by: .random(in: -300...300, using: &random)) }
            case 3: if let module = all.filter(\.canBeHidden).randomElement(using: &random), all.count > 3 { arrangement = arrangement.with(arrangement.tile.removing(module))! }
            default:
                guard let module = arrangement.hiddenModules.randomElement(using: &random) else { continue }
                let places = arrangement.adding(module)
                #expect(places.count >= 2)
                arrangement = places.first { let least = SamplerTiling($0, state).minimum; return least.width <= large.width && least.height <= large.height } ?? arrangement
            }
            check(arrangement, state, in: size, "step \(step)")
            check(arrangement, state, in: large, "step \(step)")
            #expect(SamplerLayout.decode(try JSONEncoder().encode(arrangement)) == arrangement)
        }
    }

    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @Test func layoutIsKept() throws {
        let name = "SamplerLayoutTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let layout = SamplerLayout(defaults: defaults)
        #expect(layout.isStandard && !layout.undo())
        layout.hide(.waveform)
        #expect(layout.isStandard)
        layout.hide(.mixer)
        #expect(layout.add(.velocity, .init(), largest: large) && !layout.add(.velocity, .init(), largest: large))
        #expect(layout.arrangement.hiddenModules == [.mixer])
        let kept = layout.arrangement
        #expect(SamplerLayout(defaults: defaults).arrangement == kept)
        // One drag is one step.
        let tiling = SamplerTiling(kept, .init(), in: size), bar = try #require(tiling.bars.first)
        for distance in 1...20 { layout.preview(tiling.moving(bar, by: CGFloat(distance))) }
        layout.set(layout.arrangement, from: kept)
        #expect(layout.arrangement != kept && layout.undo() && layout.arrangement == kept && layout.redo() && layout.undo())
        layout.reset()
        #expect(layout.isStandard && SamplerLayout(defaults: defaults).isStandard && layout.undo() && layout.arrangement == kept)
        // It comes back where it was.
        #expect(layout.add(.mixer, .init(), largest: large) && layout.arrangement.tile.removing(.velocity) == .standard)
        // It doesn't fit anywhere on a tiny screen.
        layout.hide(.mixer)
        #expect(!layout.add(.mixer, .init(), largest: CGSize(width: 300, height: 300)))
        // Something else in the preferences.
        for text in ["", "{}", "[1]", #"{"tile":{"module":{"_0":"mixer"}},"sizes":{}}"#, #"{"tile":{"module":{"_0":"nothing"}},"sizes":{}}"#] {
            defaults.set(Data(text.utf8), forKey: "samplerLayout")
            #expect(SamplerLayout(defaults: defaults).isStandard)
        }
    }
}
