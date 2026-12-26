import Foundation
import SDPlatform

/// A sound file, read as 32-bit float. One at a time, on any thread.
public final class AVAudioFile: NSObject, @unchecked Sendable {
    public let url: URL
    public let fileFormat: AVAudioFormat
    public let processingFormat: AVAudioFormat
    public let length: AVAudioFramePosition
    public var framePosition: AVAudioFramePosition = 0
    private let file: OpaquePointer

    public init(forReading url: URL) throws {
        let path = url.path
        guard let file = path.withWide({ sd_sound_open($0) }) else {
            throw CocoaError(FileManager.default.fileExists(atPath: path) ? .fileReadCorruptFile : .fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        }
        self.file = file
        self.url = url
        var info = sd_sound_info(file)
        length = info.frames
        let count = Int(info.channels)
        let labels = withUnsafeBytes(of: &info.labels) { Array($0.bindMemory(to: UInt32.self).prefix(Int(info.labelCount))) }
        let layout = info.layoutTag == 0 && labels.isEmpty ? nil : AVAudioChannelLayout(tag: info.layoutTag, bitmap: info.layoutBitmap, labels: labels)
        var d = AudioStreamBasicDescription()
        d.mSampleRate = info.rate; d.mFormatID = info.codec; d.mChannelsPerFrame = UInt32(count); d.mBitsPerChannel = UInt32(info.bits)
        if info.codec == kAudioFormatLinearPCM {
            d.mFormatFlags = (info.isFloat ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) | kAudioFormatFlagIsPacked
            d.mBytesPerFrame = UInt32((info.bits + 7) / 8) * UInt32(count); d.mBytesPerPacket = d.mBytesPerFrame; d.mFramesPerPacket = 1
        }
        fileFormat = AVAudioFormat(description: d, common: .otherFormat, layout: layout)
        // A layout of another number of channels says nothing about these.
        processingFormat = count > 2 && layout?.channelCount == UInt32(count) ? AVAudioFormat(standardFormatWithSampleRate: info.rate, channelLayout: layout!) : .buffers(info.rate, count)
    }
    deinit { sd_sound_close(file) }

    public func read(into buffer: AVAudioPCMBuffer) throws { try read(into: buffer, frameCount: buffer.frameCapacity) }
    /// At the end of the file, the buffer is left with no frames.
    public func read(into buffer: AVAudioPCMBuffer, frameCount: AVAudioFrameCount) throws {
        let wanted = Int64(min(frameCount, buffer.frameCapacity))
        guard buffer.format.channelCount == processingFormat.channelCount, let channels = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        guard framePosition >= 0, framePosition < length, wanted > 0 else { buffer.frameLength = 0; return }
        let got = UnsafeRawPointer(channels).withMemoryRebound(to: UnsafeMutablePointer<Float>?.self, capacity: Int(buffer.format.channelCount)) { sd_sound_read(file, framePosition, $0, wanted) }
        guard got >= 0 else { buffer.frameLength = 0; throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path]) }
        buffer.frameLength = AVAudioFrameCount(got)
        framePosition += got
    }

    /// What Windows reads of its tags: "title", "comments", "album", "artist"…
    public static func tags(of url: URL) -> [String: String] {
        guard let text = url.path.withWide({ sd_sound_tags($0) }) else { return [:] }
        defer { sd_free(text) }
        var tags: [String: String] = [:]
        for line in String(decodingCString: text, as: UTF16.self).split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            if parts.count == 2 { tags[String(parts[0])] = String(parts[1]) }
        }
        return tags
    }
    /// The picture in it.
    public static func artwork(of url: URL) -> Data? {
        var length: Int64 = 0
        guard let bytes = url.path.withWide({ sd_sound_artwork($0, &length) }) else { return nil }
        defer { sd_free(bytes) }
        return length > 0 ? Data(bytes: bytes, count: Int(length)) : nil
    }
}

// MARK: Converter

public let AVSampleRateConverterAlgorithm_Normal = "norm", AVSampleRateConverterAlgorithm_Mastering = "bats"
public enum AVAudioConverterPrimeMethod: Int, Sendable { case pre, normal, none }
public enum AVAudioConverterInputStatus: Int, Sendable { case haveData, noDataNow, endOfStream }
public enum AVAudioConverterOutputStatus: Int, Sendable { case haveData, inputRanDry, endOfStream, error }
public typealias AVAudioConverterInputBlock = (AVAudioPacketCount, UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer?
public typealias AVAudioPacketCount = UInt32

/// From one rate to another. What comes out starts with the sound: nothing is late.
public final class AVAudioConverter: NSObject, @unchecked Sendable {
    public let inputFormat, outputFormat: AVAudioFormat
    public var sampleRateConverterAlgorithm: String? = AVSampleRateConverterAlgorithm_Normal
    public var sampleRateConverterQuality = AVAudioQuality.medium.rawValue
    public var primeMethod = AVAudioConverterPrimeMethod.normal
    private let resampler: OpaquePointer
    private let ratio: Double
    private var hasEnded = false

    public init?(from: AVAudioFormat, to: AVAudioFormat) {
        guard from.isStandard, to.isStandard, from.channelCount == to.channelCount, from.sampleRate > 0, to.sampleRate > 0,
              let resampler = sd_resampler_create(Int32(from.channelCount), 64) else { return nil }
        inputFormat = from
        outputFormat = to
        ratio = from.sampleRate / to.sampleRate
        self.resampler = resampler
    }
    deinit { sd_resampler_release(resampler) }
    public func reset() { sd_resampler_reset(resampler); hasEnded = false }

    public func convert(to buffer: AVAudioBuffer, error: UnsafeMutablePointer<NSError?>?, withInputFrom input: AVAudioConverterInputBlock) -> AVAudioConverterOutputStatus {
        guard let buffer = buffer as? AVAudioPCMBuffer, let channels = buffer.floatChannelData else { return .error }
        let wanted = Int32(buffer.frameCapacity)
        var isDry = false
        while !hasEnded {
            let needed = sd_resampler_needs(resampler, ratio, wanted)
            guard needed > 0 else { break }
            var status = AVAudioConverterInputStatus.noDataNow
            let block = input(AVAudioPacketCount(needed), &status) as? AVAudioPCMBuffer
            if status == .endOfStream { sd_resampler_end(resampler); hasEnded = true; break }
            guard status == .haveData, let block, block.frameLength > 0, let samples = block.floatChannelData else { isDry = true; break }
            UnsafeRawPointer(samples).withMemoryRebound(to: UnsafePointer<Float>?.self, capacity: Int(inputFormat.channelCount)) { sd_resampler_push(resampler, $0, Int32(block.frameLength)) }
        }
        let got = UnsafeRawPointer(channels).withMemoryRebound(to: UnsafeMutablePointer<Float>?.self, capacity: Int(outputFormat.channelCount)) { sd_resampler_take(resampler, ratio, $0, wanted) }
        buffer.frameLength = AVAudioFrameCount(max(0, got))
        return got > 0 ? .haveData : hasEnded ? .endOfStream : isDry ? .inputRanDry : .haveData
    }
}
