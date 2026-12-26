import AppKit
import AVFoundation
import simd
import SwiftUI
import Testing
@testable import Soundiver

private func sample(_ channels: [[Float]], speakers: [Speaker]? = nil) throws -> SampleData {
    let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: channels.count), frameCapacity: AVAudioFrameCount(channels[0].count))!
    buffer.frameLength = buffer.frameCapacity
    for (index, channel) in channels.enumerated() { buffer.floatChannelData![index].update(from: channel, count: channel.count) }
    return try SampleData(buffer, speakers: speakers)
}

private func flat(_ levels: Float..., frames: Int = 480_000) throws -> SampleData { try sample(levels.map { [Float](repeating: $0, count: frames) }) }

/// A sampler without its engine: sounds put in its tracks, played block by block on one output for each speaker.
@MainActor private struct Room {
    let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
    let format: ChannelFormat
    var renderer: SamplerRenderer { sampler.player.renderer }

    init(_ format: ChannelFormat, _ sounds: [SampleData]) {
        self.format = format
        Self.put(sounds, in: sampler)
        sampler.editRoom { $0.format = format }
        renderer.prepare(sampleRate: 48_000, map: ChannelMap(from: format.channelCount, to: format.channelCount), layout: SurroundLayout(format))
    }

    static func put(_ sounds: [SampleData], in sampler: SamplerModel) {
        for (index, sound) in sounds.enumerated() {
            sampler.edit(index) { track in
                track.name = "Sound \(index + 1)"
                track.content = .ready(sound)
                track.loadID = UUID()
                track.region = SampleRegion(frames: sound.frames)
            }
        }
    }

    func press(_ tracks: UInt8 = 1) { renderer.send(.press(note: 60, tracks: tracks)) }

    func render(_ frames: Int) -> [[Float]] {
        let outputs = format.channelCount
        var result = [[Float]](repeating: [], count: outputs), left = frames
        while left > 0 {
            let count = min(left, 480), buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: outputs), frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = buffer.frameCapacity
            renderer.render(count, UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList))
            for output in 0..<outputs { result[output] += UnsafeBufferPointer(start: buffer.floatChannelData![output], count: count) }
            left -= count
        }
        return result
    }

    /// What each speaker plays at the end of that time.
    func levels(after frames: Int = 960) -> [Float] { render(frames).map { $0.last! } }
}

private func isNear(_ a: [Float], _ b: [Float], _ least: Float = 0.001) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < least } }

private func isNear(_ a: SIMD8<Float>, _ b: SIMD8<Float>, _ least: Float) -> Bool { (0..<8).allSatisfy { abs(a[$0] - b[$0]) < least } }

@Suite struct SurroundLayoutTests {
    @Test(arguments: SurroundLayout.formats) func speakersPlayWhatIsOnThem(format: ChannelFormat) {
        let layout = SurroundLayout(format)
        #expect(layout.count == format.channelCount && layout.count <= SurroundLayout.mostChannels)
        for (channel, speaker) in format.speakers.enumerated() {
            guard let place = SurroundLayout.place(of: speaker) else {
                #expect(layout.lfe == channel)
                continue
            }
            var alone = SIMD8<Float>.zero
            alone[channel] = 1
            #expect(layout.levels(at: place) == alone, "\(speaker)")
        }
        // As loud everywhere, nothing in the LFE, and no jump from a place to the next.
        var last: SIMD8<Float>?
        for step in 0...4000 {
            let angle = Double(step) * 0.01, place = SIMD2(sin(angle), cos(angle * 1.618)), levels = layout.levels(at: place)
            #expect(abs((levels * levels).sum() - 1) < 0.0001, "\(place)")
            if layout.lfe >= 0 { #expect(levels[layout.lfe] == 0) }
            if let last { #expect(isNear(levels, last, 0.05), "\(place)") }
            last = levels
        }
    }

    @Test func monoInStereoIsPannedAsAnywhere() {
        let layout = SurroundLayout(.stereo)
        for position in stride(from: -1.0, through: 1, by: 0.1) {
            let levels = layout.levels(ofMonoAt: SIMD2(position, 0.3)), pan = StereoPan(position).levels(channels: 2)
            #expect(isNear([levels[0], levels[1]], pan))
        }
    }

    @Test(arguments: SurroundPreset.allCases) func linesStayInTheRoom(preset: SurroundPreset) {
        let table = preset.table, points = (0..<table.count).map { SIMD2<Double>(table.points[$0]) }
        #expect(points.allSatisfy { $0.x.isFinite && $0.y.isFinite && abs($0).max() <= 1.0001 })
        #expect(points.map { abs($0).max() }.max()! > 0.6, "it uses the room")
        // Only what jumps does.
        let farthest = zip(points, points.dropFirst()).map { distance($0, $1) }.max()!
        #expect(preset == .teleport ? farthest > 0.7 : preset == .line || farthest < 0.12, "\(farthest)")
        // Those that loop come back to where they began.
        if preset.first.mode == .loop, preset != .teleport { #expect(table.isClosed, "\(distance(points[0], points.last!))") }
    }

    @Test(arguments: [(SurroundPreset.pendulum, 1), (.doublePendulum, 2), (.spinningPendulum, 2), (.triplePendulum, 3)]) func rodsAreRigid(preset: SurroundPreset, rods: Int) {
        let table = preset.table
        #expect(table.joints.count == rods)
        for index in stride(from: 0, to: table.count, by: 7) {
            var last = SIMD2<Float>.zero
            for joint in table.joints {
                #expect(abs(distance(last, joint[index]) - 1 / Float(rods)) < 0.0001)
                last = joint[index]
            }
        }
        #expect(table.joints.last!.map(\.y).max()! > (preset == .pendulum ? -0.3 : 0.5), "the double ones go over the top")
    }

    /// Each a third of the way after the other, they're balanced around the middle at any time: it's the real motion of three stars.
    @Test func threeBodiesAreBalanced() {
        let table = SurroundPreset.threeBody.table, turn = table.count - 1
        for index in stride(from: 0, to: turn, by: 31) {
            let sum = [0, turn / 3, 2 * turn / 3].reduce(SIMD2<Float>.zero) { $0 + table.points[(index + $1) % turn] }
            #expect(length(sum) < 0.02, "\(sum)")
        }
    }

    @Test func movesAsItIsSet() {
        var source = SurroundSource(.mono)
        source.follow(.preset(.line))
        source.seconds = 2
        func place(after seconds: Double) -> Double {
            let mover = SurroundMover(source)
            var clock = SurroundMover.Clock()
            for _ in 0..<Int(seconds * 1000) { mover.advance(&clock, by: 0.001) }
            return mover.place(at: clock).x
        }
        #expect(source.mode == .backAndForth && abs(place(after: 1)) < 0.01 && abs(place(after: 2) - 1) < 0.01 && abs(place(after: 3)) < 0.01 && abs(place(after: 4) + 1) < 0.01)
        source.mode = .loop
        #expect(abs(place(after: 2.5) + 0.5) < 0.01)
        source.mode = .once
        #expect(place(after: 1.5) < 0.6 && place(after: 2.5) == 1 && place(after: 9) == 1)
        source.isReversed = true
        #expect(abs(place(after: 0.5) - 0.5) < 0.01 && place(after: 3) == -1)
        source.isReversed = false
        source.acceleration = 0.9
        #expect(place(after: 0.5) < -0.75 && place(after: 1) < -0.4 && place(after: 2.1) == 1)
        (source.acceleration, source.mode, source.start) = (0, .loop, 0.25)
        #expect(abs(place(after: 0.001) + 0.5) < 0.01)
        // Around its center, clockwise: what was at the right is behind.
        (source.start, source.angle, source.size, source.center) = (1, 90, 0.5, SIMD2(0.2, 0.1))
        source.mode = .once
        let turned = SurroundMover(source).place(at: .init())
        #expect(distance(turned, SIMD2(0.2, -0.4)) < 0.001, "\(turned)")
        source.center = SIMD2(0, -0.9)
        #expect(SurroundMover(source).place(at: .init()).y == -1, "it stops at the wall")
    }

    /// What is drawn behind a source: however fast it goes, a piece of its line, in steps close to each other.
    @Test func trailsStayClean() {
        for preset in SurroundPreset.allCases where preset != .teleport {
            for (seconds, spin) in [(0.1, 0.0), (0.5, 4), (2, 0), (30, 0), (30, -4), (120, 0.1)] {
                var source = SurroundSource(.mono)
                source.follow(.preset(preset))
                // Back and forth, it never jumps to its beginning.
                (source.seconds, source.spin, source.mode) = (seconds, spin, .backAndForth)
                let mover = SurroundMover(source), clock = SurroundMover.Clock(cycles: 7.3, turns: 7.3 * seconds * spin), trail = mover.trail(along: preset.table)
                #expect(trail.seconds <= (preset.table.isTangled ? 2.5 : 0.5) && trail.seconds / seconds <= 1 && trail.seconds * abs(spin) <= 1.001)
                let places = (0...trail.steps).map { mover.place(at: mover.clock(trail.seconds * Double($0) / Double(trail.steps), before: clock)) }
                let longest = zip(places, places.dropFirst()).map { distance($0, $1) }.max() ?? 0
                #expect(longest < 0.15, "\(preset) in \(seconds) s, spin \(spin): \(longest)")
            }
        }
        // At its own speed, a pendulum has all that it had.
        var source = SurroundSource(.mono)
        source.follow(.preset(.doublePendulum))
        #expect(abs(SurroundMover(source).trail(along: SurroundPreset.doublePendulum.table).seconds - 2.5) < 0.001)
    }

    /// Each row a preset, from slow to fast.
    @Test @MainActor func trailsPicture() throws {
        guard let path = ProcessInfo.processInfo.environment["SURROUND_TRAILS_PICTURE"] else { return }
        let presets: [SurroundPreset] = [.doublePendulum, .spinningPendulum, .triplePendulum, .lorenz, .butterfly, .sunflower, .hilbert, .circle], times = [30, 8, 2, 0.5, 0.1], side = 300
        let context = try #require(CGContext(data: nil, width: side * times.count, height: side * presets.count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        for (row, preset) in presets.enumerated() {
            for (column, seconds) in times.enumerated() {
                let sampler = SamplerModel(routing: OutputRouting(), defaults: nil), source = SurroundSourceID(track: 0, side: .mono)
                Room.put([try flat(0.3)], in: sampler)
                sampler.selectSources([source])
                sampler.follow(preset)
                sampler.editRoom { $0[source].seconds = seconds }
                sampler.player.renderer.clocks[source.index] = .init(cycles: 1.37, turns: 0)
                let stage = SurroundStageNSView(sampler: sampler)
                stage.appearance = NSAppearance(named: .darkAqua)
                stage.frame = CGRect(x: 0, y: 0, width: side, height: side)
                stage.update(room: sampler.surround.state, sources: [source], titles: ["1"], selection: [source], isDrawing: false)
                stage.layoutSubtreeIfNeeded()
                stage.updateLayer()
                context.saveGState()
                context.translateBy(x: CGFloat(column * side), y: CGFloat((presets.count - 1 - row) * side))
                stage.layer?.render(in: context)
                context.restoreGState()
            }
        }
        let image = try #require(context.makeImage())
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    @Test func drawnLines() throws {
        // A click isn't a line, nor is a trembling hand.
        #expect(SurroundTable.drawn([.zero, .zero, SIMD2(0.001, 0)]) == nil)
        let open = try #require(SurroundTable.drawn((0...100).map { SIMD2(-0.5 + Double($0) / 100, 0.5) }))
        #expect(!open.table.isClosed && distance(open.center, SIMD2(0, 0.5)) < 0.01 && abs(open.size - 0.5) < 0.01)
        // Quickly then slowly by the hand, evenly by the source.
        let uneven = try #require(SurroundTable.drawn((0...100).map { SIMD2(pow(Double($0) / 100, 3), 0) }))
        #expect(abs(uneven.table.points[256].x) < 0.02)
        let hand = (0...95).map { step -> SIMD2<Double> in
            let angle = Double(step) / 100 * 2 * .pi
            return SIMD2(cos(angle), sin(angle)) * 0.4
        }
        let ring = try #require(SurroundTable.drawn(hand))
        #expect(ring.table.isClosed && SurroundPath.drawn(ring.table).first.mode == .loop && SurroundPath.drawn(open.table).first.mode == .backAndForth)
    }

    @Test func panelHasItsPlace() {
        let size = CGSize(width: 1200, height: 800)
        // Under everything: at the left of the master, over the tracks, and higher than a low mixer.
        let below = SurroundOverlay.frame(master: CGRect(x: 1080, y: 560, width: 120, height: 210), mixer: CGRect(x: 0, y: 534, width: 1200, height: 236), effects: CGRect(x: 0, y: 778, width: 1200, height: 22), in: size)
        #expect(below.maxX == 1072 && below.maxY == 770 && below.height == 340 && below.width == SurroundPanel.width(height: 340))
        // At a side: beside it.
        let right = SurroundOverlay.frame(master: CGRect(x: 900, y: 700, width: 300, height: 92), mixer: CGRect(x: 900, y: 0, width: 300, height: 800), effects: nil, in: size)
        #expect(right.maxX == 892 && right.maxY == 800 && right.height == 340)
        let left = SurroundOverlay.frame(master: CGRect(x: 0, y: 700, width: 300, height: 92), mixer: CGRect(x: 0, y: 0, width: 300, height: 800), effects: nil, in: size)
        #expect(left.minX == 308)
        // Never over its button: above the effects, or below them. Also without the mixer.
        let bar = CGRect(x: 0, y: 778, width: 892, height: 22), top = CGRect(x: 0, y: 0, width: 892, height: 22)
        let above = SurroundOverlay.frame(master: CGRect(x: 900, y: 700, width: 300, height: 92), mixer: CGRect(x: 900, y: 0, width: 300, height: 800), effects: bar, in: size)
        #expect(above.maxY == 770 && above.maxX == 892)
        #expect(SurroundOverlay.frame(master: nil, mixer: nil, effects: bar, in: size).maxY == 770)
        #expect(SurroundOverlay.frame(master: nil, mixer: CGRect(x: 0, y: 30, width: 892, height: 300), effects: top, in: size).minY == 30)
        // In the middle under the master when it's right over it, at the end otherwise.
        #expect(SurroundOverlay.buttonWidth(master: CGRect(x: 1080, y: 560, width: 120, height: 210), effects: CGRect(x: 0, y: 778, width: 1200, height: 22)) == 120)
        #expect(SurroundOverlay.buttonWidth(master: CGRect(x: 900, y: 700, width: 300, height: 92), effects: bar) == nil)
        // Always in the window.
        for width in stride(from: 500.0, through: 1600, by: 100) {
            let frame = SurroundOverlay.frame(master: CGRect(x: width - 120, y: 300, width: 120, height: 200), mixer: CGRect(x: 0, y: 280, width: width, height: 220), effects: nil, in: CGSize(width: width, height: 520))
            #expect(CGRect(x: 0, y: 0, width: width, height: 520).contains(frame), "\(width): \(frame)")
        }
    }
}

@MainActor @Suite struct SurroundRendererTests {
    private func id(_ track: Int, _ side: SurroundSourceID.Side) -> SurroundSourceID { SurroundSourceID(track: track, side: side) }

    @Test func stereoIsAsBefore() throws {
        let room = Room(.stereo, [try flat(0.5), try flat(0.25, 0.125)])
        #expect(!room.sampler.surround.isUsed)
        room.press(0b01)
        #expect(room.levels() == [0.5, 0.5])
        room.renderer.send(.releaseAll)
        _ = room.render(48_000)
        room.press(0b10)
        #expect(room.levels() == [0.25, 0.125])
    }

    /// 5.1: L R C LFE Ls Rs.
    @Test func eachSideHasItsPlace() throws {
        let room = Room(.surround51, [try flat(0.5), try flat(0.25, 0.125)])
        room.press(0b01)
        #expect(isNear(room.levels(), [0, 0, 0.5, 0, 0, 0]), "a mono sound is in front")
        // In stereo, on the main window's meter.
        #expect(room.renderer.outputs[SamplerRenderer.master].takeMixPeaks(channels: 6) == [0, 0, 0.5, 0, 0, 0])
        #expect(isNear(room.renderer.mainWindowOutput.takeMixPeaks(), [0.3536, 0.3536]))
        room.sampler.editRoom { $0[id(0, .mono)].position = SIMD2(1, -1) }
        #expect(isNear(room.levels(), [0, 0, 0, 0, 0, 0.5]))
        room.sampler.editRoom { $0[id(0, .mono)].lfe = ListeningVolume.unity }
        // Its lows: they take a moment to get through the filter.
        #expect(isNear(room.levels(after: 4800), [0, 0, 0, 0.5, 0, 0.5]))
        room.renderer.send(.releaseAll)
        _ = room.render(48_000)
        room.press(0b10)
        #expect(isNear(room.levels(), [0.25, 0.125, 0, 0, 0, 0]))
        // One side alone.
        room.sampler.editRoom { $0[id(1, .right)].position = SIMD2(-1, -1) }
        #expect(isNear(room.levels(), [0.25, 0, 0, 0, 0.125, 0]))
        // Its pan still is a balance, that of a mono sound moves it.
        room.sampler.edit(1) { $0.pan = StereoPan(1) }
        #expect(isNear(room.levels(), [0, 0, 0, 0, 0.125, 0]))
        room.renderer.send(.releaseAll)
        _ = room.render(48_000)
        room.sampler.editRoom { $0[id(0, .mono)] = SurroundSource(.mono) }
        room.sampler.edit(0) { $0.pan = StereoPan(-1) }
        room.press(0b01)
        #expect(isNear(room.levels(), [0.5, 0, 0, 0, 0, 0]))
        // The master's too.
        room.sampler.edit(SamplerRenderer.master) { $0.pan = StereoPan(1) }
        #expect(isNear(room.levels(), [0, 0, 0, 0, 0, 0]))
    }

    @Test func followsItsLineWithEachNote() throws {
        let room = Room(.quad, [try flat(0.5)])
        room.sampler.selectSources([id(0, .mono)])
        room.sampler.follow(.circle)
        room.sampler.setSources(\.seconds, to: 1)
        room.press()
        // From the front, clockwise: L R Ls Rs. Halfway, it's behind.
        let half = Float(0.5 / 2.0.squareRoot())
        #expect(isNear(room.levels(after: 480), [half, half, 0, 0], 0.02))
        let behind = room.levels(after: 24_000 - 480)
        #expect(isNear(behind, [0, 0, half, half], 0.02), "\(behind)")
        // Another note starts again, or not.
        room.press()
        #expect(isNear(room.levels(after: 960).map { $0 }, [2 * half, 2 * half, 0, 0], 0.4))
        #expect(room.renderer.clocks[0].cycles < 0.05)
        room.sampler.setSources(\.startsWithNotes, to: false)
        _ = room.render(4800)
        let before = room.renderer.clocks[0].cycles
        room.press()
        _ = room.render(480)
        #expect(room.renderer.clocks[0].cycles > before)
    }

    /// However it moves, or is moved.
    @Test func nothingClicks() throws {
        let room = Room(.surround71, [try flat(0.5), try flat(0.5, 0.5)])
        room.press(0b01)
        _ = room.render(4800)
        room.sampler.selectSources([id(0, .mono)])
        var output = [[Float]](repeating: [], count: 8)
        func play(_ frames: Int) { for (channel, samples) in room.render(frames).enumerated() { output[channel] += samples } }
        play(480)
        for preset in SurroundPreset.allCases {
            room.sampler.follow(preset)
            room.sampler.setSources(\.seconds, to: 0.1)
            play(9600)
        }
        room.sampler.setSources(\.mode, to: .loop)
        room.sampler.follow(.line)
        play(9600)
        room.sampler.stopSources()
        play(960)
        room.sampler.resetSources([id(0, .mono)])
        play(960)
        let farthest = output.map { channel in zip(channel, channel.dropFirst()).map { abs($0 - $1) }.max()! }.max()!
        // From end to end in 5 ms.
        #expect(farthest < 0.5 / 200, "\(farthest)")
        #expect(output.allSatisfy { $0.allSatisfy(\.isFinite) })
    }

    @Test func goesOnWithoutTheEngine() throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        Room.put([try flat(0.5, 0.5)], in: sampler)
        sampler.selectSources(sampler.shownSources)
        sampler.follow(.circle)
        for _ in 0..<20 { sampler.player.idleSources(0.05) }
        #expect(abs(sampler.player.renderer.clocks[id(0, .left).index].cycles - 0.25) < 0.001)
    }

    /// The lines that were drawn go away once nothing reads them.
    @Test func drawnLinesAreLetGoOf() throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        Room.put([try flat(0.5)], in: sampler)
        sampler.selectSources(sampler.shownSources)
        weak var table: SurroundTable?
        sampler.followLine((0...50).map { SIMD2(Double($0) / 50, 0) })
        table = sampler.surround.state.drawnTables.first
        #expect(table != nil)
        sampler.resetSources(sampler.shownSources)
        #expect(table != nil && sampler.undo() && sampler.surround.state.drawnTables.count == 1, "undone, it's still there")
    }
}

@MainActor @Suite struct SurroundModelTests {
    @Test func sourcesAreThoseOfTheSounds() throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        sampler.toggleSurround()
        #expect(sampler.shownSources.isEmpty && sampler.surround.isShown)
        sampler.toggleSurround()
        Room.put([try flat(0.5), try flat(0.5, 0.5)], in: sampler)
        #expect(sampler.shownSources.map(\.side) == [.mono, .left, .right])
        sampler.selection = 1
        sampler.toggleSurround()
        #expect(sampler.selectedSources.map(\.side) == [.left, .right])
        sampler.toggleSources([.init(track: 1, side: .left)])
        #expect(sampler.selectedSources.map(\.side) == [.right])
        sampler.selectSources([.init(track: 0, side: .mono)])
        #expect(sampler.selection == 0)
        // Two that had no line face each other.
        sampler.selectSources(sampler.sources(ofTrack: 1))
        sampler.follow(.circle)
        func starts() -> [Double] { sampler.selectedSources.map { sampler.surround.state[$0].start } }
        #expect(starts() == [0.75, 0.25] && sampler.isSpread && sampler.surround.isUsed)
        sampler.toggleSpread()
        #expect(starts() == [0, 0])
        // Twice as fast stays twice as fast with another line.
        sampler.setSources(\.seconds, to: 2)
        sampler.follow(.doublePendulum)
        #expect(sampler.selectedSources.allSatisfy { sampler.surround.state[$0].seconds == 15 })
        // One step each.
        #expect(sampler.undo() && sampler.surround.state[.init(track: 1, side: .left)].path == .preset(.circle))
        #expect(sampler.undo() && sampler.undo() && starts() == [0.75, 0.25] && sampler.undo() && !sampler.surround.isUsed)
        #expect(sampler.redo() && starts() == [0.75, 0.25])
        // Another sound takes the place that was left; the mono source has its own.
        let moved = sampler.surround.state
        #expect(sampler.clear(1) && sampler.shownSources.count == 1 && sampler.surround.state == moved)
        sampler.editRoom { $0.format = .surround71 }
        #expect(sampler.effects(ofMaster: ()).channels == 8 && sampler.undo() && sampler.effects(ofMaster: ()).channels == 2)
    }

    @Test func speakersAreKept() throws {
        let name = "SoundiverSurround-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let surround = SamplerSurround(defaults: defaults)
        var state = surround.state
        state.format = .surround51
        surround.set(state)
        #expect(SamplerSurround(defaults: defaults).state.format == .surround51)
        // Stereo is a choice too. Automatic isn't one.
        state.format = .stereo
        surround.set(state)
        surround.need(.surround51)
        #expect(surround.state.format == .stereo && SamplerSurround(defaults: defaults).state.chosenFormat == .stereo)
        state.chosenFormat = nil
        surround.set(state)
        #expect(defaults.string(forKey: "samplerSurroundFormat") == nil && surround.state.format == .surround51)
    }
}

/// Gives back each channel at a level of its own.
private final class Levels: EffectProcessor, @unchecked Sendable {
    private(set) var prepared: [Int] = []
    var most = 8
    func prepare(sampleRate: Double, channels: Int, offline: Bool) throws {
        prepared.append(channels)
        if channels > most { throw EffectError.channels(channels) }
    }
    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        for channel in 0..<count { for frame in 0..<frames { channels[channel][frame] *= 1 / Float(channel + 1) } }
    }
    func reset() {}
    var latency: Int { 0 }
    var tail: Double { 0 }
    func state() throws -> Data { Data() }
    func restore(_ state: Data) throws {}
    func close() {}
    func moveParameter(_ parameter: UInt64, to value: Double) {}
}

@MainActor @Suite struct SurroundSendTests {
    private func sine(_ frequency: Double, frames: Int, phase: Double = 0) -> [Float] {
        let step = 2 * Double.pi * frequency / 48_000
        return (0..<frames).map { frame in Float(0.5 * sin(step * Double(frame) + phase)) }
    }

    private func id(_ track: Int, _ side: SurroundSourceID.Side) -> SurroundSourceID { SurroundSourceID(track: track, side: side) }

    /// What a sine of that frequency is at on the LFE and in front, once it's settled.
    private func levels(_ frequency: Double, cutoff: Double? = nil) throws -> (lfe: Double, front: Double) {
        let room = Room(.surround51, [try sample([sine(frequency, frames: 96_000)])])
        room.sampler.editRoom { state in
            state[id(0, .mono)].lfe = ListeningVolume.unity
            if let cutoff { state[id(0, .mono)].lfeCutoff = cutoff }
        }
        room.press()
        _ = room.render(24_000)
        let output = room.render(24_000)
        func level(_ channel: Int) -> Double { 20 * log10(Double(output[channel].map(abs).max()!) / 0.5) }
        return (level(3), level(2))
    }

    /// 24 dB per octave from 80 Hz, only on the LFE.
    @Test func onlyTheLowsAreSent() throws {
        #expect(SurroundSource(.mono).lfeCutoff == 80)
        for (frequency, expected, margin) in [(30.0, 0.0, 0.1), (80, -3, 0.1), (160, -24.1, 0.3), (320, -48.2, 0.5)] {
            let (lfe, front) = try levels(frequency)
            #expect(abs(lfe - expected) < margin && abs(front) < 0.01, "\(frequency) Hz: \(lfe), \(front)")
        }
        let high = try levels(200, cutoff: 200).lfe, low = try levels(30, cutoff: 30).lfe
        #expect(abs(high + 3) < 0.1 && abs(low + 3) < 0.2)
    }

    /// A note that ends, a send turned off, another frequency, another sound: the filter rings until it's quiet.
    @Test func nothingClicks() throws {
        let low = sine(50, frames: 480_000, phase: 1), sound = try sample(.init(repeating: low, count: 6)), other = try flat(0, 0), room = Room(.surround51, [sound])
        defer { withExtendedLifetime(sound) {} }
        let sources = room.sampler.shownSources
        var output: [Float] = []
        func play(_ frames: Int) { output += room.render(frames)[3] }
        // Not the LFE of the sound itself.
        let own = Room(.surround51, [try sample([low])])
        own.sampler.editRoom { $0[id(0, .mono)].lfe = 1 }
        var alone: [Float] = []
        own.press()
        alone += own.render(4800)[3]
        own.sampler.editRoom { $0[id(0, .mono)].lfeCutoff = 300 }
        alone += own.render(4800)[3]
        own.sampler.editRoom { $0[id(0, .mono)].lfeCutoff = 30 }
        alone += own.render(4800)[3]
        own.sampler.editRoom { $0[id(0, .mono)].lfe = 0 }
        alone += own.render(24_000)[3]
        #expect(alone.last == 0)
        own.sampler.editRoom { ($0[id(0, .mono)].lfe, $0[id(0, .mono)].lfeCutoff) = (1, 80) }
        alone += own.render(4800)[3]
        let loudest = alone.suffix(2400).map(abs).max()!
        own.renderer.send(.releaseAll)
        alone += own.render(24_000)[3]
        func farthest(_ samples: [Float]) -> Float { zip(samples, samples.dropFirst()).map { abs($0 - $1) }.max()! }
        // 50 Hz at +6 dB goes by 0.0066 at most.
        #expect(loudest > 0.9 && farthest(alone) < 0.01 && alone.last == 0, "\(farthest(alone)) \(loudest)")
        // All the channels, and a sound with fewer in their place.
        room.sampler.editRoom { room in for source in sources { room[source].lfe = 0.5 } }
        room.press()
        play(9600)
        Room.put([other], in: room.sampler)
        play(24_000)
        // Its own LFE fades in 16 frames, as anywhere.
        #expect(output.last == 0 && farthest(output) < 0.5 / 15, "\(farthest(output))")
        #expect(room.levels(after: 4800) == [0, 0, 0, 0, 0, 0])
    }

    @Test func movedAndSaved() async throws {
        let room = Room(.surround51, [try sample([sine(200, frames: 96_000)])])
        room.sampler.editRoom { $0[id(0, .mono)].lfe = ListeningVolume.unity }
        var row = SamplerModulation(source: .constant, target: .source(.lfeCutoff, id(0, .mono)))
        row.range.moveHigh(to: 1)
        row.range.moveLow(to: 1)
        room.sampler.edit(0) { $0.modulations = [row] }
        room.press()
        _ = room.render(9600)
        // Up to 300 Hz, 200 goes by.
        #expect(room.render(4800)[3].map(abs).max()! > 0.45)
        #expect(SurroundParameter.lfeCutoff.text(at: 1) == "300 Hz" && SurroundParameter.lfeCutoff.text(at: 0) == "30 Hz")
        room.sampler.editRoom { $0[id(0, .mono)].lfeCutoff = 120 }
        #expect(room.sampler.undo() && room.sampler.surround.state[id(0, .mono)].lfeCutoff == 80 && room.sampler.redo())
        let preset = try SamplerPreset.decode(room.sampler.preset().encoded()), other = SamplerModel(routing: OutputRouting(), defaults: nil)
        #expect(await other.load(preset).isEmpty && other.surround.state[id(0, .mono)].lfeCutoff == 120)
        // A file from before, and one that makes no sense.
        var text = String(decoding: try preset.encoded(), as: UTF8.self)
        let setting = try #require(text.firstMatch(of: /"lfeCutoff"\s*:\s*120/)?.output)
        text = text.replacing(setting, with: "\"later\":1")
        #expect(try SamplerPreset.decode(Data(text.utf8)).strips[0]?.sources[0].lfeCutoff == 80)
        text = text.replacing("\"later\":1", with: "\"lfeCutoff\":-5")
        #expect(try SamplerPreset.decode(Data(text.utf8)).strips[0]?.sources[0].lfeCutoff == 30)
    }
}

@MainActor @Suite struct MultichannelSamplerTests {
    private func id(_ track: Int, _ side: SurroundSourceID.Side) -> SurroundSourceID { SurroundSourceID(track: track, side: side) }

    /// L R C LFE Ls Rs.
    private func surround51(_ frames: Int = 480_000) throws -> SampleData { try flat(0.1, 0.2, 0.3, 0.4, 0.5, 0.6, frames: frames) }
    private func surround71() throws -> SampleData { try flat(0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8) }

    @Test func eachChannelIsOnItsSpeaker() throws {
        let room = Room(.surround51, [try surround51()]), renderer = room.renderer
        room.press()
        #expect(isNear(room.levels(), [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]))
        #expect(isNear(renderer.outputs[0].takeMixPeaks(channels: 6), [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]) && isNear(renderer.outputs[0].takeAmpPeaks(channels: 6), [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]))
        // Moved alone, the others stay. Its pan is a balance: what is in the middle stays.
        room.sampler.editRoom { $0[id(0, .rightSurround)].position = SIMD2(0, 1) }
        #expect(isNear(room.levels(), [0.1, 0.2, 0.9, 0.4, 0.5, 0]))
        room.sampler.resetSources([id(0, .rightSurround)])
        room.sampler.edit(0) { $0.pan = StereoPan(1) }
        #expect(isNear(room.levels(), [0, 0.2, 0.3, 0.4, 0, 0.6]))
        // And that of the line, for each note.
        room.sampler.edit(0) { ($0.pan, $0.lines[.pan]) = (StereoPan(), Envelope([.init(frame: 0, height: 1)])) }
        #expect(isNear(room.levels(after: 4800), [0.1, 0, 0.3, 0.4, 0.5, 0]))
    }

    @Test func otherSpeakers() throws {
        let wide = Room(.surround71, [try surround71()])
        wide.press()
        #expect(isNear(wide.levels(), [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8]))
        // 7.1 in quad: the center is between the left and the right, the sides between the front and the rear, the LFE is left out.
        let quad = Room(.quad, [try surround71()]), half = Float(0.5).squareRoot()
        quad.press()
        #expect(isNear(quad.levels(), [0.1 + (0.3 + 0.5) * half, 0.2 + (0.3 + 0.6) * half, 0.7 + 0.5 * half, 0.8 + 0.6 * half]))
        // 6.1, whose rear center is alone.
        let six = Room(.surround61, [try SampleData(buffer(of: surround71(), channels: 7), speakers: ChannelFormat.surround61.speakers)])
        six.press()
        #expect(isNear(six.levels(), [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7]))
    }

    private func buffer(of sound: SampleData, channels: Int) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: 48_000, channels: channels), frameCapacity: AVAudioFrameCount(sound.frames))!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<channels { buffer.floatChannelData![channel].update(from: sound.samples(of: channel), count: sound.frames) }
        return buffer
    }

    /// Whatever is done to a note is the same for all of its channels, and the same as for a stereo sound: sample for sample.
    @Test(arguments: [60, 67]) func allChannelsGoTogether(note: Int) throws {
        let tone = (0..<96_000).map { Float(sin(Double($0) * 0.05)) * 0.3 }, stereo = try sample([tone, tone]), wide = try sample(.init(repeating: tone, count: 8))
        for change in 0..<5 {
            func play(_ sound: SampleData) -> [[Float]] {
                let room = Room(.surround71, [sound])
                room.sampler.edit(0) { track in
                    switch change {
                    case 1: (track.lines[.highPass], track.lines[.lowPass], track.lines[.amp]) = (Envelope([.init(frame: 0, height: -0.4), .init(frame: 40_000, height: 0.2)]), Envelope([.init(frame: 0, height: 0.5)]), Envelope([.init(frame: 0, height: -0.5), .init(frame: 9000, height: 0.3)]))
                    case 2:
                        track.region.isLooping = true
                        track.region.moveLoopEnd(to: 9000)
                        track.region.moveLoopStart(to: 3000)
                        track.region.setCrossfade(1500)
                    case 3: track.grain = SamplerGrain(isOn: true, start: 0.1, density: 40, length: 0.1, smooth: 0.5, detune: 2, spray: 0.1, speed: 0.5, spread: 0)
                    case 4: track.modulations = [SamplerModulation(source: .lfo(0), target: .parameter(.ampLine, strip: 0)), SamplerModulation(source: .lfo(1), target: .parameter(.cents, strip: 0))]
                    default: break
                    }
                }
                room.renderer.send(.press(note: note, tracks: 1))
                return room.render(24_000)
            }
            let two = play(stereo), eight = play(wide)
            #expect(two[0] == eight[0] && two[1] == eight[1] && two[0].contains { abs($0) > 0.05 }, "\(change)")
            for channel in 1..<8 { #expect(eight[channel] == eight[0], "\(change), \(channel)") }
        }
    }

    @Test func nothingClicksWithAllOfThem() throws {
        // Kept: the player lets go of it at once when its engine is stopped.
        let sound = try flat(0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5), room = Room(.surround71, [sound])
        defer { withExtendedLifetime(sound) {} }
        room.press()
        _ = room.render(4800)
        room.sampler.selectSources(room.sampler.shownSources)
        var output = [[Float]](repeating: [], count: 8)
        func play(_ frames: Int) { for (channel, samples) in room.render(frames).enumerated() { output[channel] += samples } }
        room.sampler.follow(.circle)
        room.sampler.setSources(\.seconds, to: 0.5)
        play(24_000)
        room.sampler.resetSources(room.sampler.shownSources)
        play(4800)
        func farthest() -> Float { output.map { channel in zip(channel, channel.dropFirst()).map { abs($0 - $1) }.max()! }.max()! }
        // Seven of them on the same speaker at most, from end to end in 5 ms.
        #expect(farthest() < 7 * 0.5 / 200, "\(farthest())")
        // Another sound, with fewer channels: each fades where it is.
        output = output.map { [$0.last!] }
        Room.put([try flat(0, 0)], in: room.sampler)
        play(960)
        #expect(farthest() < 0.5 / 15, "\(farthest())")
        #expect(output.allSatisfy { $0[0] == 0.5 && $0.last == 0 })
    }

    /// Those that the sounds need, unless others are chosen.
    @Test func speakersFollowTheSounds() throws {
        let sampler = SamplerModel(routing: OutputRouting(), defaults: nil)
        func format() -> ChannelFormat { sampler.surround.state.format }
        Room.put([try flat(0.1), try flat(0.1, 0.1)], in: sampler)
        #expect(format() == .stereo && sampler.channelCount(ofStrip: SamplerRenderer.master) == 2 && !sampler.surround.isUsed)
        Room.put([try flat(0.1), try flat(0.1, 0.1), try surround51()], in: sampler)
        #expect(format() == .surround51 && sampler.effects(ofMaster: ()).channels == 6 && sampler.player.effects[2].channels == 6 && sampler.player.effects[1].channels == 2)
        #expect((0..<4).map(sampler.channelCount) == [2, 2, 6, 2] && sampler.surround.isUsed)
        Room.put([try surround71()], in: sampler)
        #expect(format() == .surround71)
        #expect(sampler.clear(0) && format() == .surround51 && sampler.undo() && format() == .surround71 && sampler.redo() && format() == .surround51)
        // Chosen: they stay, whatever the sounds are.
        sampler.editRoom { $0.format = .quad }
        #expect(sampler.clear(2) && format() == .quad && sampler.undo() && format() == .quad)
        #expect(sampler.undo() && sampler.surround.state.chosenFormat == nil && format() == .surround51)
        #expect(sampler.clear(2) && format() == .stereo && sampler.effects(ofMaster: ()).channels == 2)
    }

    @Test func formatsHaveAllTheChannels() throws {
        func sound(_ format: ChannelFormat) throws -> SampleData { try SampleData(buffer(of: surround71(), channels: format.channelCount), speakers: format.speakers) }
        func format(_ formats: ChannelFormat...) throws -> ChannelFormat { SurroundLayout.format(for: try formats.map(sound)) }
        for one in SurroundLayout.formats { #expect(try format(one, .stereo) == one) }
        #expect(try format(.lrc) == .lcr && format(.surround40) == .lcrs && format(.surround51, .surround70) == .surround71 && format(.surround61, .surround71) == .surround71)
        #expect(SurroundLayout.format(for: []) == .stereo)
    }

    @Test func effectsGetAllTheChannels() throws {
        let room = Room(.surround51, []), effect = Levels(), chain = room.sampler.player.effects[0]
        chain.swap(to: [EffectSlot(plugin: EffectPlugin(kind: .vst3(path: "", classID: ""), name: "Levels", manufacturer: "", category: ""), processor: effect)])
        #expect(effect.prepared == [2])
        Room.put([try flat(0.5, 0.5, 0.5, 0.5, 0.5, 0.5)], in: room.sampler)
        #expect(effect.prepared == [2, 6])
        room.press()
        #expect(isNear(room.levels(), (1...6).map { 0.5 / Float($0) }))
        // One that only takes two is left out, and says so. Until another sound comes.
        effect.most = 2
        room.sampler.clear(0)
        Room.put([try flat(0.5, 0.5, 0.5, 0.5, 0.5, 0.5)], in: room.sampler)
        #expect(chain.slots[0].problem != nil)
        Room.put([try flat(0.5, 0.5)], in: room.sampler)
        #expect(chain.slots[0].problem == nil && effect.prepared.last == 2)
    }

    /// As the two sides of a stereo sound: the whole track, or one channel.
    @Test func channelsAreMovedAsSides() throws {
        let sampler = Room(.surround51, [try surround51()]).sampler
        #expect(sampler.shownSources.map(\.side) == [.left, .center, .right, .leftSurround, .rightSurround])
        #expect(sampler.shownSources.map(sampler.shortTitle) == ["L", "C", "R", "Ls", "Rs"])
        sampler.selectSources(sampler.shownSources)
        #expect(sampler.selectedTargets(.y) == [.source(.y, id(0, .mono))])
        // Around the circle in the order they are in the room: the center starts in front.
        sampler.follow(.circle)
        func start(_ side: SurroundSourceID.Side) -> Double { sampler.surround.state[id(0, side)].start }
        #expect(start(.center) == 0 && abs(start(.right) - 0.2) < 0.001 && abs(start(.rightSurround) - 0.4) < 0.001 && abs(start(.leftSurround) - 0.6) < 0.001 && abs(start(.left) - 0.8) < 0.001 && sampler.isSpread)
        #expect(sampler.undo())
        // A modulation of the whole track moves them all; one of a channel that isn't there does nothing.
        func row(_ side: SurroundSourceID.Side) -> SamplerModulation {
            var row = SamplerModulation(source: .constant, target: .source(.y, id(0, side)))
            row.range.moveLow(to: 0)
            row.range.moveHigh(to: 0)
            return row
        }
        sampler.edit(0) { $0.modulations = [row(.mono)] }
        #expect(SamplerPatch(sampler.tracks).targets.count == 5 && sampler.sources(moving: .source(.y, id(0, .center))) == [.constant])
        sampler.player.renderer.send(.press(note: 60, tracks: 1))
        sampler.edit(0) { $0.modulations = [row(.leftSide)] }
        #expect(SamplerPatch(sampler.tracks).targets.isEmpty)
        #expect(sampler.title(of: .source(.x, id(0, .rightSurround))) == "Surround Rs Left/Right")
    }

    @Test func presetsKeepWhatWasChosen() async throws {
        let sampler = Room(.stereo, [try surround51()]).sampler
        sampler.editRoom { room in
            room.chosenFormat = nil
            room[id(0, .center)].position = SIMD2(0.5, 0.5)
        }
        let automatic = try SamplerPreset.decode(try sampler.preset().encoded())
        sampler.editRoom { $0.format = .surround71 }
        let chosen = try SamplerPreset.decode(try sampler.preset().encoded()), other = SamplerModel(routing: OutputRouting(), defaults: nil)
        #expect(await other.load(chosen).isEmpty && other.surround.state.chosenFormat == .surround71)
        #expect(await other.load(automatic).isEmpty && other.surround.state.chosenFormat == nil && other.surround.state.format == .stereo)
        #expect(other.surround.state[id(0, .center)].position == SIMD2(0.5, 0.5))
        // The files from before: three sources for each track, and only the name of the speakers.
        for (name, format) in [("stereo", nil), ("surround51", ChannelFormat.surround51)] {
            var file = try #require(try JSONSerialization.jsonObject(with: chosen.encoded()) as? [String: Any])
            var strips = try #require(file["strips"] as? [Any]), first = try #require(strips[0] as? [String: Any])
            first["sources"] = Array(try #require(first["sources"] as? [Any]).prefix(3))
            (strips[0], file["format"], file["isFormatAutomatic"]) = (first, name, nil)
            file["strips"] = strips
            let old = try SamplerPreset.decode(JSONSerialization.data(withJSONObject: file))
            #expect(old.strips[0]?.sources.count == SurroundSourceID.Side.count)
            #expect(await other.load(old).isEmpty && other.surround.state.chosenFormat == format && other.surround.state[id(0, .center)].isAtHome)
        }
    }

    /// Those with more channels are wider.
    @Test func tracksOfOtherWidthsAreDragged() {
        let drag = SamplerTrackDrag()
        drag.steps = [0: 100, 1: 140, 2: 100]
        let order = [2, 1, 0]
        func offsets(_ strip: Int, by width: CGFloat) -> [CGFloat] {
            drag.move(strip, from: .zero, by: CGSize(width: width, height: 0), in: order)
            return order.enumerated().map { drag.offset(of: $1, at: $0) }
        }
        #expect(offsets(2, by: 60) == [60, 0, 0] && drag.moved?.end == 0)
        #expect(offsets(2, by: 80) == [80, -100, 0] && drag.moved?.end == 1)
        #expect(offsets(2, by: 195) == [195, -100, -100] && offsets(2, by: 999) == [240, -100, -100] && drag.moved?.end == 2)
        drag.end()
        #expect(offsets(0, by: -60) == [0, 0, -60] && offsets(0, by: -200) == [100, 100, -200] && offsets(0, by: -999) == [100, 100, -240])
        drag.end()
        // The wide one leaves more room.
        #expect(offsets(1, by: 60) == [0, 60, -140] && offsets(1, by: -60) == [140, -60, 0])
    }

    /// What 32 notes take of a core. Only worth something once optimized.
    @Test(arguments: [1, 2, 6, 8]) func manyChannelsAtOnce(channels: Int) throws {
        let tone = (0..<480_000).map { Float(sin(Double($0) * 0.05)) * 0.01 }, room = Room(.surround71, [try sample(.init(repeating: tone, count: channels))])
        for note in 44..<76 { room.renderer.send(.press(note: note, tracks: 1)) }
        _ = room.render(960)
        let time = ContinuousClock().measure { _ = room.render(9600) }
        print("SAMPLER COST: 32 notes of \(channels) channels, \(Int((time / .milliseconds(200) * 100).rounded())) % of a core")
        #expect(room.render(480).allSatisfy { $0.allSatisfy(\.isFinite) })
    }
}

private extension SamplerModel { func effects(ofMaster: Void) -> EffectChain { player.effects[SamplerRenderer.master] } }

private final class ClickableHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor @Suite(.serialized) struct SurroundPanelTests {
    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] { (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) } }

    private func picture(_ name: String, of window: NSWindow) throws {
        guard let path = ProcessInfo.processInfo.environment[name] else { return }
        let content = try #require(window.contentView), picture = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    private func wait(until condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: location)
    }

    @Test func panelMovesTheSources() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        Room.put([try flat(0.3), try flat(0.3, 0.2), try flat(0.1, 0.1)], in: sampler)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 827), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = ClickableHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && sampler.surround.masterFrame != nil }
        try await Task.sleep(for: .milliseconds(300))
        func send(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) async throws {
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(20))
        }
        func click(_ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) async throws {
            try await send(.leftMouseDown, point, flags)
            try await send(.leftMouseUp, point, flags)
            try await Task.sleep(for: .milliseconds(100))
        }
        func drag(_ points: [CGPoint]) async throws {
            try await send(.leftMouseDown, points[0])
            for point in points.dropFirst() { try await send(.leftMouseDragged, point) }
            try await send(.leftMouseUp, points[points.count - 1])
            try await Task.sleep(for: .milliseconds(100))
        }
        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                NSApp.postEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                              characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)), atStart: false)
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        func middle(of module: SamplerModule) -> CGPoint {
            let size = CGSize(width: content.bounds.width - 20, height: content.bounds.height - 20 - SamplerTopBar.height), frame = SamplerTiling(sampler.layout.arrangement, sampler.moduleState, in: size).frames[module]!
            return CGPoint(x: frame.midX + 10, y: content.bounds.height - SamplerTopBar.height - 10 - frame.midY)
        }
        // The button is at the end of the effects, in the middle under the master.
        let frames = views(ResettableNSSlider.self, in: content).map { $0.convert($0.bounds, to: nil) }, before = frames
        let master = try #require(views(ResettableNSSlider.self, in: content).first { $0.accessibilityLabel() == "Volume, Master" })
        let strip = try #require(sampler.surround.masterFrame), button = CGPoint(x: strip.midX + 10, y: middle(of: .effects).y)
        #expect(master.convert(master.bounds, to: nil).minX > strip.minX)
        try picture("SURROUND_CLOSED_PICTURE", of: window)
        try await click(button)
        #expect(sampler.surround.isShown)
        try await wait { views(SurroundPanelHostView.self, in: content).count == 1 }
        try await Task.sleep(for: .milliseconds(200))
        // Nothing has moved under it.
        #expect(views(ResettableNSSlider.self, in: content).map { $0.convert($0.bounds, to: nil) } == before)
        let host = views(SurroundPanelHostView.self, in: content)[0]
        #expect(host.convert(host.bounds, to: nil).maxX <= strip.minX + 10, "the master is still seen")
        let stage = try #require(views(SurroundStageNSView.self, in: host).first)
        #expect(abs(stage.bounds.width - stage.bounds.height) < 2 && stage.bounds.width > 250, "\(stage.bounds)")
        func place(_ x: Double, _ y: Double) -> CGPoint {
            let side = stage.bounds.width - 54
            return stage.convert(CGPoint(x: stage.bounds.midX + x * side / 2, y: stage.bounds.midY + y * side / 2), to: nil)
        }
        func position(_ track: Int, _ side: SurroundSourceID.Side) -> SIMD2<Double> { sampler.surround.state[.init(track: track, side: side)].position }
        try picture("SURROUND_STEREO_PICTURE", of: window)
        #expect(sampler.selectedSources.map(\.side) == [.mono])
        sampler.editRoom { $0.format = .surround51 }
        // Dragged, one alone. Then both sides of a sound, in one step to undo.
        try await drag([place(0, 1), place(-0.2, 0.5), place(-0.5, 0)])
        #expect(distance(position(0, .mono), SIMD2(-0.5, 0)) < 0.05, "\(position(0, .mono))")
        sampler.selectSources(sampler.sources(ofTrack: 1))
        try await Task.sleep(for: .milliseconds(100))
        #expect(sampler.selection == 1)
        // On top of those of the third track, which are in the same place.
        try await drag([place(-1, 1), place(-0.8, 0.5), place(-0.6, 0.2)])
        #expect(distance(position(1, .left), SIMD2(-0.6, 0.2)) < 0.05 && distance(position(1, .right), SIMD2(1, 0.2)) < 0.05 && position(2, .left) == SIMD2(-1, 1))
        #expect(sampler.undo() && position(1, .left) == SIMD2(-1, 1) && sampler.redo())
        // More than one, then all, then none.
        try await click(place(-0.5, 0), .shift)
        #expect(sampler.selectedSources.count == 3)
        try await key("a", 0, .command)
        #expect(sampler.selectedSources.count == 5)
        try await click(place(0.3, -0.7))
        #expect(sampler.selectedSources.isEmpty)
        try await drag([place(-0.75, 0.35), place(-0.6, 0.1), place(-0.3, -0.2)])
        #expect(sampler.selectedSources.map(\.track) == [0, 1], "\(sampler.selectedSources)")
        // A line drawn by hand.
        sampler.selectSources([.init(track: 0, side: .mono)])
        sampler.surround.isDrawing = true
        try await Task.sleep(for: .milliseconds(100))
        try await drag((0...30).map { place(-0.7 + Double($0) / 20, 0.4 * sin(Double($0) / 3)) })
        let drawn = sampler.surround.state[.init(track: 0, side: .mono)]
        #expect(drawn.path != nil && !sampler.surround.isDrawing && abs(drawn.size - 0.75) < 0.06, "\(drawn.size)")
        // ⌫ takes the line, never the sound.
        try await key("\u{7F}", 51)
        #expect(sampler.surround.state[.init(track: 0, side: .mono)].path == nil && sampler.tracks[0].sample != nil && sampler.undo())
        // Heard, with everything moving.
        sampler.selectSources(sampler.sources(ofTrack: 1))
        sampler.follow(.circle)
        sampler.selectSources([.init(track: 2, side: .left)])
        sampler.follow(.star)
        sampler.selectSources([.init(track: 2, side: .right)])
        sampler.follow(.spinningPendulum)
        let volume = model.volume
        defer { model.volume = volume }
        model.volume = 0
        sampler.press(60)
        try await wait { sampler.player.hasNotes }
        try await Task.sleep(for: .milliseconds(1200))
        try picture("SURROUND_51_PICTURE", of: window)
        #expect(sampler.player.renderer.clocks[SurroundSourceID(track: 1, side: .left).index].cycles > 0.1)
        sampler.editRoom { $0.format = .surround71 }
        // The notes have stopped. The next one is heard on all of them, but the LFE, which nothing is sent to.
        #expect(!sampler.player.hasNotes)
        sampler.releaseAll()
        sampler.press(60)
        try await wait { sampler.player.hasNotes }
        var heard = SIMD8<Float>.zero
        for _ in 0..<150 {
            let peaks = sampler.player.renderer.roomOutput.takeMixPeaks(channels: 8)
            for channel in 0..<8 { heard[channel] = max(heard[channel], peaks[channel]) }
            try await Task.sleep(for: .milliseconds(10))
        }
        let speakers = ChannelFormat.surround71.speakers
        for (channel, speaker) in speakers.enumerated() { #expect(speaker == .lfe ? heard[channel] == 0 : heard[channel] > 0.001, "\(speaker) \(heard[channel])") }
        // Drawn while everything moves.
        let clock = ContinuousClock(), drawing = clock.measure { for _ in 0..<50 { stage.updateLayer() } } / 50
        #expect(drawing < .milliseconds(8), "\(drawing)")
        var turns = 0
        let began = clock.now
        while began.duration(to: clock.now) < .seconds(1) {
            try await Task.sleep(for: .milliseconds(1))
            turns += 1
        }
        print("SURROUND TIMES drawing \(drawing), main thread turns \(turns)/s, visible \(window.occlusionState.contains(.visible))")
        try picture("SURROUND_71_PICTURE", of: window)
        #expect(sampler.player.error == nil)
        sampler.releaseAll()
        // At a side.
        let start = sampler.layout.arrangement, others = try #require(start.tile.removing(.mixer))
        sampler.layout.set(try #require(start.with(others.inserting(.mixer, .right, of: Set(others.modules)))))
        try await Task.sleep(for: .milliseconds(600))
        try picture("SURROUND_SIDE_PICTURE", of: window)
        let aside = views(SurroundPanelHostView.self, in: content)[0], mixer = views(ResettableNSSlider.self, in: content).filter { ($0.accessibilityLabel() ?? "").hasPrefix("Volume, ") }
        #expect(aside.convert(aside.bounds, to: nil).minY > middle(of: .effects).y + 11, "its button is still seen")
        #expect(mixer.count == 9 && mixer.allSatisfy { $0.convert($0.bounds, to: nil).minX > aside.convert(aside.bounds, to: nil).maxX })
        sampler.layout.set(start)
        try await Task.sleep(for: .milliseconds(400))
        // Esc closes it, not the window. All stays as it is.
        try await key("\u{1B}", 53)
        #expect(!sampler.surround.isShown && window.isVisible && sampler.surround.isUsed)
        try picture("SURROUND_USED_PICTURE", of: window)
        // The mixer folded, it still opens, from the end of the effects.
        sampler.isMixerShown = false
        try await Task.sleep(for: .milliseconds(400))
        let end = CGPoint(x: content.bounds.width - 10 - 30, y: middle(of: .effects).y)
        try await click(end)
        #expect(sampler.surround.isShown && views(SurroundPanelHostView.self, in: content).count == 1)
        try picture("SURROUND_FOLDED_PICTURE", of: window)
        try await click(end)
        #expect(!sampler.surround.isShown)
        _ = frames
    }
    /// Mono, stereo, 5.1 and 7.1 together: each with its meter, its waveform and its channels in the panel.
    @Test func multichannelTracksAreShown() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        let style = model.meterStyle, volume = model.volume
        defer { (model.meterStyle, model.volume) = (style, volume) }
        model.volume = 0
        func waves(_ format: ChannelFormat) throws -> SampleData {
            let count = format.channelCount
            let channels = (0..<count).map { channel in (0..<192_000).map { Float(sin(Double($0) * 0.01 * Double(channel + 1)) * exp(-Double($0 % 48_000) / 30_000)) * (0.9 - 0.09 * Float(channel)) } }
            return try sample(channels, speakers: format.speakers)
        }
        Room.put([try flat(0.3), try flat(0.3, 0.2), try waves(.surround51), try waves(.surround71)], in: sampler)
        #expect(sampler.surround.state.chosenFormat != nil || sampler.surround.state.format == .surround71)
        sampler.editRoom { $0.chosenFormat = nil }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 827), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = ClickableHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { sampler.surround.masterFrame != nil }
        sampler.playsAllTracks = true
        for (name, style) in [("CLASSIC", MeterStyle.classic), ("ANALOG", .analog)] {
            model.meterStyle = style
            sampler.selection = name == "CLASSIC" ? 2 : 3
            sampler.press(60)
            try await wait { sampler.player.hasNotes }
            try await Task.sleep(for: .milliseconds(500))
            #expect(sampler.player.error == nil)
            try picture("MULTI_\(name)_PICTURE", of: window)
            sampler.releaseAll()
        }
        sampler.selectSources(sampler.sources(ofTrack: 3))
        sampler.surround.isShown = true
        try await wait { !views(SurroundPanelHostView.self, in: content).isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        try picture("MULTI_PANEL_PICTURE", of: window)
        sampler.selectSources([.init(track: 2, side: .center), .init(track: 2, side: .leftSurround)])
        try await Task.sleep(for: .milliseconds(200))
        try picture("MULTI_CHANNEL_PICTURE", of: window)
        sampler.surround.isShown = false
        // At a side, then all of them in 7.1.
        let start = sampler.layout.arrangement, others = try #require(start.tile.removing(.mixer))
        sampler.layout.set(try #require(start.with(others.inserting(.mixer, .right, of: Set(others.modules)))))
        try await Task.sleep(for: .milliseconds(600))
        try picture("MULTI_SIDE_PICTURE", of: window)
        sampler.layout.set(start)
        let wide = try waves(.surround71)
        Room.put(.init(repeating: wide, count: 8), in: sampler)
        sampler.surround.isShown = true
        try await Task.sleep(for: .milliseconds(600))
        try picture("MULTI_ALL_PICTURE", of: window)
        // Those of the layout before may still be leaving.
        try await wait { views(ResettableNSSlider.self, in: content).count { ($0.accessibilityLabel() ?? "").hasPrefix("Volume, ") } == 9 }
    }
    /// The frequency under the LFE's knob: dimmed while nothing is sent, dragged in one step to undo.
    @Test func lowPassIsDragged() async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite"))), sampler = model.sampler
        Room.put([try flat(0.3, 0.3)], in: sampler)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 827), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = ClickableHostingView(rootView: SamplerView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let content = try #require(window.contentView)
        try await wait { model.window.sampler === window && sampler.surround.masterFrame != nil }
        sampler.selectSources(sampler.sources(ofTrack: 0))
        sampler.surround.isShown = true
        try await wait { views(PillNSSlider.self, in: content).count == 1 }
        let slider = views(PillNSSlider.self, in: content)[0], left = SurroundSourceID(track: 0, side: .left), right = SurroundSourceID(track: 0, side: .right)
        func cutoffs() -> [Double] { [left, right].map { sampler.surround.state[$0].lfeCutoff } }
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ flags: NSEvent.ModifierFlags = []) async throws {
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: slider.convert(CGPoint(x: x, y: slider.bounds.midY), to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(20))
        }
        // In stereo there's no LFE.
        #expect(!slider.isEnabled && slider.text == "80 Hz")
        try picture("LFE_STEREO_PICTURE", of: window)
        sampler.editRoom { $0.format = .surround51 }
        try await wait { slider.isEnabled }
        try await Task.sleep(for: .milliseconds(300))
        try picture("LFE_OFF_PICTURE", of: window)
        sampler.setSources(\.lfe, to: 0.6)
        try await send(.leftMouseDown, 30)
        for x in [35.0, 45, 58] { try await send(.leftMouseDragged, x) }
        try await send(.leftMouseUp, 58)
        try await Task.sleep(for: .milliseconds(400))
        // A fifth of the way further, for both sides.
        #expect(cutoffs() == [127, 127] && slider.text == "127 Hz", "\(cutoffs()) \(slider.bounds)")
        try picture("LFE_ON_PICTURE", of: window)
        #expect(sampler.undo() && cutoffs() == [80, 80] && sampler.surround.state[left].lfe == 0.6 && sampler.redo() && cutoffs() == [127, 127])
        try await send(.leftMouseDown, 30, .option)
        try await send(.leftMouseUp, 30, .option)
        try await wait { cutoffs() == [80, 80] }
        let host = views(SurroundPanelHostView.self, in: content)[0], frame = slider.convert(slider.bounds, to: host)
        #expect(host.bounds.insetBy(dx: 9, dy: 9).contains(frame), "\(frame) in \(host.bounds)")
    }
}
