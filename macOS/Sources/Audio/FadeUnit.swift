import AVFoundation

/// The last unit of the player's engine, before the output: stopping fades the sound out first, so that it doesn't click.
/// See `FadeRenderer`.
final class FadeUnit: AUAudioUnit, @unchecked Sendable {
    static let componentDescription = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x7364_6664 /* sdfd */,
                                                                componentManufacturer: 0x5364_6772 /* Sdgr */, componentFlags: 0, componentFlagsMask: 0)
    /// Once, before the first one is made.
    static let registration: Void = AUAudioUnit.registerSubclass(FadeUnit.self, as: componentDescription, name: "Soundiver: Fade", version: 1)

    let renderer = FadeRenderer()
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
        maximumFramesToRender = 4096
    }

    override var inputBusses: AUAudioUnitBusArray { inputs }
    override var outputBusses: AUAudioUnitBusArray { outputs }
    override var canProcessInPlace: Bool { true }
    override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool { true }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        renderer.prepare(sampleRate: outputBus.format.sampleRate)
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let renderer = renderer
        return { _, timestamp, frames, _, output, _, pull in renderer.render(frames, output, timestamp, pull) }
    }
}
