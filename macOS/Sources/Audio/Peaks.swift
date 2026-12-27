import Accelerate
import AVFoundation

/// The lowest and highest sample of a stretch of audio. Includes zero, so that a waveform always touches its axis.
struct SampleRange: Equatable, Sendable {
    var low: Float = 0
    var high: Float = 0

    mutating func merge(_ other: SampleRange) {
        low = min(low, other.low)
        high = max(high, other.high)
    }
}

/// The small waveform of the file list: the lowest and highest sample of each slice of the file, all channels together.
struct Thumbnail: Equatable, Sendable {
    static let binCount = 200

    /// Loudest sample, 1 being full scale. The bins are stored relative to it so that quiet sounds keep their shape.
    let peak: Float
    let bins: [Int8]

    var data: Data {
        withUnsafeBytes(of: peak.bitPattern.littleEndian) { Data($0) } + bins.withUnsafeBytes { Data($0) }
    }

    init?(data: Data) {
        guard data.count == 4 + Self.binCount * 2 else { return nil }
        peak = Float(bitPattern: UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
        bins = data.dropFirst(4).map { Int8(bitPattern: $0) }
    }

    private static let window: AVAudioFrameCount = 8192

    /// Whether the thumbnail of this file is only made of a few windows of each slice.
    static func isSampled(_ file: AVAudioFile) -> Bool {
        file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM && Double(file.length) / Double(binCount) > Double(window) * 8
    }

    init(of url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        var ranges = [SampleRange](repeating: SampleRange(), count: Self.binCount)
        let total = file.length
        guard total > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let framesPerBin = Double(total) / Double(Self.binCount)
        let window = Self.window

        if Self.isSampled(file) {
            // Minutes long: a few windows of each slice show its shape, without reading gigabytes.
            let buffer = try file.makeBuffer(window)
            for bin in 0..<Self.binCount {
                for part in 0..<4 {
                    try Task.checkCancellation()
                    file.framePosition = min(total - 1, AVAudioFramePosition((Double(bin) + Double(part) / 4) * framesPerBin))
                    try file.read(into: buffer, frameCount: window)
                    ranges[bin].merge(buffer.range(0, Int(buffer.frameLength)))
                }
            }
        } else {
            let buffer = try file.makeBuffer(65536)
            var position = 0
            while position < total {
                try Task.checkCancellation()
                try file.read(into: buffer)
                let count = Int(buffer.frameLength)
                guard count > 0 else { break }
                var start = 0
                while start < count {
                    let bin = min(Self.binCount - 1, Int(Double(position + start) / framesPerBin))
                    let end = min(count, max(start + 1, Int((Double(bin + 1) * framesPerBin).rounded(.up)) - position))
                    let last = min(Self.binCount - 1, Int(Double(position + end - 1) / framesPerBin))
                    let range = buffer.range(start, end)
                    // In a sound of fewer samples than bins, one sample fills several.
                    for index in bin...max(bin, last) { ranges[index].merge(range) }
                    start = end
                }
                position += count
            }
            if total < Self.binCount {
                for bin in 1..<Self.binCount where ranges[bin] == SampleRange() { ranges[bin] = ranges[bin - 1] }
            }
        }
        let loudest = ranges.reduce(Float(0)) { max($0, -$1.low, $1.high) }
        let scale = loudest > 0 ? 127 / loudest : 0
        peak = loudest
        bins = ranges.flatMap { [Int8(($0.low * scale).rounded()), Int8(($0.high * scale).rounded())] }
    }
}

/// The big waveform: every channel, at a resolution good for the whole file and some zooming in.
struct WaveformData: Sendable {
    let frames: Int
    let sampleRate: Double
    let framesPerBin: Int
    /// What was done to the channels of the file.
    let conversion: ChannelConversion
    /// What the channels are, when it's known: the format it was converted to, or else the one the file was made with.
    let layout: ChannelFormat?
    /// One array per channel. Shorter than the file while it's still being read.
    fileprivate(set) var channels: [[SampleRange]]
    /// With two channels, their bins at each of `measuredWidths`, which can't be worked out from those of `channels`.
    fileprivate var widened: [[[SampleRange]]] = []
    private static let measuredWidths = [0, 0.5, 2, 4].map { StereoWidth($0) }
    /// Loudest sample so far, 1 being full scale, without the width.
    fileprivate(set) var peak: Float = 0

    /// The bins of a channel, at a width that only changes a sound with two channels.
    func bins(of channel: Int, width: StereoWidth) -> WidenedBins {
        let plain = channels[channel]
        guard !width.isNormal, !widened.isEmpty else { return WidenedBins(lower: plain, upper: plain, fraction: 0) }
        var measured = zip(Self.measuredWidths, widened).map { (amount: $0.amount, bins: $1[channel]) }
        measured.insert((1, plain), at: measured.firstIndex { $0.amount > 1 } ?? measured.endIndex)
        let next = max(1, measured.firstIndex { $0.amount >= width.amount } ?? measured.count - 1)
        let (lower, upper) = (measured[next - 1], measured[next])
        return WidenedBins(lower: lower.bins, upper: upper.bins, fraction: Float((width.amount - lower.amount) / (upper.amount - lower.amount)))
    }

    /// What the channels are shown as. Without a conversion or a known layout, three to five channels can be anything, such as the
    /// microphones of a recorder: nil, and so are those that the recorder named.
    func shownLayout(isNamed: Bool) -> ChannelFormat? {
        let format = layout ?? (isNamed ? nil : [ChannelFormat.stereo, .surround51].first { $0.channelCount == channels.count })
        return format?.channelCount == channels.count ? format : nil
    }

    /// The channels from the first shown to the last: in the order of film when their speakers are known, or else as in the file.
    func shownOrder(isNamed: Bool) -> [Int] { shownLayout(isNamed: isNamed)?.filmOrder ?? Array(channels.indices) }

    /// Reads the file and gives what it has so far as it goes, then the whole waveform.
    static func load(_ url: URL, converting conversion: ChannelConversion = .init()) -> AsyncThrowingStream<WaveformData, any Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let file = try AVAudioFile(forReading: url)
                    let total = Int(file.length)
                    let framesPerBin = max(32, (total + 199_999) / 200_000)
                    let map = conversion.map(from: Int(file.processingFormat.channelCount))
                    var data = WaveformData(frames: total, sampleRate: file.processingFormat.sampleRate, framesPerBin: framesPerBin,
                                            conversion: conversion, layout: conversion.layout(from: Int(file.processingFormat.channelCount)),
                                            channels: .init(repeating: [], count: map.gains.count))
                    let widths = map.gains.count == 2 ? measuredWidths.map(\.map) : []
                    data.widened = .init(repeating: .init(repeating: [], count: 2), count: widths.count)
                    let buffer = try file.makeBuffer(AVAudioFrameCount(max(1, 131_072 / framesPerBin) * framesPerBin))
                    var lastUpdate = ContinuousClock.now
                    while file.framePosition < file.length {
                        try Task.checkCancellation()
                        try buffer.fill(from: file)
                        let count = Int(buffer.frameLength)
                        guard count > 0 else { break }
                        let converted = try map.applied(to: buffer)
                        for channel in data.channels.indices {
                            for start in stride(from: 0, to: count, by: framesPerBin) {
                                let range = converted.range(start, min(count, start + framesPerBin), channel: channel)
                                data.channels[channel].append(range)
                                data.peak = max(data.peak, -range.low, range.high)
                            }
                        }
                        for (index, width) in widths.enumerated() {
                            let wide = try width.applied(to: converted)
                            for channel in 0..<2 {
                                for start in stride(from: 0, to: count, by: framesPerBin) {
                                    data.widened[index][channel].append(wide.range(start, min(count, start + framesPerBin), channel: channel))
                                }
                            }
                        }
                        if lastUpdate.duration(to: .now) > .milliseconds(150) {
                            continuation.yield(data)
                            lastUpdate = .now
                        }
                    }
                    continuation.yield(data)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The samples themselves, for when the view is zoomed in closer than `WaveformData`.
struct WaveformDetail: Sendable {
    let range: Range<Int>
    let channels: [[Float]]

    func samples(of channel: Int, width: StereoWidth) -> WidenedSamples {
        WidenedSamples(own: channels[channel], other: width.isNormal || channels.count != 2 ? nil : channels[1 - channel], levels: width.levels)
    }

    @concurrent static func load(_ url: URL, _ range: Range<Int>, converting conversion: ChannelConversion = .init()) async throws -> WaveformDetail {
        let file = try AVAudioFile(forReading: url)
        file.framePosition = AVAudioFramePosition(range.lowerBound)
        let source = try file.makeBuffer(AVAudioFrameCount(range.count))
        try source.fill(from: file)
        let buffer = try conversion.map(from: Int(source.format.channelCount)).applied(to: source)
        let count = Int(buffer.frameLength)
        let channels = (0..<Int(buffer.format.channelCount)).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: count)) }
        return WaveformDetail(range: range.lowerBound..<range.lowerBound + count, channels: channels)
    }
}

extension AVAudioFile {
    func makeBuffer(_ frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: frames) else { throw CocoaError(.fileReadCorruptFile) }
        return buffer
    }
}

extension AVAudioPCMBuffer {
    /// `AVAudioFile.read` may stop before the buffer is full. This goes on until it is, or the file ends.
    func fill(from file: AVAudioFile, limit: AVAudioFrameCount? = nil) throws {
        let wanted = min(limit ?? frameCapacity, frameCapacity)
        frameLength = 0
        guard file.framePosition < file.length else { return }
        try file.read(into: self, frameCount: wanted)
        guard frameLength < wanted, frameLength > 0, file.framePosition < file.length else { return }
        let rest = try file.makeBuffer(wanted)
        while frameLength < wanted, file.framePosition < file.length {
            try file.read(into: rest, frameCount: wanted - frameLength)
            guard rest.frameLength > 0 else { return }
            for channel in 0..<Int(format.channelCount) {
                floatChannelData![channel].advanced(by: Int(frameLength)).update(from: rest.floatChannelData![channel], count: Int(rest.frameLength))
            }
            frameLength += rest.frameLength
        }
    }

    func range(_ start: Int, _ end: Int, channel: Int) -> SampleRange {
        var low: Float = 0, high: Float = 0
        guard end > start, let samples = floatChannelData?[channel] else { return SampleRange() }
        vDSP_minv(samples + start, 1, &low, vDSP_Length(end - start))
        vDSP_maxv(samples + start, 1, &high, vDSP_Length(end - start))
        return SampleRange(low: min(0, low), high: max(0, high))
    }

    func range(_ start: Int, _ end: Int) -> SampleRange {
        (0..<Int(format.channelCount)).reduce(into: SampleRange()) { $0.merge(range(start, end, channel: $1)) }
    }
}
