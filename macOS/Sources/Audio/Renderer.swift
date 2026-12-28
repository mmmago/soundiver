import Accelerate
import AVFoundation

/// What to play or send: a portion of a file, with the settings applied to it.
struct AudioSettings: Equatable, Sendable {
    var semitones: Double = 0
    var gain: Double = 0
    /// The line drawn over the waveform, in frames of the file, apart from `gain`. Only the shown sound has one: back to none with each sound.
    var clipGain = ClipGain()
    /// Semitones added to `semitones` along the sound, in frames of the file. Only the shown sound has one.
    var pitchLine = PitchLine()
    /// Changes the pitch without changing the length. Otherwise the sound plays faster or slower, like tape.
    var keepsLength = false
    /// Faster or slower without changing the pitch (a time stretch), on top of the pitch, whether the length is kept or not.
    var speedChange = SpeedChange()
    /// What the sound is converted to. nil leaves its channels as they are.
    var format: ChannelFormat?
    /// Two channels are middle and sides, decoded to left and right before the conversion.
    var decodesMS = false
    /// The balance of a sound with two channels once converted. Only the shown sound has one: back to the centre with each sound.
    var pan = StereoPan()
    /// The width of a sound with two channels once converted, before the pan. Only the shown sound has one, as the pan.
    var width = StereoWidth()
    /// What the file's channels are, when it says so (see `SourceLayout`). Set at each selection.
    var sourceLayout: ChannelFormat?
    /// What changes the pitch when the length is kept. nil is Apple's Time Pitch, which works as the sound plays.
    var program: PitchProgram?
    /// The effects a spotted sound goes through, after the pitch and gain. Empty while listening: the player has the chain itself.
    var effects: [EffectState] = []
    /// Only these channels, among those once converted, are spotted. Empty spots them all. Never set while listening:
    /// the player has its own solo.
    var spottedChannels: [Int] = []

    var pitchRatio: Double { pow(2, semitones / 12) }
    /// How much faster than normal the source is read like tape, without the pitch line and the speed change.
    var speed: Double { keepsLength ? 1 : pitchRatio }
    var linearGain: Float { Float(pow(10, gain / 20)) }
    /// The highest gain that leaves `peak` (1 being full scale) at least 0.5 dB under full scale, on the gain slider's 0.5 dB steps.
    static func gainBelowClipping(peak: Float) -> Double {
        guard peak > 0 else { return 24 }
        let gain = -0.5 - 20 * log10(Double(peak))
        return min(24, max(-24, (gain * 2).rounded(.down) / 2))
    }
    /// Whether the sound goes through the program, before it's heard or sent: for the pitch, the speed change, or both.
    var usesProgram: Bool { programPitches || programSpeeds }
    /// The program changes the pitch, with "Keep length". It can't follow the pitch line: a sound that has one is left to
    /// Apple's Time Pitch, the slider's pitch included.
    var programPitches: Bool { program != nil && keepsLength && shiftsPitch && pitchLine.isEmpty }
    /// The program changes the speed, when it reads `{speed}`. Without "Keep length", the pitch is then changed like tape in what it wrote.
    /// When the pitch is left to Time Pitch (a pitch line), so is the speed.
    var programSpeeds: Bool {
        guard let program, program.followsSpeed, !speedChange.isNormal else { return false }
        return !keepsLength || !shiftsPitch || programPitches
    }
    /// The pitch is changed somewhere.
    var shiftsPitch: Bool { semitones != 0 || !pitchLine.envelope.isFlat }

    /// What the program is asked for.
    var programChange: PitchChange {
        PitchChange(semitones: programPitches ? semitones : 0, speed: programSpeeds ? speedChange.ratio : 1)
    }

    /// How many frames of what the program wrote there are for each frame of the file.
    var programStretch: Double { programSpeeds ? 1 / speedChange.ratio : 1 }

    /// The settings of the file the program wrote from the file's frames starting at `start`: what is left to do, and the lines on its own frames.
    func afterProgram(from start: Int) -> AudioSettings {
        var settings = self
        let stretch = programStretch
        if programPitches { settings.semitones = 0 }
        settings.pitchLine = pitchLine.shifted(by: -start).scaled(by: stretch)
        if programSpeeds { settings.speedChange = SpeedChange() }
        settings.clipGain = clipGain.shifted(by: -start).scaled(by: stretch)
        settings.program = nil
        return settings
    }

    /// The pitch at `frame` of the file: the slider's and the line's.
    func semitones(at frame: Double) -> Double { semitones + pitchLine.semitones(at: frame) }

    /// How much faster than normal the source is read at `frame`.
    func speed(at frame: Double) -> Double { keepsLength ? 1 : pow(2, semitones(at: frame) / 12) }

    /// How long `frames` of the file last once played, in frames of the file at normal speed: like tape, and with the speed change.
    func playedLength(of frames: Range<Int>) -> Double {
        tapeLength(of: frames) / speedChange.ratio
    }

    /// Changes the length: like tape, or with the speed change.
    var changesLength: Bool { !keepsLength && shiftsPitch || !speedChange.isNormal }

    private func tapeLength(of frames: Range<Int>) -> Double {
        guard !keepsLength, !frames.isEmpty else { return Double(frames.count) }
        guard !pitchLine.isEmpty else { return Double(frames.count) / speed }
        let steps = min(frames.count, 4000), step = Double(frames.count) / Double(steps)
        return (0..<steps).reduce(0) { $0 + step / speed(at: Double(frames.lowerBound) + (Double($1) + 0.5) * step) }
    }

    var conversion: ChannelConversion { ChannelConversion(format: format, decodesMS: decodesMS, source: sourceLayout) }

    var image: StereoImage { StereoImage(pan: pan, width: width) }

    /// How many channels a sound has once converted, and reduced to `spottedChannels`.
    func channelCount(from source: Int) -> Int { channelMap(from: source).gains.count }

    /// The conversion of a file with `source` channels, the width and the pan, then only `spottedChannels`, when the converted sound has any of them.
    func channelMap(from source: Int) -> ChannelMap {
        let map = image.applied(to: conversion.map(from: source))
        let kept = spottedChannels.filter { map.gains.indices.contains($0) }
        guard !kept.isEmpty else { return map }
        return ChannelMap(gains: kept.map { map.gains[$0] })
    }
}

/// Writes a portion of a file, with its settings applied, to new WAVs.
enum Renderer {
    struct Output: Equatable, Sendable {
        var sampleRate: Double
        var encoding: WAVWriter.Encoding
        /// Frames of silence before the sound, for a DAW that can't be told where a clip goes.
        var silence = 0
    }

    /// One of the new files, with some of the channels of the source, once it's converted to the format of the settings.
    struct Part: Sendable {
        let url: URL
        let sourceChannels: Range<Int>
        /// Can be more than it takes from the source.
        let channels: Int
        /// WAV channel mask, see `WAVWriter`.
        var speakers: UInt32 = 0
    }

    /// `frames` is nil for the whole file. All the channels go through the settings together, so that they stay in phase
    /// from one part to another. Returns the length of the new files, in frames.
    @discardableResult
    @concurrent static func render(_ source: URL, frames: Range<Int>?, settings: AudioSettings, to parts: [Part], as output: Output, description: String = "") async throws -> Int {
        // The program writes a file of its own, as long as the source, that is then sent like an untouched one.
        if settings.usesProgram, let program = settings.program {
            let length = Int(try AVAudioFile(forReading: source).length)
            let frames = (frames ?? 0..<length).clamped(to: 0..<length)
            let pitched = try await PitchedFiles.shared.file(for: source, frames: frames, change: settings.programChange, program: program)
            // The new file starts where the part does, longer or shorter with the speed change.
            return try await render(pitched, frames: nil, settings: settings.afterProgram(from: frames.lowerBound), to: parts, as: output, description: description)
        }
        let file = try AVAudioFile(forReading: source)
        let frames = (frames ?? 0..<Int(file.length)).clamped(to: 0..<Int(file.length))
        guard !frames.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let conversion = settings.channelMap(from: Int(file.processingFormat.channelCount))
        let partsMap = ChannelMap(source: conversion.gains.count, parts: parts.map { ($0.sourceChannels, $0.channels) })
        // The effects get the converted channels, which are only shared between the parts after them.
        let effects = settings.effects.isEmpty ? nil : try await OfflineEffects.make(settings.effects, sampleRate: output.sampleRate, channels: conversion.gains.count)
        do {
            let length = try write(file, frames: frames, settings: settings, conversion: conversion, partsMap: partsMap, effects: effects, to: parts, as: output, description: description)
            await effects?.close()
            return length
        } catch {
            await effects?.close()
            throw error
        }
    }

    private static func write(_ file: AVAudioFile, frames: Range<Int>, settings: AudioSettings, conversion: ChannelMap, partsMap: ChannelMap, effects: OfflineEffects?,
                              to parts: [Part], as output: Output, description: String) throws -> Int {
        let sourceRate = file.processingFormat.sampleRate
        let map = effects == nil ? conversion.followed(by: partsMap) : conversion
        let reader = try Reader(file: file, frames: frames, map: map, gain: settings.linearGain, clipGain: settings.clipGain)
        var next = reader.next
        let start = Double(frames.lowerBound)
        // Frames of the file for each frame once the speed is changed.
        let stretch = settings.speedChange.ratio
        let pitches = settings.keepsLength && settings.shiftsPitch
        if pitches || stretch != 1 {
            // Only the speed change changes the length here: a frame rendered is `stretch` frames of the file.
            next = try PitchShifter(format: reader.format, frames: frames.count, rate: stretch, automated: pitches && !settings.pitchLine.isEmpty,
                                    semitones: { pitches ? settings.semitones(at: start + Double($0) * stretch) : 0 }, input: next).next
        }
        let stretched = PitchShifter.length(frames: frames.count, rate: stretch)
        if !settings.keepsLength, !settings.pitchLine.isEmpty {
            // Like tape, faster and slower along the line, then to the session's rate.
            let varispeed = try Varispeeder(format: reader.format, frames: stretched, speed: { settings.speed(at: start + $0 * stretch) }, input: next)
            next = varispeed.next
            if sourceRate != output.sampleRate {
                let length = Int((Double(varispeed.length) * output.sampleRate / sourceRate).rounded())
                next = try Resampler(from: sourceRate, to: output.sampleRate, channels: map.gains.count, length: length, input: next).next
            }
        } else {
            // Reading the source "too fast" is one sample rate conversion, along with the one to the session's rate.
            let effectiveRate = sourceRate * settings.speed
            if effectiveRate != output.sampleRate {
                let length = Int((Double(stretched) * output.sampleRate / effectiveRate).rounded())
                next = try Resampler(from: effectiveRate, to: output.sampleRate, channels: map.gains.count, length: length, input: next).next
            }
        }
        if let effects {
            next = EffectsStage(effects: effects, sampleRate: output.sampleRate, channels: map.gains.count, input: next).next
            next = Mapper(map: partsMap, sampleRate: output.sampleRate, input: next).next
        }

        let writers = try parts.map {
            try WAVWriter(url: $0.url, sampleRate: Int(output.sampleRate), channels: $0.channels, encoding: output.encoding, description: description, speakers: $0.speakers)
        }
        var length = 0
        while length < output.silence {
            try Task.checkCancellation()
            let count = min(output.silence - length, Int(blockSize))
            let block = silence(count, format: .float(sampleRate: output.sampleRate, channels: partsMap.gains.count))
            for writer in writers { try writer.write(block) }
            length += count
        }
        while let buffer = try next() {
            try Task.checkCancellation()
            var first = 0
            for (writer, part) in zip(writers, parts) {
                try writer.write(buffer, from: first)
                first += part.channels
            }
            length += Int(buffer.frameLength)
        }
        for writer in writers { try writer.close() }
        return length
    }

    private typealias Source = () throws -> AVAudioPCMBuffer?
    private static let blockSize: AVAudioFrameCount = 16384

    private static func silence(_ frames: Int, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        block.frameLength = block.frameCapacity
        for channel in 0..<Int(format.channelCount) { block.floatChannelData![channel].initialize(repeating: 0, count: frames) }
        return block
    }

    /// The effects, without their latency, so that the clip stays in sync. After the sound, their tail goes on until it has been
    /// silent for half a second, or for as long as they say it can last.
    private final class EffectsStage {
        private static let silence: Float = 0.00002
        private let effects: OfflineEffects
        private let format: AVAudioFormat
        private let input: Source
        private let quietLimit: Int
        /// The latency, still to be dropped from the start.
        private var toDrop: Int
        /// Fed after the sound: the latency, then the tail.
        private var silenceLeft: Int
        private var soundFrames = 0
        private var produced = 0
        private var ended = false
        private var ready: [AVAudioPCMBuffer] = []
        /// The tail's quiet blocks, kept until something louder comes after them.
        private var quiet: [AVAudioPCMBuffer] = []
        private var quietFrames = 0

        init(effects: OfflineEffects, sampleRate: Double, channels: Int, input: @escaping Source) {
            self.effects = effects
            self.input = input
            format = .float(sampleRate: sampleRate, channels: channels)
            quietLimit = Int(sampleRate / 2)
            toDrop = effects.latency
            silenceLeft = effects.latency + effects.tail
        }

        func next() throws -> AVAudioPCMBuffer? {
            while ready.isEmpty {
                let block: AVAudioPCMBuffer
                if !ended, let sound = try input() {
                    block = sound
                    soundFrames += Int(sound.frameLength)
                } else {
                    ended = true
                    guard silenceLeft > 0 else { break }
                    let count = min(silenceLeft, Int(blockSize))
                    block = Renderer.silence(count, format: format)
                    silenceLeft -= count
                }
                effects.process(block)
                guard let kept = drop(block) else { continue }
                let start = produced
                produced += Int(kept.frameLength)
                if !ended || start < soundFrames {
                    ready.append(kept)
                } else if peak(kept) > Self.silence {
                    ready = quiet + [kept]
                    quiet = []
                    quietFrames = 0
                } else {
                    quiet.append(kept)
                    quietFrames += Int(kept.frameLength)
                    if quietFrames >= quietLimit { silenceLeft = 0 }
                }
            }
            return ready.isEmpty ? nil : ready.removeFirst()
        }

        private func drop(_ block: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
            let length = Int(block.frameLength)
            guard toDrop > 0 else { return block }
            guard toDrop < length else {
                toDrop -= length
                return nil
            }
            let rest = AVAudioPCMBuffer(pcmFormat: block.format, frameCapacity: AVAudioFrameCount(length - toDrop))!
            rest.frameLength = rest.frameCapacity
            for channel in 0..<Int(block.format.channelCount) {
                rest.floatChannelData![channel].update(from: block.floatChannelData![channel] + toDrop, count: length - toDrop)
            }
            toDrop = 0
            return rest
        }

        private func peak(_ block: AVAudioPCMBuffer) -> Float {
            (0..<Int(block.format.channelCount)).reduce(0) { loudest, channel in
                var peak: Float = 0
                vDSP_maxmgv(block.floatChannelData![channel], 1, &peak, vDSP_Length(block.frameLength))
                return max(loudest, peak)
            }
        }
    }

    /// Shares the channels between the parts.
    private final class Mapper {
        private let map: ChannelMap
        private let format: AVAudioFormat
        private let input: Source

        init(map: ChannelMap, sampleRate: Double, input: @escaping Source) {
            self.map = map
            self.input = input
            format = .float(sampleRate: sampleRate, channels: map.gains.count)
        }

        func next() throws -> AVAudioPCMBuffer? {
            guard let block = try input() else { return nil }
            let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, block.frameLength))!
            map.apply(block, into: output)
            return output
        }
    }

    private final class Reader {
        let format: AVAudioFormat
        private let file: AVAudioFile
        private let map: ChannelMap
        private let gain: Float
        private let clipGain: ClipGain
        private let input: AVAudioPCMBuffer
        private var remaining: Int
        /// The frame of the file that the next block starts with.
        private var position: Int

        init(file: AVAudioFile, frames: Range<Int>, map: ChannelMap, gain: Float, clipGain: ClipGain) throws {
            self.file = file
            self.gain = gain
            self.clipGain = clipGain
            position = frames.lowerBound
            format = .float(sampleRate: file.processingFormat.sampleRate, channels: map.gains.count)
            self.map = map
            input = try file.makeBuffer(blockSize)
            remaining = frames.count
            file.framePosition = AVAudioFramePosition(frames.lowerBound)
        }

        func next() throws -> AVAudioPCMBuffer? {
            guard remaining > 0 else { return nil }
            try input.fill(from: file, limit: AVAudioFrameCount(min(remaining, Int(blockSize))))
            guard input.frameLength > 0 else { return nil }
            remaining -= Int(input.frameLength)
            let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: input.frameLength)!
            map.apply(input, into: output, gain: gain)
            clipGain.apply(to: output, from: position)
            position += Int(input.frameLength)
            return output
        }
    }

    private final class Resampler {
        private let converter: AVAudioConverter
        private let source: AVAudioFormat
        private let output: AVAudioFormat
        private let input: Source
        private var remaining: Int
        private var failure: (any Error)?
        /// The converter reads it after the callback that gave it has returned.
        private var current: AVAudioPCMBuffer?

        init(from: Double, to: Double, channels: Int, length: Int, input: @escaping Source) throws {
            output = .float(sampleRate: to, channels: channels)
            source = .float(sampleRate: from, channels: channels)
            guard let converter = AVAudioConverter(from: source, to: output) else {
                throw CocoaError(.featureUnsupported)
            }
            converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            converter.primeMethod = .normal
            self.converter = converter
            self.input = input
            remaining = length
        }

        func next() throws -> AVAudioPCMBuffer? {
            guard remaining > 0 else { return nil }
            let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: min(blockSize, AVAudioFrameCount(remaining)))!
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { [self] _, status in
                do {
                    // The converter only takes buffers that say they are at its own input rate.
                    if let block = try input(), let relabelled = AVAudioPCMBuffer(pcmFormat: source, bufferListNoCopy: block.audioBufferList) {
                        current = block
                        status.pointee = .haveData
                        return relabelled
                    }
                } catch { failure = error }
                status.pointee = .endOfStream
                return nil
            }
            if let failure = failure ?? error { throw failure }
            guard status != .error, buffer.frameLength > 0 else { return nil }
            remaining -= Int(buffer.frameLength)
            return buffer
        }
    }

    /// The same pitch unit as the preview, run offline. Following the pitch line, it's set again every `step` frames. Its rate is the
    /// speed change: `length(frames:rate:)` frames from `frames` of the source.
    private final class PitchShifter {
        private let engine = AVAudioEngine()
        private let player = AVAudioPlayerNode()
        private let pitch = AVAudioUnitTimePitch()
        private let input: Source
        private let output: AVAudioPCMBuffer
        private var remaining: Int
        private var ended = false
        /// The pitch at a frame rendered, nil when it doesn't change.
        private let semitones: ((Int) -> Double)?
        private let step: AVAudioFrameCount

        private let rate: Double

        static func length(frames: Int, rate: Double) -> Int { Int((Double(frames) / rate).rounded()) }

        init(format: AVAudioFormat, frames: Int, rate: Double = 1, automated: Bool, semitones: @escaping (Int) -> Double, input: @escaping Source) throws {
            self.input = input
            self.rate = rate
            remaining = Self.length(frames: frames, rate: rate)
            self.semitones = automated ? semitones : nil
            step = automated ? 256 : 4096
            pitch.pitch = Float(semitones(0) * 100)
            pitch.rate = Float(rate)
            pitch.overlap = 32
            engine.attach(player)
            engine.attach(pitch)
            engine.connect(player, to: pitch, format: format)
            // Not through the main mixer, which silences layouts of more than two channels it doesn't know.
            engine.connect(pitch, to: engine.outputNode, format: format)
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
            try engine.start()
            player.play()
        }

        private var queued = 0
        private var rendered = 0

        func next() throws -> AVAudioPCMBuffer? {
            while remaining > 0 {
                while !ended, Double(queued) < Double(rendered) * rate + 65536 {
                    if let block = try input() {
                        player.scheduleBuffer(block)
                        queued += Int(block.frameLength)
                    } else { ended = true }
                }
                if let semitones { pitch.pitch = Float(semitones(rendered) * 100) }
                guard try engine.renderOffline(step, to: output) == .success else { throw CocoaError(.featureUnsupported) }
                rendered += Int(output.frameLength)
                let count = min(remaining, Int(output.frameLength))
                guard count > 0 else { continue }
                remaining -= count
                let block = AVAudioPCMBuffer(pcmFormat: output.format, frameCapacity: AVAudioFrameCount(count))!
                block.frameLength = AVAudioFrameCount(count)
                for channel in 0..<Int(output.format.channelCount) {
                    block.floatChannelData![channel].update(from: output.floatChannelData![channel], count: count)
                }
                return block
            }
            return nil
        }
    }

    /// Like tape along the pitch line: Apple's Varispeed run offline, its rate set again every `step` frames from where it is in
    /// the source. Gives `length` frames at the source's rate.
    private final class Varispeeder {
        private static let step: AVAudioFrameCount = 256
        let length: Int
        private let engine = AVAudioEngine()
        private let player = AVAudioPlayerNode()
        private let varispeed = AVAudioUnitVarispeed()
        private let input: Source
        private let speed: (Double) -> Double
        private let output: AVAudioPCMBuffer
        private var remaining: Int
        private var ended = false
        private var queued = 0
        /// How far into the source it has read, in frames.
        private var position = 0.0

        init(format: AVAudioFormat, frames: Int, speed: @escaping (Double) -> Double, input: @escaping Source) throws {
            self.input = input
            self.speed = speed
            length = Self.length(frames: frames, speed: speed)
            remaining = length
            engine.attach(player)
            engine.attach(varispeed)
            engine.connect(player, to: varispeed, format: format)
            // Not through the main mixer, as with the pitch.
            engine.connect(varispeed, to: engine.outputNode, format: format)
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: Self.step)
            output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: Self.step)!
            try engine.start()
            player.play()
        }

        /// As the rendering goes: each step reads `step` times the speed where it starts.
        static func length(frames: Int, speed: (Double) -> Double) -> Int {
            var position = 0.0, length = 0.0
            while position < Double(frames) {
                let rate = max(0.01, speed(position))
                let read = min(Double(step) * rate, Double(frames) - position)
                position += read
                length += read / rate
            }
            return Int(length.rounded())
        }

        func next() throws -> AVAudioPCMBuffer? {
            guard remaining > 0 else { return nil }
            while !ended, Double(queued) < position + 65536 {
                if let block = try input() {
                    player.scheduleBuffer(block)
                    queued += Int(block.frameLength)
                } else { ended = true }
            }
            let rate = max(0.01, speed(position))
            varispeed.rate = Float(rate)
            let count = min(Self.step, AVAudioFrameCount(remaining))
            guard try engine.renderOffline(count, to: output) == .success else { throw CocoaError(.featureUnsupported) }
            position += Double(output.frameLength) * rate
            remaining -= Int(output.frameLength)
            let block = AVAudioPCMBuffer(pcmFormat: output.format, frameCapacity: max(1, output.frameLength))!
            block.frameLength = output.frameLength
            for channel in 0..<Int(output.format.channelCount) {
                block.floatChannelData![channel].update(from: output.floatChannelData![channel], count: Int(output.frameLength))
            }
            return block
        }
    }
}
