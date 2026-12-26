import AVFoundation

/// The sound of a track of the sampler, rendered with the settings it had when it was sent, and kept in memory so that a key plays it at once.
/// Up to the 8 channels of 7.1, each known by its speaker. It never changes, and the audio thread reads it where it is.
final class SampleData: @unchecked Sendable, Equatable {
    /// The longest a track takes, in seconds.
    static let longest = 300.0

    private let buffer: AVAudioPCMBuffer
    let frames: Int
    let sampleRate: Double
    let channelCount: Int
    /// Of each channel, in the order of the file.
    let speakers: [Speaker]
    /// The channels from the first shown to the last, in the order of film.
    let shownOrder: [Int]
    /// What it is in the room, as shown: a source for each channel but the LFE.
    let sources: [SurroundSourceID.Side]
    let framesPerBin: Int
    /// One array per channel, for drawing.
    let bins: [[SampleRange]]
    /// Those of the main window that it was sent with, in its own frames.
    let portions: Portions

    /// `speakers` nil: the usual ones for that number of channels.
    init(_ buffer: AVAudioPCMBuffer, speakers: [Speaker]? = nil, portions: Portions = Portions()) throws {
        self.portions = portions
        frames = Int(buffer.frameLength)
        guard frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
        self.buffer = buffer
        sampleRate = buffer.format.sampleRate
        channelCount = Int(buffer.format.channelCount)
        let known = speakers ?? ChannelFormat.guess(channels: channelCount)?.speakers ?? []
        guard known.count == channelCount, Self.canHave(known) else { throw CocoaError(.fileReadCorruptFile) }
        self.speakers = known
        shownOrder = Speaker.filmOrder.compactMap { known.firstIndex(of: $0) }
        sources = shownOrder.compactMap { SurroundSourceID.Side(known[$0]) }
        let (frames, size) = (frames, max(32, (frames + 199_999) / 200_000))
        framesPerBin = size
        bins = (0..<channelCount).map { channel in
            stride(from: 0, to: frames, by: size).map { buffer.range($0, min(frames, $0 + size), channel: channel) }
        }
    }

    static func == (a: SampleData, b: SampleData) -> Bool { a === b }

    /// All of them have their place in the room, each its own, but for the LFE.
    private static func canHave(_ speakers: [Speaker]) -> Bool {
        speakers.count <= SurroundLayout.mostChannels && Set(speakers).count == speakers.count && speakers.allSatisfy { $0 == .lfe || SurroundSourceID.Side($0) != nil }
    }

    var channels: SamplerChannels { SamplerChannels(speakers, samples: samples) }

    /// Those of its track: a sound with one channel has both sides.
    var trackChannels: Int { max(2, channelCount) }

    var hasLFE: Bool { speakers.contains(.lfe) }

    /// The one that a source comes from: Ls or Lrs, for instance.
    func speaker(of side: SurroundSourceID.Side) -> Speaker { speakers.first { SurroundSourceID.Side($0) == side } ?? side.speaker }

    func samples(of channel: Int) -> UnsafePointer<Float> { UnsafePointer(buffer.floatChannelData![channel]) }

    /// The lowest and highest sample of a channel between two frames, from the bins when they're close enough.
    func range(of channel: Int, from start: Double, to end: Double) -> SampleRange {
        let first = max(0, Int(start)), last = min(frames, max(first + 1, Int(end)))
        guard first < last else { return SampleRange() }
        guard end - start >= Double(framesPerBin) else { return buffer.range(first, last, channel: channel) }
        return bins[channel][first / framesPerBin...(last - 1) / framesPerBin].reduce(into: SampleRange()) { $0.merge($1) }
    }

    /// Renders what the job says, as spotting it would, and reads it.
    @concurrent static func load(_ job: SpotJob) async throws -> SampleData {
        let source = try AVAudioFile(forReading: job.file)
        let whole = 0..<Int(source.length)
        var job = job
        func isTooLong(_ frames: Range<Int>) -> Bool { job.settings.playedLength(of: frames.clamped(to: whole)) > longest * source.processingFormat.sampleRate }
        // At least from the first portion to the last one.
        if isTooLong(job.frames ?? whole), let first = job.portions.start, let last = job.portions.end { job.frames = first..<last }
        guard !isTooLong(job.frames ?? whole) else { throw SamplerError.tooLong }
        let folder = URL.temporaryDirectory.appending(path: "SoundiverSampler-\(UUID().uuidString)", directoryHint: .isDirectory)
        // Only needed until it's in memory.
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try AVAudioFile(forReading: try await SpottedFiles.write(job, in: folder))
        let buffer = try file.makeBuffer(AVAudioFrameCount(file.length))
        try buffer.fill(from: file)
        let channels = Int(buffer.format.channelCount), portions = job.portions(from: source, to: buffer)
        guard channels > 2 else { return try SampleData(buffer, portions: portions) }
        let settings = job.settings, width = Int(source.processingFormat.channelCount), layout = settings.conversion.likelyLayout(from: width)
        let converted = settings.conversion.map(from: width).gains.count, kept = settings.spottedChannels.filter { $0 < converted }
        if let speakers = layout?.speakers, speakers.count == converted {
            let heard = kept.isEmpty ? speakers : kept.map { speakers[$0] }
            if heard.count == channels, canHave(heard) { return try SampleData(buffer, speakers: heard, portions: portions) }
        }
        // Some of the channels of something else: they're only known by their number.
        return try fitted(buffer, layout: kept.isEmpty ? layout : nil, portions: portions)
    }

    /// With the speakers of `layout`, or on those of the room when it has others. nil: they're only known by their number.
    static func fitted(_ buffer: AVAudioPCMBuffer, layout: ChannelFormat?, portions: Portions = Portions()) throws -> SampleData {
        let channels = Int(buffer.format.channelCount)
        guard channels > 2 else { return try SampleData(buffer, portions: portions) }
        if let speakers = layout?.speakers, speakers.count == channels, canHave(speakers) { return try SampleData(buffer, speakers: speakers, portions: portions) }
        let format = room(for: layout)
        return try SampleData(ChannelMap(converting: channels, layout: layout, to: format).applied(to: buffer), speakers: format.speakers, portions: portions)
    }

    // MARK: File

    /// One written by `write`.
    convenience init(file: URL, speakers: [Speaker]) throws {
        let file = try AVAudioFile(forReading: file)
        let buffer = try file.makeBuffer(AVAudioFrameCount(file.length))
        try buffer.fill(from: file)
        try self.init(buffer, speakers: speakers)
    }

    /// In 32-bit float, as it is in memory.
    func write(to file: URL) throws {
        let writer = try WAVWriter(url: file, sampleRate: Int(sampleRate.rounded()), channels: channelCount, encoding: .float32, description: "", speakers: speakers.count > 2 ? speakers.reduce(0) { $0 | $1.waveBit } : 0)
        try writer.write(buffer)
        try writer.close()
    }

    /// Where the sounds that have other speakers than those of the room go: heights, wides, Ambisonics. Those whose channels aren't known are heard in the middle, as anywhere.
    private static func room(for layout: ChannelFormat?) -> ChannelFormat {
        guard let layout else { return .stereo }
        guard layout.ambisonicOrder == nil else { return .surround70 }
        let hasLFE = layout.speakers.contains(where: \.isLFE)
        return layout.speakers.contains(.leftSideSurround) ? hasLFE ? .surround71 : .surround70 : hasLFE ? .surround51 : .surround50
    }
}

private extension SpotJob {
    /// Its portions in what was rendered of the file: the pitch and the speed change how long they last.
    func portions(from source: AVAudioFile, to rendered: AVAudioPCMBuffer) -> Portions {
        guard !portions.isEmpty else { return portions }
        let start = (frames ?? 0..<Int(source.length)).lowerBound, ratio = rendered.format.sampleRate / source.processingFormat.sampleRate
        func place(_ frame: Int) -> Int { frame > start ? Int((settings.playedLength(of: start..<frame) * ratio).rounded()) : 0 }
        let moved = Portions(portions.ranges.map { place($0.lowerBound)..<place($0.upperBound) }).relative(to: 0..<Int(rendered.frameLength))
        return Portions(Array(moved.ranges.prefix(SamplerPortionDraw.most)))
    }
}
