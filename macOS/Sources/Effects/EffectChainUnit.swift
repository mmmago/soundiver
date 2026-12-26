import AVFoundation

/// The effects of the chain as one Audio Unit of the player's engine. Its input has the channels of the sound, its output those of
/// the interface: the routing is done after the effects.
final class EffectChainUnit: AUAudioUnit, @unchecked Sendable {
    static let componentDescription = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x7364_6678 /* sdfx */,
                                                                componentManufacturer: 0x5364_6772 /* Sdgr */, componentFlags: 0, componentFlagsMask: 0)
    /// Once, before the first one is made.
    static let registration: Void = AUAudioUnit.registerSubclass(EffectChainUnit.self, as: componentDescription, name: "Soundiver: Effects", version: 1)

    let renderer = EffectChainRenderer()
    private let inputBus: AUAudioUnitBus
    private let outputBus: AUAudioUnitBus
    private var inputs: AUAudioUnitBusArray!
    private var outputs: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        inputBus = try AUAudioUnitBus(format: format)
        outputBus = try AUAudioUnitBus(format: format)
        try super.init(componentDescription: componentDescription, options: options)
        for bus in [inputBus, outputBus] { bus.maximumChannelCount = 64 }
        inputs = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputs = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = AUAudioFrameCount(EffectPass.maximumFrames)
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var canProcessInPlace: Bool { false }
    override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool { true }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        renderer.allocate(inputChannels: Int(inputBus.format.channelCount), outputChannels: Int(outputBus.format.channelCount), frames: Int(maximumFramesToRender))
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let renderer = renderer
        return { _, timestamp, frames, _, output, _, pull in renderer.render(timestamp, frames, output, pull) }
    }
}
