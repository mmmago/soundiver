import Foundation

// Core Audio's types and constants, as far as the app uses them, with the same layout in memory.

public typealias OSStatus = Int32
public let noErr: OSStatus = 0
public typealias AudioObjectID = UInt32
public typealias AudioDeviceID = UInt32
public let kAudioObjectUnknown: UInt32 = 0
public typealias AudioFormatID = UInt32
public typealias AudioFormatFlags = UInt32
public typealias AudioFormatPropertyID = UInt32
public typealias AudioChannelLabel = UInt32
public typealias AudioChannelLayoutTag = UInt32

public struct AudioBuffer: @unchecked Sendable {
    public var mNumberChannels: UInt32 = 0
    public var mDataByteSize: UInt32 = 0
    public var mData: UnsafeMutableRawPointer?
    public init() {}
    public init(mNumberChannels: UInt32, mDataByteSize: UInt32, mData: UnsafeMutableRawPointer?) {
        self.mNumberChannels = mNumberChannels; self.mDataByteSize = mDataByteSize; self.mData = mData
    }
}

/// The buffers past the first follow it in memory.
public struct AudioBufferList: @unchecked Sendable {
    public var mNumberBuffers: UInt32 = 0
    public var mBuffers = AudioBuffer()
    public init() {}
    public init(mNumberBuffers: UInt32, mBuffers: AudioBuffer) { self.mNumberBuffers = mNumberBuffers; self.mBuffers = mBuffers }

    public static func sizeInBytes(maximumBuffers: Int) -> Int { MemoryLayout<AudioBufferList>.size + (maximumBuffers - 1) * MemoryLayout<AudioBuffer>.stride }
    /// To free with `free`.
    public static func allocate(maximumBuffers: Int) -> UnsafeMutableAudioBufferListPointer {
        let memory = calloc(1, sizeInBytes(maximumBuffers: max(1, maximumBuffers)))!
        let list = UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
        list.count = maximumBuffers
        return list
    }
}

public struct UnsafeMutableAudioBufferListPointer: MutableCollection, RandomAccessCollection, @unchecked Sendable {
    public let unsafeMutablePointer: UnsafeMutablePointer<AudioBufferList>
    public var unsafePointer: UnsafePointer<AudioBufferList> { UnsafePointer(unsafeMutablePointer) }
    public init(_ pointer: UnsafeMutablePointer<AudioBufferList>) { unsafeMutablePointer = pointer }
    public init?(_ pointer: UnsafeMutablePointer<AudioBufferList>?) { guard let pointer else { return nil }; self.init(pointer) }
    private var first: UnsafeMutablePointer<AudioBuffer> {
        (UnsafeMutableRawPointer(unsafeMutablePointer) + MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!).assumingMemoryBound(to: AudioBuffer.self)
    }
    public var count: Int { get { Int(unsafeMutablePointer.pointee.mNumberBuffers) } nonmutating set { unsafeMutablePointer.pointee.mNumberBuffers = UInt32(newValue) } }
    public var startIndex: Int { 0 }
    public var endIndex: Int { count }
    public subscript(index: Int) -> AudioBuffer { get { first[index] } nonmutating set { first[index] = newValue } }
}

public struct AudioTimeStampFlags: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let sampleTimeValid = Self(rawValue: 1), hostTimeValid = Self(rawValue: 2)
}
public struct AudioTimeStamp: Sendable {
    public var mSampleTime = 0.0, mHostTime: UInt64 = 0, mRateScalar = 0.0, mWordClockTime: UInt64 = 0
    public var mFlags: AudioTimeStampFlags = []
    public init() {}
}

public struct AudioStreamBasicDescription: Equatable, Sendable {
    public var mSampleRate = 0.0
    public var mFormatID: AudioFormatID = 0, mFormatFlags: AudioFormatFlags = 0
    public var mBytesPerPacket: UInt32 = 0, mFramesPerPacket: UInt32 = 0, mBytesPerFrame: UInt32 = 0, mChannelsPerFrame: UInt32 = 0, mBitsPerChannel: UInt32 = 0, mReserved: UInt32 = 0
    public init() {}
}

func code(_ text: StaticString) -> UInt32 { text.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } } }

public let kAudioFormatLinearPCM = code("lpcm"), kAudioFormatMPEG4AAC = code("aac "), kAudioFormatMPEG4AAC_HE = code("aach"), kAudioFormatMPEG4AAC_HE_V2 = code("aacp"),
    kAudioFormatMPEG4AAC_LD = code("aacl"), kAudioFormatAppleLossless = code("alac"), kAudioFormatFLAC = code("flac"), kAudioFormatMPEGLayer3 = code(".mp3"),
    kAudioFormatOpus = code("opus"), kAudioFormatULaw = code("ulaw"), kAudioFormatALaw = code("alaw")
public let kAudioFormatFlagIsFloat: UInt32 = 1, kAudioFormatFlagIsBigEndian: UInt32 = 2, kAudioFormatFlagIsSignedInteger: UInt32 = 4, kAudioFormatFlagIsPacked: UInt32 = 8,
    kAudioFormatFlagIsNonInterleaved: UInt32 = 32

// MARK: Channels

public struct AudioChannelBitmap: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}
public struct AudioChannelFlags: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}
public struct AudioChannelDescription: @unchecked Sendable {
    public var mChannelLabel: AudioChannelLabel = 0
    public var mChannelFlags: AudioChannelFlags = []
    public var mCoordinates: (Float, Float, Float) = (0, 0, 0)
    public init() {}
    public init(mChannelLabel: AudioChannelLabel, mChannelFlags: AudioChannelFlags, mCoordinates: (Float, Float, Float)) {
        self.mChannelLabel = mChannelLabel; self.mChannelFlags = mChannelFlags; self.mCoordinates = mCoordinates
    }
}
/// The descriptions past the first follow it in memory.
public struct AudioChannelLayout: @unchecked Sendable {
    public var mChannelLayoutTag: AudioChannelLayoutTag = 0
    public var mChannelBitmap: AudioChannelBitmap = []
    public var mNumberChannelDescriptions: UInt32 = 0
    public var mChannelDescriptions = AudioChannelDescription()
    public init() {}
}

public let kAudioChannelLabel_Unknown: UInt32 = 0xFFFF_FFFF, kAudioChannelLabel_Left: UInt32 = 1, kAudioChannelLabel_Right: UInt32 = 2, kAudioChannelLabel_Center: UInt32 = 3,
    kAudioChannelLabel_LFEScreen: UInt32 = 4, kAudioChannelLabel_LeftSurround: UInt32 = 5, kAudioChannelLabel_RightSurround: UInt32 = 6, kAudioChannelLabel_LeftCenter: UInt32 = 7,
    kAudioChannelLabel_RightCenter: UInt32 = 8, kAudioChannelLabel_CenterSurround: UInt32 = 9, kAudioChannelLabel_LeftSurroundDirect: UInt32 = 10,
    kAudioChannelLabel_RightSurroundDirect: UInt32 = 11, kAudioChannelLabel_TopCenterSurround: UInt32 = 12, kAudioChannelLabel_VerticalHeightLeft: UInt32 = 13,
    kAudioChannelLabel_VerticalHeightCenter: UInt32 = 14, kAudioChannelLabel_VerticalHeightRight: UInt32 = 15, kAudioChannelLabel_TopBackLeft: UInt32 = 16,
    kAudioChannelLabel_TopBackCenter: UInt32 = 17, kAudioChannelLabel_TopBackRight: UInt32 = 18, kAudioChannelLabel_RearSurroundLeft: UInt32 = 33,
    kAudioChannelLabel_RearSurroundRight: UInt32 = 34, kAudioChannelLabel_LeftWide: UInt32 = 35, kAudioChannelLabel_RightWide: UInt32 = 36, kAudioChannelLabel_LFE2: UInt32 = 37,
    kAudioChannelLabel_Mono: UInt32 = 42, kAudioChannelLabel_LeftTopMiddle: UInt32 = 49, kAudioChannelLabel_RightTopMiddle: UInt32 = 51, kAudioChannelLabel_LeftTopRear: UInt32 = 52,
    kAudioChannelLabel_CenterTopRear: UInt32 = 53, kAudioChannelLabel_RightTopRear: UInt32 = 54, kAudioChannelLabel_LeftBottom: UInt32 = 57, kAudioChannelLabel_RightBottom: UInt32 = 58,
    kAudioChannelLabel_CenterBottom: UInt32 = 59, kAudioChannelLabel_Discrete: UInt32 = 400

public let kAudioChannelLayoutTag_UseChannelDescriptions: UInt32 = 0, kAudioChannelLayoutTag_UseChannelBitmap: UInt32 = 1 << 16, kAudioChannelLayoutTag_Mono: UInt32 = 100 << 16 | 1,
    kAudioChannelLayoutTag_Stereo: UInt32 = 101 << 16 | 2, kAudioChannelLayoutTag_Quadraphonic: UInt32 = 108 << 16 | 4, kAudioChannelLayoutTag_MPEG_3_0_A: UInt32 = 113 << 16 | 3,
    kAudioChannelLayoutTag_MPEG_5_0_A: UInt32 = 117 << 16 | 5, kAudioChannelLayoutTag_MPEG_5_1_A: UInt32 = 121 << 16 | 6, kAudioChannelLayoutTag_DiscreteInOrder: UInt32 = 147 << 16
/// Those that a file can name, by their number: L 1, R 2, C 3, LFE 4, Ls 5, Rs 6, Lc 7, Rc 8, Cs 9, rear 33 and 34.
private let layouts: [UInt32: [UInt32]] = [
    100: [42], 101: [1, 2], 108: [1, 2, 5, 6], 113: [1, 2, 3], 114: [3, 1, 2], 115: [1, 2, 3, 9], 116: [3, 1, 2, 9], 117: [1, 2, 3, 5, 6], 118: [1, 2, 5, 6, 3], 119: [1, 3, 2, 5, 6], 120: [3, 1, 2, 5, 6],
    121: [1, 2, 3, 4, 5, 6], 122: [1, 2, 5, 6, 3, 4], 123: [1, 3, 2, 5, 6, 4], 124: [3, 1, 2, 5, 6, 4], 125: [1, 2, 3, 4, 5, 6, 9], 126: [1, 2, 3, 4, 5, 6, 7, 8], 128: [1, 2, 3, 4, 5, 6, 33, 34],
    142: [3, 1, 2, 5, 6, 33, 34, 4], 183: [1, 2, 3, 33, 34], 184: [1, 2, 3, 4, 33, 34], 185: [1, 2, 3, 4, 33, 34, 5, 6], 188: [1, 2, 3, 4, 5, 6],
]

public let kAudioFormatProperty_ChannelLayoutForTag = code("cmpl"), kAudioFormatProperty_ChannelLayoutForBitmap = code("cmpb")

private func labels(_ property: AudioFormatPropertyID, _ value: UInt32) -> [UInt32]? {
    // The bits of a bitmap are those of a WAV's mask, and the labels follow them.
    if property == kAudioFormatProperty_ChannelLayoutForBitmap { return (0..<18).filter { value & 1 << $0 != 0 }.map { UInt32($0) + 1 } }
    if property == kAudioFormatProperty_ChannelLayoutForTag { return value >> 16 == 147 ? (0..<(value & 0xFFFF)).map { 0x10000 | $0 } : layouts[value >> 16] }
    return nil
}
public func AudioFormatGetPropertyInfo(_ property: AudioFormatPropertyID, _ size: UInt32, _ value: UnsafeRawPointer?, _ found: UnsafeMutablePointer<UInt32>) -> OSStatus {
    guard let value, let labels = labels(property, value.load(as: UInt32.self)) else { return -50 }
    found.pointee = UInt32(12 + 20 * max(1, labels.count))
    return noErr
}
public func AudioFormatGetProperty(_ property: AudioFormatPropertyID, _ size: UInt32, _ value: UnsafeRawPointer?, _ room: UnsafeMutablePointer<UInt32>?, _ to: UnsafeMutableRawPointer?) -> OSStatus {
    guard let value, let to, let room, let labels = labels(property, value.load(as: UInt32.self)), Int(room.pointee) >= 12 + 20 * labels.count else { return -50 }
    let layout = to.assumingMemoryBound(to: AudioChannelLayout.self)
    layout.pointee.mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions
    layout.pointee.mChannelBitmap = []
    layout.pointee.mNumberChannelDescriptions = UInt32(labels.count)
    let first = (to + 12).assumingMemoryBound(to: AudioChannelDescription.self)
    for (index, label) in labels.enumerated() { first[index] = AudioChannelDescription(mChannelLabel: label, mChannelFlags: [], mCoordinates: (0, 0, 0)) }
    return noErr
}

// MARK: Audio Units

public struct AudioComponentDescription: Hashable, Sendable {
    public var componentType: UInt32 = 0, componentSubType: UInt32 = 0, componentManufacturer: UInt32 = 0, componentFlags: UInt32 = 0, componentFlagsMask: UInt32 = 0
    public init() {}
    public init(componentType: UInt32, componentSubType: UInt32, componentManufacturer: UInt32, componentFlags: UInt32, componentFlagsMask: UInt32) {
        self.componentType = componentType; self.componentSubType = componentSubType; self.componentManufacturer = componentManufacturer
        self.componentFlags = componentFlags; self.componentFlagsMask = componentFlagsMask
    }
}
public struct AudioComponentInstantiationOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}
public struct AudioUnitRenderActionFlags: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}
public typealias AUAudioFrameCount = UInt32
public typealias AUAudioUnitStatus = OSStatus
public let kAudioUnitType_Effect = code("aufx"), kAudioUnitType_MusicEffect = code("aumf"), kAudioUnitType_MusicDevice = code("aumu")
public let kAudioUnitErr_NoConnection: OSStatus = -10876, kAudioUnitErr_TooManyFramesToProcess: OSStatus = -10874, kAudioUnitErr_InvalidParameter: OSStatus = -10878

public typealias AURenderPullInputBlock = (UnsafeMutablePointer<AudioUnitRenderActionFlags>, UnsafePointer<AudioTimeStamp>, AUAudioFrameCount, Int, UnsafeMutablePointer<AudioBufferList>) -> AUAudioUnitStatus
/// Without the events of a unit: the app's own have none.
public typealias AUInternalRenderBlock = (UnsafeMutablePointer<AudioUnitRenderActionFlags>, UnsafePointer<AudioTimeStamp>, AUAudioFrameCount, Int, UnsafeMutablePointer<AudioBufferList>,
                                          UnsafeRawPointer?, AURenderPullInputBlock?) -> AUAudioUnitStatus
