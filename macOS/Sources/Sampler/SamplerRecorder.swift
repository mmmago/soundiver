import AVFoundation
import Synchronization

/// The last minute that the sampler played, always recorded, to be put on a track again: what the master gives, on all its speakers, before the listening volume.
/// The audio thread writes in a small ring in memory (`write`), and a queue of its own takes it from there to a file, a ring too: it never holds more than the minute, and
/// goes away with the app. In silence, it stands still after a few seconds: what was played before isn't pushed out by nothing.
final class SamplerRecorder: @unchecked Sendable {
    static let seconds = 60.0
    /// The minute as it's drawn.
    static let columns = 160
    /// How much of a silence is recorded, in seconds.
    static let patience = 5.0
    /// Under -80 dB.
    static let silence: Float = 0.0001
    /// Of the ring in memory, in frames: a power of two, over half a second at 192 kHz. The queue comes ten times a second.
    private static let room = 1 << 17

    struct Format: Equatable {
        let sampleRate: Double
        let speakers: [Speaker]
        /// Of the file, never more than the minute.
        var frames: Int { columnFrames * columns }
        var columnFrames: Int { max(1, Int(sampleRate * seconds / Double(columns))) }
    }

    /// Off during a bounce, which isn't played for the user and would come faster than it's written.
    private let isOn = Atomic<Bool>(true)
    /// One channel after the other.
    private let ring: UnsafeMutablePointer<Float>
    /// Since the launch, in frames.
    private let written = Atomic<Int>(0), saved = Atomic<Int>(0)
    /// Where the recording under way starts: another one starts with the first sound on other speakers, or at another rate. -1 before the first one.
    private let start = Atomic<Int>(-1)
    /// The loudest of each column once in stereo, on either side, as the bit patterns of positive floats, and the last column.
    private let peaks: UnsafeMutablePointer<Atomic<UInt32>>
    private let lastColumn = Atomic<Int>(-1)

    /// The audio thread's own.
    private var channels = 0, columnFrames = 1, patientFrames = 0
    private var startsAgain = false
    private var firstFrame = 0, column = -1
    private var quietFrames = Int.max

    /// The queue's own.
    private let queue = DispatchQueue(label: "Soundiver.SamplerRecorder", qos: .userInitiated)
    private var timer: (any DispatchSourceTimer)?
    private var file: File?
    private var format: Format?

    /// It has no name from the start: nothing is left of it once it's closed, or the app quits, even in a crash.
    private final class File {
        let format: Format
        let start: Int
        /// The first frame that is good: after one that couldn't be written, when the disk is full.
        var firstGood: Int
        private lazy var file = NamelessFile()

        init(_ format: Format, start: Int) {
            (self.format, self.start, firstGood) = (format, start, start)
        }

        /// How many frames follow each other in it from this one.
        func run(from position: Int) -> Int { format.frames - (position - start) % format.frames }

        private func offset(_ position: Int, _ channel: Int) -> Int { (channel * format.frames + (position - start) % format.frames) * MemoryLayout<Float>.stride }

        func write(_ samples: UnsafePointer<Float>, channel: Int, at position: Int, _ count: Int) -> Bool {
            file.write(samples, count * MemoryLayout<Float>.stride, at: offset(position, channel))
        }

        func read(_ samples: UnsafeMutablePointer<Float>, channel: Int, at position: Int, _ count: Int) -> Bool {
            file.read(samples, count * MemoryLayout<Float>.stride, at: offset(position, channel))
        }
    }

    init() {
        ring = .allocate(capacity: Self.room * SurroundLayout.mostChannels)
        ring.initialize(repeating: 0, count: Self.room * SurroundLayout.mostChannels)
        peaks = .allocate(capacity: Self.columns)
        for index in 0..<Self.columns { (peaks + index).initialize(to: Atomic(0)) }
    }

    deinit {
        timer?.cancel()
        ring.deallocate()
        peaks.deinitialize(count: Self.columns)
        peaks.deallocate()
    }

    // MARK: Around the audio thread

    /// Before rendering starts, never during. What was recorded stays until something is heard in the new format.
    func prepare(sampleRate: Double, speakers: [Speaker]) {
        let new = Format(sampleRate: sampleRate, speakers: speakers)
        queue.sync {
            save()
            startsAgain = file?.format != new
            format = new
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(20))
            timer.setEventHandler { [weak self] in self?.save() }
            timer.activate()
            self.timer = timer
        }
        (channels, columnFrames, patientFrames) = (min(speakers.count, SurroundLayout.mostChannels), new.columnFrames, Int(Self.patience * sampleRate))
        // It never starts with a silence.
        if startsAgain { quietFrames = .max }
    }

    /// Nothing renders any more, until the next `prepare`.
    func rest() {
        queue.async { [self] in
            save()
            timer?.cancel()
            timer = nil
        }
    }

    func setOn(_ isOn: Bool) { self.isOn.store(isOn, ordering: .relaxed) }

    // MARK: Audio thread

    /// `loudest`: the peak once in stereo, on either side. At most a block of the renderer.
    func write(_ buffers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, channels: Int, _ count: Int, loudest: Float, isQuiet: Bool) {
        guard isOn.load(ordering: .relaxed), channels == self.channels else { return }
        if isQuiet {
            guard quietFrames < patientFrames else { return }
            quietFrames += count
        } else {
            quietFrames = 0
        }
        let position = written.load(ordering: .relaxed)
        // The disk is late by more than the ring: this block is left out.
        guard position + count - saved.load(ordering: .acquiring) <= Self.room else { return }
        if startsAgain {
            (startsAgain, firstFrame, column) = (false, position, -1)
            start.store(position, ordering: .relaxed)
        }
        let place = position & (Self.room - 1), first = min(count, Self.room - place)
        for channel in 0..<channels {
            let ring = ring + channel * Self.room
            (ring + place).update(from: buffers[channel], count: first)
            if first < count { ring.update(from: buffers[channel] + first, count: count - first) }
        }
        written.store(position + count, ordering: .releasing)
        let column = (position - firstFrame) / columnFrames, slot = column % Self.columns
        if column != self.column {
            self.column = column
            peaks[slot].store(loudest.bitPattern, ordering: .relaxed)
            lastColumn.store(column, ordering: .releasing)
        } else {
            peaks[slot].max(loudest.bitPattern, ordering: .relaxed)
        }
    }

    // MARK: Main thread

    /// The loudest of each column, the last one at the end. nil: nothing was recorded there yet.
    var shownPeaks: [Float?] {
        let last = lastColumn.load(ordering: .acquiring)
        return (last - Self.columns + 1...last).map { column in
            guard column >= 0 else { return nil }
            return Float(bitPattern: peaks[column % Self.columns].load(ordering: .relaxed))
        }
    }

    /// What was recorded until now, without the silence around it, on the speakers it was played on. Only in memory, as every sound of the sampler.
    @concurrent func recording() async throws -> SampleData {
        let recorded = try await withCheckedThrowingContinuation { done in queue.async { done.resume(with: Result { try self.read() }) } }
        let samples = (0..<recorded.format.speakers.count).map { UnsafeBufferPointer(start: recorded.buffer.floatChannelData![$0], count: Int(recorded.buffer.frameLength)) }
        guard let first = samples.compactMap({ $0.firstIndex { abs($0) >= Self.silence } }).min(),
              let last = samples.compactMap({ $0.lastIndex { abs($0) >= Self.silence } }).max() else { throw SamplerError.nothingRecorded }
        let buffer = try Self.buffer(recorded.format, last + 1 - first)
        for (channel, samples) in samples.enumerated() { buffer.floatChannelData![channel].update(from: samples.baseAddress! + first, count: last + 1 - first) }
        return try SampleData(buffer, speakers: recorded.format.speakers)
    }

    // MARK: Queue

    /// Read once, by whoever asked for it.
    private struct Recorded: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
        let format: Format
    }

    private static func buffer(_ format: Format, _ frames: Int) throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: .float(sampleRate: format.sampleRate, channels: format.speakers.count), frameCapacity: AVAudioFrameCount(frames)) else { throw CocoaError(.fileReadUnknown) }
        buffer.frameLength = AVAudioFrameCount(frames)
        return buffer
    }

    /// From the memory to the file.
    private func save() {
        let end = written.load(ordering: .acquiring), start = start.load(ordering: .relaxed)
        guard start >= 0, let format else { return }
        // The one before was saved whole by `prepare`.
        if file?.start != start { file = File(format, start: start) }
        guard let file else { return }
        var position = saved.load(ordering: .relaxed)
        while position < end {
            let place = position & (Self.room - 1), count = min(end - position, Self.room - place, file.run(from: position))
            for channel in 0..<file.format.speakers.count where !file.write(ring + channel * Self.room + place, channel: channel, at: position, count) { file.firstGood = position + count }
            position += count
        }
        saved.store(end, ordering: .releasing)
    }

    private func read() throws -> Recorded {
        save()
        let end = saved.load(ordering: .relaxed)
        guard let file else { throw SamplerError.nothingRecorded }
        let start = max(file.firstGood, end - file.format.frames)
        guard start < end else { throw SamplerError.nothingRecorded }
        let buffer = try Self.buffer(file.format, end - start)
        var position = start
        while position < end {
            let count = min(end - position, file.run(from: position))
            for channel in 0..<file.format.speakers.count where !file.read(buffer.floatChannelData![channel] + (position - start), channel: channel, at: position, count) { throw CocoaError(.fileReadUnknown) }
            position += count
        }
        return Recorded(buffer: buffer, format: file.format)
    }
}
