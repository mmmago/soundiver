import AppKit
import AVFoundation
import CoreAudioKit

/// An Audio Unit, loaded in the app.
final class AudioUnitEffect: EffectProcessor, @unchecked Sendable {
    let unit: AVAudioUnit
    private var audioUnit: AUAudioUnit { unit.auAudioUnit }
    private var sampleRate = 48000.0
    /// Prepared: it can render.
    private var isReady = false
    /// A copy of the input, given to the plugin when it asks for it.
    private var input: UnsafeMutablePointer<UnsafeMutablePointer<Float>>?
    private var output: UnsafeMutableAudioBufferListPointer?
    private var channelCount = 0
    private var sampleTime = 0.0
    /// Moves a setting of a version 3 unit from the audio thread, while it's prepared. A version 2 one only reads those when it's rendered through
    /// AUAudioUnit's block: nil for it.
    private var schedule: AUScheduleParameterBlock?
    private var watcher: AUParameterObserverToken?

    private init(_ unit: AVAudioUnit) { self.unit = unit }

    /// In the app's process when it can be, in a process of its own otherwise (some app extensions).
    @MainActor static func make(_ description: AudioComponentDescription) async throws -> AudioUnitEffect {
        do {
            return AudioUnitEffect(try await AVAudioUnit.instantiate(with: description, options: .loadInProcess))
        } catch {
            return AudioUnitEffect(try await AVAudioUnit.instantiate(with: description, options: []))
        }
    }

    deinit { release() }

    @MainActor func prepare(sampleRate: Double, channels: Int, offline: Bool) throws {
        if audioUnit.renderResourcesAllocated { audioUnit.deallocateRenderResources() }
        isReady = false
        release()
        guard audioUnit.inputBusses.count > 0, audioUnit.outputBusses.count > 0 else { throw EffectError.noAudioInput }
        let format = AVAudioFormat.effect(sampleRate: sampleRate, channels: channels)
        do {
            try audioUnit.inputBusses[0].setFormat(format)
            try audioUnit.outputBusses[0].setFormat(format)
        } catch { throw EffectError.channels(channels) }
        audioUnit.maximumFramesToRender = AUAudioFrameCount(EffectPass.maximumFrames)
        audioUnit.isRenderingOffline = offline
        // The input comes from a callback, the classic way: through AUAudioUnit's render block, a version 2 Audio Unit doesn't ask for it.
        var callback = AURenderCallbackStruct(inputProc: audioUnitEffectInput, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(unit.audioUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        do { try audioUnit.allocateRenderResources() } catch { throw EffectError.channels(channels) }
        self.sampleRate = sampleRate
        channelCount = channels
        let input = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: channels)
        for channel in 0..<channels {
            input[channel] = .allocate(capacity: EffectPass.maximumFrames)
            input[channel].initialize(repeating: 0, count: EffectPass.maximumFrames)
        }
        self.input = input
        output = AudioBufferList.allocate(maximumBuffers: channels)
        schedule = isVersion3 ? audioUnit.scheduleParameterBlock : nil
        isReady = true
    }

    private func release() {
        if let input {
            for channel in 0..<channelCount { input[channel].deallocate() }
            input.deallocate()
        }
        input = nil
        output.map { free($0.unsafeMutablePointer) }
        output = nil
        channelCount = 0
    }

    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        guard isReady, let input, let output, count == channelCount, frames <= EffectPass.maximumFrames else { return }
        let bytes = UInt32(frames * MemoryLayout<Float>.size)
        for channel in 0..<count {
            input[channel].update(from: channels[channel], count: frames)
            output[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(channels[channel]))
        }
        var flags = AudioUnitRenderActionFlags()
        var timestamp = AudioTimeStamp()
        timestamp.mSampleTime = sampleTime
        timestamp.mFlags = .sampleTimeValid
        let status = AudioUnitRender(unit.audioUnit, &flags, &timestamp, 0, UInt32(frames), output.unsafeMutablePointer)
        sampleTime += Double(frames)
        for channel in 0..<count {
            if status != noErr {
                channels[channel].update(from: input[channel], count: frames)
            } else if let data = output[channel].mData, data != UnsafeMutableRawPointer(channels[channel]) {
                // The plugin wrote in its own buffers.
                channels[channel].update(from: data.assumingMemoryBound(to: Float.self), count: frames)
            }
        }
    }

    fileprivate func pull(_ list: UnsafeMutablePointer<AudioBufferList>, _ frames: UInt32) -> OSStatus {
        guard let input else { return kAudioUnitErr_NoConnection }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        let bytes = Int(frames) * MemoryLayout<Float>.size
        for channel in 0..<min(buffers.count, channelCount) {
            if let data = buffers[channel].mData {
                data.copyMemory(from: input[channel], byteCount: bytes)
            } else {
                buffers[channel].mData = UnsafeMutableRawPointer(input[channel])
            }
            buffers[channel].mDataByteSize = UInt32(bytes)
        }
        return noErr
    }

    @MainActor func reset() {
        audioUnit.reset()
        sampleTime = 0
    }

    @MainActor var latency: Int { Int((audioUnit.latency * sampleRate).rounded()) }
    @MainActor var tail: Double { audioUnit.tailTime }

    @MainActor func state() throws -> Data {
        guard let state = audioUnit.fullState else { throw EffectError.noState }
        return try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    @MainActor func restore(_ state: Data) throws {
        guard let state = try PropertyListSerialization.propertyList(from: state, format: nil) as? [String: Any] else { throw EffectError.noState }
        audioUnit.fullState = state
    }

    @MainActor private var isVersion3: Bool {
        var description = AudioComponentDescription()
        guard AudioComponentGetDescription(AudioComponentInstanceGetComponent(unit.audioUnit), &description) == noErr else { return false }
        return AudioComponentFlags(rawValue: description.componentFlags).contains(.isV3AudioUnit)
    }

    @MainActor var parameters: [EffectParameter] {
        let isVersion3 = isVersion3
        return (audioUnit.parameterTree?.allParameters ?? []).filter { parameter in
            parameter.flags.contains(.flag_IsWritable) && parameter.maxValue > parameter.minValue && (isVersion3 || parameter.address <= UInt64(UInt32.max))
        }.map { parameter in
            let isLogarithmic = parameter.flags.contains(.flag_DisplayLogarithmic) && parameter.minValue > 0
            return EffectParameter(travel: .init(id: parameter.address, low: Double(parameter.minValue), high: Double(parameter.maxValue), isLogarithmic: isLogarithmic),
                                   name: parameter.displayName)
        }
    }

    @MainActor func value(of parameter: UInt64) -> Double? { audioUnit.parameterTree?.parameter(withAddress: parameter).map { Double($0.value) } }
    @MainActor func setValue(_ value: Double, of parameter: UInt64) { audioUnit.parameterTree?.parameter(withAddress: parameter)?.setValue(AUValue(value), originator: watcher) }

    func moveParameter(_ parameter: UInt64, to value: Double) {
        guard isReady else { return }
        if let schedule {
            schedule(AUEventSampleTimeImmediate, 0, parameter, AUValue(value))
        } else {
            // The address of a version 2 unit's parameter is its number.
            AudioUnitSetParameter(unit.audioUnit, AudioUnitParameterID(truncatingIfNeeded: parameter), kAudioUnitScope_Global, 0, AUValue(value), 0)
        }
    }

    /// The window of a version 2 unit isn't told by itself what the audio thread changes. A version 3's follows its own parameters.
    @MainActor func showValue(_ value: Double, of parameter: UInt64) {
        guard isReady, schedule == nil else { return }
        var changed = AudioUnitParameter(mAudioUnit: unit.audioUnit, mParameterID: AudioUnitParameterID(truncatingIfNeeded: parameter), mScope: kAudioUnitScope_Global, mElement: 0)
        AUParameterListenerNotify(nil, nil, &changed)
    }

    @MainActor func watchParameters(_ touched: (@MainActor (UInt64) -> Void)?) {
        if let watcher { audioUnit.parameterTree?.removeParameterObserver(watcher) }
        watcher = touched.flatMap { touched in audioUnit.parameterTree.map { Self.watch($0, touched) } }
    }

    /// Outside of the main actor: it's told on any thread.
    private nonisolated static func watch(_ tree: AUParameterTree, _ touched: @escaping @MainActor (UInt64) -> Void) -> AUParameterObserverToken {
        tree.token(byAddingParameterObserver: { address, _ in Task { @MainActor in touched(address) } })
    }

    @MainActor func close() {
        isReady = false
        schedule = nil
        watchParameters(nil)
        if audioUnit.renderResourcesAllocated { audioUnit.deallocateRenderResources() }
        var none = AURenderCallbackStruct(inputProc: nil, inputProcRefCon: nil)
        AudioUnitSetProperty(unit.audioUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &none, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
    }

    /// The plugin's own view, or else one with a control per parameter.
    @MainActor func requestView() async -> (view: NSView, controller: NSViewController?)? {
        struct Unchecked: @unchecked Sendable { let controller: NSViewController? }
        let result: Unchecked = await withCheckedContinuation { continuation in
            audioUnit.requestViewController { continuation.resume(returning: Unchecked(controller: $0)) }
        }
        if let controller = result.controller {
            let size = controller.preferredContentSize
            if size.width > 0, size.height > 0 { controller.view.setFrameSize(size) }
            return (controller.view, controller)
        }
        return SDAudioUnitView(unit.audioUnit, NSSize(width: 480, height: 320)).map { ($0, nil) }
    }
}

/// On the audio thread: not in a method of the main actor, which would check where it runs.
private let audioUnitEffectInput: AURenderCallback = { refCon, _, _, _, frames, list in
    guard let list else { return kAudioUnitErr_InvalidParameter }
    return Unmanaged<AudioUnitEffect>.fromOpaque(refCon).takeUnretainedValue().pull(list, frames)
}
