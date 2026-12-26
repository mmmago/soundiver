import Foundation

public typealias AVAudioFrameCount = UInt32
public typealias AVAudioFramePosition = Int64
public typealias AVAudioChannelCount = UInt32
public enum AVAudioCommonFormat: UInt, Sendable { case otherFormat, pcmFormatFloat32, pcmFormatFloat64, pcmFormatInt16, pcmFormatInt32 }
public enum AVAudioQuality: Int, Sendable { case min = 0, low = 0x20, medium = 0x40, high = 0x60, max = 0x7F }

public final class AVAudioChannelLayout: NSObject, @unchecked Sendable {
    public let layout: UnsafePointer<AudioChannelLayout>
    private let size: Int
    public var layoutTag: AudioChannelLayoutTag { layout.pointee.mChannelLayoutTag }
    public var channelCount: AVAudioChannelCount {
        switch layoutTag {
        case kAudioChannelLayoutTag_UseChannelDescriptions: layout.pointee.mNumberChannelDescriptions
        case kAudioChannelLayoutTag_UseChannelBitmap: UInt32(layout.pointee.mChannelBitmap.rawValue.nonzeroBitCount)
        default: layoutTag & 0xFFFF
        }
    }
    public convenience init?(layoutTag: AudioChannelLayoutTag) { self.init(tag: layoutTag) }
    public init(layout: UnsafePointer<AudioChannelLayout>) {
        size = 12 + 20 * Swift.max(1, Int(layout.pointee.mNumberChannelDescriptions))
        let copy = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        copy.copyMemory(from: layout, byteCount: size)
        self.layout = UnsafePointer(copy.assumingMemoryBound(to: AudioChannelLayout.self))
    }
    init(tag: UInt32, bitmap: UInt32 = 0, labels: [UInt32] = []) {
        size = 12 + 20 * Swift.max(1, labels.count)
        let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        memset(memory, 0, size)
        let layout = memory.assumingMemoryBound(to: AudioChannelLayout.self)
        layout.pointee.mChannelLayoutTag = tag
        layout.pointee.mChannelBitmap = AudioChannelBitmap(rawValue: bitmap)
        layout.pointee.mNumberChannelDescriptions = UInt32(labels.count)
        for (index, label) in labels.enumerated() { (memory + 12 + 20 * index).storeBytes(of: label, as: UInt32.self) }
        self.layout = UnsafePointer(layout)
    }
    deinit { UnsafeMutableRawPointer(mutating: layout).deallocate() }
    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? AVAudioChannelLayout else { return false }
        return size == other.size && memcmp(layout, other.layout, size) == 0
    }
    public override var hash: Int { Int(layoutTag) }
}

/// Of what is played and rendered: always 32-bit float, a buffer for each channel. Of a file: what it says it is.
public final class AVAudioFormat: NSObject, @unchecked Sendable {
    public let sampleRate: Double
    public let channelCount: AVAudioChannelCount
    public let commonFormat: AVAudioCommonFormat
    public let isInterleaved: Bool
    public let channelLayout: AVAudioChannelLayout?
    public let streamDescription: UnsafePointer<AudioStreamBasicDescription>
    public var isStandard: Bool { commonFormat == .pcmFormatFloat32 && !isInterleaved }
    public var settings: [String: Any] {
        let d = streamDescription.pointee
        return ["AVFormatIDKey": d.mFormatID, "AVSampleRateKey": sampleRate, "AVNumberOfChannelsKey": channelCount, "AVLinearPCMBitDepthKey": d.mBitsPerChannel,
                "AVLinearPCMIsFloatKey": d.mFormatFlags & kAudioFormatFlagIsFloat != 0]
    }

    init(description: AudioStreamBasicDescription, common: AVAudioCommonFormat, layout: AVAudioChannelLayout?) {
        sampleRate = description.mSampleRate
        channelCount = description.mChannelsPerFrame
        commonFormat = common
        isInterleaved = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        channelLayout = layout
        let copy = UnsafeMutablePointer<AudioStreamBasicDescription>.allocate(capacity: 1)
        copy.initialize(to: description)
        streamDescription = UnsafePointer(copy)
    }
    deinit { UnsafeMutablePointer(mutating: streamDescription).deallocate() }

    private static func standard(_ rate: Double, _ channels: UInt32) -> AudioStreamBasicDescription {
        var d = AudioStreamBasicDescription()
        d.mSampleRate = rate; d.mFormatID = kAudioFormatLinearPCM; d.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved
        d.mBytesPerPacket = 4; d.mFramesPerPacket = 1; d.mBytesPerFrame = 4; d.mChannelsPerFrame = channels; d.mBitsPerChannel = 32
        return d
    }
    /// More than two channels need a layout.
    public convenience init?(standardFormatWithSampleRate rate: Double, channels: AVAudioChannelCount) {
        guard channels > 0, channels <= 2 else { return nil }
        self.init(description: Self.standard(rate, channels), common: .pcmFormatFloat32, layout: nil)
    }
    public convenience init(standardFormatWithSampleRate rate: Double, channelLayout layout: AVAudioChannelLayout) {
        self.init(description: Self.standard(rate, layout.channelCount), common: .pcmFormatFloat32, layout: layout)
    }
    /// Only the common format of the buffers here: 32-bit float, not interleaved.
    public convenience init?(commonFormat: AVAudioCommonFormat, sampleRate: Double, channels: AVAudioChannelCount, interleaved: Bool) {
        guard commonFormat == .pcmFormatFloat32, !interleaved else { return nil }
        self.init(description: Self.standard(sampleRate, channels), common: .pcmFormatFloat32, layout: nil)
    }
    static func buffers(_ rate: Double, _ channels: Int) -> AVAudioFormat {
        AVAudioFormat(description: standard(rate, UInt32(channels)), common: .pcmFormatFloat32, layout: channels > 2 ? AVAudioChannelLayout(tag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)) : nil)
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? AVAudioFormat else { return false }
        return other === self || streamDescription.pointee == other.streamDescription.pointee && channelLayout == other.channelLayout
    }
    public override var hash: Int { Int(sampleRate) ^ Int(channelCount) << 20 }
}

public class AVAudioBuffer: NSObject, @unchecked Sendable {
    public let format: AVAudioFormat
    fileprivate let list: UnsafeMutableAudioBufferListPointer
    public var audioBufferList: UnsafePointer<AudioBufferList> { list.unsafePointer }
    public var mutableAudioBufferList: UnsafeMutablePointer<AudioBufferList> { list.unsafeMutablePointer }
    fileprivate init(format: AVAudioFormat) { self.format = format; list = AudioBufferList.allocate(maximumBuffers: Int(format.channelCount)) }
    deinit { free(list.unsafeMutablePointer) }
}

public final class AVAudioPCMBuffer: AVAudioBuffer, @unchecked Sendable {
    public let frameCapacity: AVAudioFrameCount
    private let channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let memory: UnsafeMutableRawPointer?
    public var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>? { UnsafePointer(channels) }
    public var stride: Int { 1 }
    public var frameLength: AVAudioFrameCount = 0 {
        didSet {
            frameLength = min(frameLength, frameCapacity)
            for channel in 0..<list.count { list[channel].mDataByteSize = frameLength * 4 }
        }
    }

    public init?(pcmFormat format: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
        guard format.isStandard else { return nil }
        self.frameCapacity = frameCapacity
        let count = Int(format.channelCount), each = (Int(frameCapacity) * 4 + 63) & ~63
        channels = .allocate(capacity: max(1, count))
        let memory = UnsafeMutableRawPointer.allocate(byteCount: max(64, each * count), alignment: 64)
        memset(memory, 0, max(64, each * count))
        self.memory = memory
        super.init(format: format)
        for channel in 0..<count {
            let samples = (memory + channel * each).bindMemory(to: Float.self, capacity: Int(frameCapacity))
            channels[channel] = samples
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: samples)
        }
    }
    /// The samples stay the caller's.
    public init?(pcmFormat format: AVAudioFormat, bufferListNoCopy other: UnsafePointer<AudioBufferList>, deallocator: ((UnsafePointer<AudioBufferList>) -> Void)? = nil) {
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: other))
        guard format.isStandard, source.count == Int(format.channelCount), source.allSatisfy({ $0.mData != nil }) else { return nil }
        frameCapacity = (source.first?.mDataByteSize ?? 0) / 4
        channels = .allocate(capacity: max(1, source.count))
        memory = nil
        super.init(format: format)
        for channel in 0..<source.count {
            channels[channel] = source[channel].mData!.assumingMemoryBound(to: Float.self)
            list[channel] = source[channel]
        }
        frameLength = frameCapacity
    }
    deinit { channels.deallocate(); memory?.deallocate() }
}
