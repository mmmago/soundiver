import AppKit
import Observation
import os
import Testing
@testable import Soundiver

@Suite struct PencilStrokeTests {
    @Test func keepsWhatWasDrawnLast() {
        var stroke = PencilStroke(frame: 100, height: 0)
        stroke.go(to: 200, height: 0.5)
        stroke.go(to: 300, height: 1)
        #expect(stroke.points.map(\.frame) == [100, 200, 300])
        // Back over a part of it, which is drawn again; straight up, only the last height counts.
        stroke.go(to: 150, height: -1)
        #expect(stroke.points.map(\.frame) == [100, 150, 300] && stroke.points[1].height == -1)
        stroke.go(to: 150, height: -0.5)
        #expect(stroke.points.map(\.frame) == [100, 150, 300] && stroke.points[1].height == -0.5)
    }

    @Test func onlyKeepsThePointsThatMatter() {
        var straight = PencilStroke(frame: 0, height: 0), wave = straight
        for frame in 1...1000 {
            straight.go(to: frame, height: Double(frame) / 1000)
            wave.go(to: frame, height: sin(Double(frame) / 100))
        }
        #expect(straight.simplified(within: 0.01).points.map(\.frame) == [0, 1000])
        let kept = Envelope(wave.simplified(within: 0.01).points)
        #expect(kept.points.count < 60)
        #expect((0...1000).allSatisfy { abs(kept.height(at: Double($0)) - sin(Double($0) / 100)) <= 0.0101 })
    }

    /// What is around stays as it was, a bent line too, and nothing jumps.
    @Test func replacesOnlyWhatItCovers() {
        let line = Envelope([.init(frame: 0, height: -0.5, bend: 0.6), .init(frame: 10_000, height: 0.5)])
        var stroke = PencilStroke(frame: 4_000, height: 0.9)
        stroke.go(to: 6_000, height: 0.8)
        let drawn = stroke.applied(to: line, edge: 240, in: 0...10_000)
        for frame in [0, 1_000, 3_000, 3_760, 6_240, 8_000, 10_000].map(Double.init) { #expect(abs(drawn.height(at: frame) - line.height(at: frame)) < 0.001, "\(frame)") }
        #expect(abs(drawn.height(at: 4_000) - 0.9) < 0.001 && abs(drawn.height(at: 5_000) - 0.85) < 0.001)
        // To the ends of the sound, nothing is left of it.
        var whole = PencilStroke(frame: 0, height: 0.1)
        whole.go(to: 10_000, height: 0.2)
        #expect(whole.applied(to: line, edge: 240, in: 0...10_000).points.map(\.frame) == [0, 10_000])
    }
}

@MainActor @Suite struct LineDrawingTests {
    /// While a line is drawn, it's heard but no view is told: they'd lay out the whole window at each move of the mouse.
    @Test func viewsHearOfALineOnceItsDrawn() throws {
        let model = try AppModel(), told = OSAllocatedUnfairLock(initialState: false)
        let line = ClipGain([.init(frame: 100, height: 0.5)]), pitch = PitchLine(Envelope([.init(frame: 200, height: -0.5)]))
        withObservationTracking { _ = model.settings } onChange: { told.withLock { $0 = true } }
        model.draw(DrawnLines(clipGain: line, pitch: pitch))
        #expect(model.settings.clipGain == line && model.player.settings.clipGain == line && model.player.settings.pitchLine == pitch)
        #expect(!told.withLock { $0 })
        model.endDrawing()
        #expect(told.withLock { $0 })
    }
}

/// The pencil over the waveform, with the mouse. TEST_RUNNER_PENCIL_PICTURE=<file.png> draws it.
@MainActor @Suite struct WaveformPencilTests {
    @Test func drawsTheGainAndThePitch() async throws {
        let scratch = try Scratch()
        let source = try scratch.tone("a.wav", frequencies: [440], seconds: 1)
        var waveform: WaveformData?
        for try await data in WaveformData.load(source, converting: .init()) { waveform = data }
        let model = try AppModel(), frames = Double(try #require(waveform).frames)
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 230), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = WaveformNSView(model: model)
        window.contentView = view
        func show() {
            view.update(url: source, waveform: waveform, portions: model.portions, cursor: model.cursor, gain: 1, clipGain: model.settings.clipGain, pitchLine: model.settings.pitchLine,
                        isPlaying: false, waveColor: nil, highlightColor: nil, channelNames: [:], solo: [], transcript: nil)
        }
        // `x` from 0 to 1 along the sound, `height` as that of a line.
        func draw(_ places: [(Double, Double)], _ flags: NSEvent.ModifierFlags) {
            for (index, place) in places.enumerated() {
                let event = { (type: NSEvent.EventType) in
                    NSEvent.mouseEvent(with: type, location: CGPoint(x: place.0 * 1000, y: 100 + 100 * place.1 + 6), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                index == 0 ? view.mouseDown(with: event(.leftMouseDown)) : view.mouseDragged(with: event(.leftMouseDragged))
                if index == places.count - 1 { view.mouseUp(with: event(.leftMouseUp)) }
            }
            show()
        }
        var gain: Envelope { model.settings.clipGain.envelope }
        var pitch: Envelope { model.settings.pitchLine.envelope }
        func height(_ line: Envelope, _ x: Double) -> Double { line.height(at: frames * x) }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.03 }
        show()
        view.hasPencil = true

        // A wave: followed all along, and one step to undo.
        let wave = stride(from: 0.2, through: 0.6, by: 0.005).map { ($0, 0.6 * sin(($0 - 0.2) * 30)) }
        draw(wave, .command)
        #expect(wave.allSatisfy { near(height(gain, $0.0), $0.1) } && gain.points.count < wave.count && pitch.isEmpty)
        // 0 dB on both sides, as before.
        #expect(near(height(gain, 0.1), 0) && near(height(gain, 0.9), 0) && near(height(gain, 0.19), 0) && near(height(gain, 0.61), 0))
        if let path = ProcessInfo.processInfo.environment["PENCIL_PICTURE"] {
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
        #expect(model.undoEdit() && gain.isEmpty)
        #expect(model.redoEdit() && !gain.isEmpty)
        show()

        // ⌥ draws the pitch, from right to left as well; the gain stays.
        let drawn = gain
        draw([(0.8, 0.5), (0.7, 0.25), (0.6, 0), (0.5, -0.5)], .option)
        #expect(gain == drawn && near(height(pitch, 0.5), -0.5) && near(height(pitch, 0.7), 0.25) && near(height(pitch, 0.8), 0.5) && near(height(pitch, 0.9), 0))
        #expect(model.portions.isEmpty)

        // Put away, ⌘-drag bends or moves the line, as before.
        view.hasPencil = false
        model.settings.clipGain = ClipGain()
        show()
        draw([(0.2, 0), (0.25, -0.3), (0.3, -0.6)], .command)
        #expect(gain.points.count == 1)
    }
}
