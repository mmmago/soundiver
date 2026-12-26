import Foundation

/// What of a track's sound is played: from S to E, with a fade in after S and a fade out before E. In frames of the sound.
/// Looping, the note goes back to the start of the loop each time it reaches its end, for as long as it's heard: E is never reached.
/// Each fade is a line from silence to full level that can be bent: `curve` 0 is straight, 1 rises at once, -1 waits for the end.
struct SampleRegion: Codable, Equatable, Sendable {
    /// The least there is between S and E, and in the loop.
    static let shortest = 64
    /// The exponent of a line bent all the way.
    private static let sharpest = 8.0

    let frames: Int
    private(set) var start = 0
    private(set) var end: Int
    private(set) var fadeIn = 0
    private(set) var fadeOut = 0
    private(set) var fadeInCurve = 0.0
    private(set) var fadeOutCurve = 0.0

    var isLooping = false
    /// Between S and E, and on them until they're moved.
    private(set) var loopStart = 0
    private(set) var loopEnd: Int
    /// What was asked for. A loop that gets shorter doesn't forget it.
    private var wantedCrossfade = 480

    init(frames: Int) {
        self.frames = frames
        end = frames
        loopEnd = frames
    }

    var length: Int { end - start }
    var loopLength: Int { loopEnd - loopStart }
    /// How long the end of the loop is mixed with its start, half of it at most. What was mixed isn't heard again: the loop is that much shorter.
    var crossfade: Int { min(wantedCrossfade, loopLength / 2) }

    // MARK: Editing

    mutating func moveStart(to frame: Int) {
        let isLoopOnIt = loopStart == start
        start = frame.clamped(0, max(0, end - Self.shortest))
        loopStart = isLoopOnIt ? start : max(loopStart, start)
        loopEnd = max(loopEnd, min(end, loopStart + Self.shortest))
        // The fade on the side that moves gives way first.
        fadeIn = min(fadeIn, max(0, length - fadeOut))
        fadeOut = min(fadeOut, length)
    }

    mutating func moveEnd(to frame: Int) {
        let isLoopOnIt = loopEnd == end
        end = frame.clamped(min(frames, start + Self.shortest), frames)
        loopEnd = isLoopOnIt ? end : min(loopEnd, end)
        loopStart = min(loopStart, max(start, loopEnd - Self.shortest))
        fadeOut = min(fadeOut, max(0, length - fadeIn))
        fadeIn = min(fadeIn, length)
    }

    mutating func moveLoopStart(to frame: Int) { loopStart = frame.clamped(start, max(start, loopEnd - Self.shortest)) }
    mutating func moveLoopEnd(to frame: Int) { loopEnd = frame.clamped(min(end, loopStart + Self.shortest), end) }
    mutating func setCrossfade(_ length: Int) { wantedCrossfade = length.clamped(0, loopLength / 2) }

    /// The fades never overlap.
    mutating func setFadeIn(_ length: Int) { fadeIn = length.clamped(0, self.length - fadeOut) }
    mutating func setFadeOut(_ length: Int) { fadeOut = length.clamped(0, self.length - fadeIn) }

    /// Bends the line so that it goes through `level` at `frame`.
    mutating func bendFadeIn(through level: Double, at frame: Double) {
        if fadeIn > 0 { fadeInCurve = Self.curve(through: level, at: (frame - Double(start)) / Double(fadeIn)) }
    }

    mutating func bendFadeOut(through level: Double, at frame: Double) {
        if fadeOut > 0 { fadeOutCurve = Self.curve(through: level, at: (Double(end) - frame) / Double(fadeOut)) }
    }

    mutating func straightenFadeIn() { fadeInCurve = 0 }
    mutating func straightenFadeOut() { fadeOutCurve = 0 }

    private static func curve(through level: Double, at progress: Double) -> Double {
        // Neither end of the line can be moved.
        let progress = progress.clamped(0.02, 0.98), level = level.clamped(0.001, 0.999)
        return (-log(log(level) / log(progress)) / log(sharpest)).clamped(-1, 1)
    }

    // MARK: Portions

    /// What of a portion can be played: between S and E. nil when it's outside, or too short.
    func played(_ portion: Range<Int>) -> Range<Int>? {
        let range = portion.clamped(to: start..<end)
        return range.count >= Self.shortest ? range : nil
    }

    /// One of the portions in place of what is from S to E: with the same fades, as long as they fit, and it loops as a whole.
    func part(_ portion: Range<Int>) -> SampleRegion {
        var part = self
        (part.start, part.end) = (portion.lowerBound, portion.upperBound)
        (part.loopStart, part.loopEnd) = (part.start, part.end)
        part.fadeIn = min(fadeIn, part.length)
        part.fadeOut = min(fadeOut, part.length - part.fadeIn)
        return part
    }

    // MARK: Another sound

    /// The same for a sound of `frames`: S, E and the loop are as far along it, the fades last as long. `rate`: its sample rate over that of the sound this was made for.
    /// Nothing is out of its limits, whatever this has.
    func adapted(to frames: Int, rate: Double) -> SampleRegion {
        var result = SampleRegion(frames: max(0, frames))
        guard self.frames > 0, frames > 0 else { return result }
        func place(_ frame: Int) -> Int { Int((Double(frame) / Double(self.frames) * Double(frames)).clamped(0, Double(frames)).rounded()) }
        func time(_ length: Int) -> Int { Int((Double(length) * rate).clamped(0, Double(frames)).rounded()) }
        result.moveEnd(to: place(end))
        result.moveStart(to: place(start))
        result.moveLoopStart(to: place(loopStart))
        result.moveLoopEnd(to: place(loopEnd))
        result.setFadeIn(time(fadeIn))
        result.setFadeOut(time(fadeOut))
        (result.fadeInCurve, result.fadeOutCurve) = (fadeInCurve.clamped(-1, 1), fadeOutCurve.clamped(-1, 1))
        result.isLooping = isLooping
        result.wantedCrossfade = time(wantedCrossfade)
        return result
    }

    // MARK: Level

    private static func level(_ progress: Double, curve: Double) -> Double {
        guard progress > 0 else { return 0 }
        guard progress < 1 else { return 1 }
        return curve == 0 ? progress : pow(progress, pow(sharpest, -curve))
    }

    /// The gain of the fades at `frame`, 0 outside of S and E. Also read on the audio thread.
    func level(at frame: Double) -> Double {
        guard frame >= Double(start), frame < Double(end) else { return 0 }
        var level = 1.0
        if fadeIn > 0 { level *= Self.level((frame - Double(start)) / Double(fadeIn), curve: fadeInCurve) }
        if fadeOut > 0 { level *= Self.level((Double(end) - frame) / Double(fadeOut), curve: fadeOutCurve) }
        return level
    }
}
