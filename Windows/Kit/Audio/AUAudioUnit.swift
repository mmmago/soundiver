import Foundation

public enum AUAudioUnitBusType: Int, Sendable { case input = 1, output }
public final class AUAudioUnitBus: NSObject, @unchecked Sendable {
    public internal(set) var format: AVAudioFormat
    public var maximumChannelCount: AUAudioFrameCount = 2
    public init(format: AVAudioFormat) throws { self.format = format }
    public func setFormat(_ format: AVAudioFormat) throws { self.format = format }
}
public final class AUAudioUnitBusArray: NSObject, @unchecked Sendable {
    private let busses: [AUAudioUnitBus]
    public var count: Int { busses.count }
    public subscript(index: Int) -> AUAudioUnitBus { busses[index] }
    public init(audioUnit: AUAudioUnit, busType: AUAudioUnitBusType, busses: [AUAudioUnitBus]) { self.busses = busses }
}

/// The app's own units, which its engine runs. Windows has no others.
open class AUAudioUnit: NSObject, @unchecked Sendable {
    public let componentDescription: AudioComponentDescription
    public var maximumFramesToRender: AUAudioFrameCount = 512
    public required init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws { self.componentDescription = componentDescription }

    nonisolated(unsafe) private static var kinds: [AudioComponentDescription: AUAudioUnit.Type] = [:]
    private static let lock = NSLock()
    public static func registerSubclass(_ kind: AnyClass, as description: AudioComponentDescription, name: String, version: UInt32) { lock.withLock { kinds[description] = kind as? AUAudioUnit.Type } }
    static func make(_ description: AudioComponentDescription) -> AUAudioUnit? { lock.withLock { kinds[description] }.flatMap { try? $0.init(componentDescription: description, options: []) } }

    open var inputBusses: AUAudioUnitBusArray { fatalError("The unit has no inputs") }
    open var outputBusses: AUAudioUnitBusArray { fatalError("The unit has no outputs") }
    open var canProcessInPlace: Bool { false }
    open func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool { true }
    open func allocateRenderResources() throws {}
    open func deallocateRenderResources() {}
    open var internalRenderBlock: AUInternalRenderBlock { { _, _, _, _, _, _, _ in kAudioUnitErr_NoConnection } }
}

public final class AVAudioUnitEffect: AVAudioUnit, @unchecked Sendable {
    public let auAudioUnit: AUAudioUnit
    private var block: AUInternalRenderBlock?
    private var list: UnsafeMutableAudioBufferListPointer?
    private var pullBlock: AURenderPullInputBlock?
    private var places: Channels?

    public init(audioComponentDescription description: AudioComponentDescription) {
        guard let unit = AUAudioUnit.make(description) else { fatalError("This unit isn't registered") }
        auAudioUnit = unit
    }
    deinit { list.map { free($0.unsafeMutablePointer) }; places?.deallocate() }

    override func prepare(frames: Int) {
        guard let inputFormat, let outputFormat else { return }
        try? auAudioUnit.inputBusses[0].setFormat(inputFormat)
        try? auAudioUnit.outputBusses[0].setFormat(outputFormat)
        try? auAudioUnit.allocateRenderResources()
        block = auAudioUnit.internalRenderBlock
        list.map { free($0.unsafeMutablePointer) }
        list = AudioBufferList.allocate(maximumBuffers: outputCount)
        places?.deallocate()
        let places = Channels.allocate(capacity: max(1, inputCount))
        self.places = places
        pullBlock = { [unowned self] _, time, frames, _, data in
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            guard buffers.count >= inputCount else { return kAudioUnitErr_NoConnection }
            for channel in 0..<inputCount {
                guard let samples = buffers[channel].mData else { return kAudioUnitErr_NoConnection }
                places.initializeElement(at: channel, to: samples.assumingMemoryBound(to: Float.self))
            }
            pull(places, Int(frames), time)
            return noErr
        }
    }
    override func render(_ output: Channels, _ frames: Int, _ time: UnsafePointer<AudioTimeStamp>) {
        guard let block, let list else { return silence(output, frames) }
        for channel in 0..<list.count { list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: output[channel]) }
        var flags = AudioUnitRenderActionFlags()
        guard block(&flags, time, AUAudioFrameCount(frames), 0, list.unsafeMutablePointer, nil, pullBlock) == noErr else { return silence(output, frames) }
        for channel in 0..<list.count {
            guard let data = list[channel].mData, data != UnsafeMutableRawPointer(output[channel]) else { continue }
            output[channel].update(from: data.assumingMemoryBound(to: Float.self), count: frames)
        }
    }
}

/// The Audio Units of the system: none here.
public struct AVAudioUnitComponent: Sendable {}
public final class AVAudioUnitComponentManager: Sendable {
    private static let one = AVAudioUnitComponentManager()
    public static func shared() -> AVAudioUnitComponentManager { one }
    public func components(matching description: AudioComponentDescription) -> [AVAudioUnitComponent] { [] }
}
