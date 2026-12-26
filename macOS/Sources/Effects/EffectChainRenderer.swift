import Accelerate
import AudioToolbox
import os
import Synchronization

/// The audio thread's side of `EffectChainUnit`: the sound comes in with the channels of the file, goes through the effects,
/// then is routed to the outputs of the interface.
final class EffectChainRenderer: @unchecked Sendable {
    struct State {
        var pass: EffectPass?
        /// `gains[output][input]`
        var routing: [[Float]] = []
    }

    /// The audio thread only takes it when it's free: while the chain changes, a block is silent.
    let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// How long the output has been silent, in frames: the player stops once a tail has died out.
    let quietFrames = Atomic<Int>(0)
    /// For whoever has its own buffers (the sampler's tracks): the effects alone, in place, without the routing. false when there are none, or
    /// while the chain changes: the sound goes by as it is.
    func process(_ buffers: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int) -> Bool {
        state.withLockIfAvailableUnchecked { state in
            guard let pass = state.pass, !pass.stages.isEmpty else { return false }
            pass.process(buffers, frames: frames)
            return true
        } ?? false
    }

    /// Before `process`, on the audio thread: moves a setting of a plugin, if it's in the way of the sound.
    func setParameter(_ parameter: UInt64, to value: Double, of processor: ObjectIdentifier) {
        state.withLockIfAvailableUnchecked { state in
            guard let pass = state.pass else { return }
            for stage in pass.stages where ObjectIdentifier(stage.processor) == processor { stage.processor.moveParameter(parameter, to: value) }
        }
    }

    private var inputList: UnsafeMutableAudioBufferListPointer?
    private var inputs: [UnsafeMutablePointer<Float>] = []
    private var outputs: [UnsafeMutablePointer<Float>] = []
    private var capacity = 0

    /// Before rendering starts, never during.
    func allocate(inputChannels: Int, outputChannels: Int, frames: Int) {
        deallocate()
        capacity = max(frames, EffectPass.maximumFrames)
        inputs = (0..<inputChannels).map { _ in .allocate(capacity: capacity) }
        outputs = (0..<outputChannels).map { _ in .allocate(capacity: capacity) }
        inputList = AudioBufferList.allocate(maximumBuffers: max(1, inputChannels))
    }

    private func deallocate() {
        (inputs + outputs).forEach { $0.deallocate() }
        inputs = []
        outputs = []
        inputList.map { free($0.unsafeMutablePointer) }
        inputList = nil
    }

    deinit { deallocate() }

    func render(_ timestamp: UnsafePointer<AudioTimeStamp>, _ frames: AUAudioFrameCount, _ output: UnsafeMutablePointer<AudioBufferList>,
                _ pull: AURenderPullInputBlock?) -> AUAudioUnitStatus {
        let count = Int(frames)
        guard let pull, let inputList, count <= capacity else { return kAudioUnitErr_TooManyFramesToProcess }
        let bytes = UInt32(count * MemoryLayout<Float>.size)
        for (channel, buffer) in inputs.enumerated() {
            inputList[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(buffer))
        }
        var flags = AudioUnitRenderActionFlags()
        let status = pull(&flags, timestamp, frames, 0, inputList.unsafeMutablePointer)
        guard status == noErr else { return status }
        for (channel, buffer) in inputs.enumerated() {
            if let data = inputList[channel].mData, data != UnsafeMutableRawPointer(buffer) {
                buffer.update(from: data.assumingMemoryBound(to: Float.self), count: count)
            }
        }
        let list = UnsafeMutableAudioBufferListPointer(output)
        for channel in 0..<list.count {
            if list[channel].mData == nil, channel < outputs.count { list[channel].mData = UnsafeMutableRawPointer(outputs[channel]) }
            list[channel].mDataByteSize = bytes
        }
        let routed: Void? = state.withLockIfAvailableUnchecked { state in
            inputs.withUnsafeBufferPointer { state.pass?.process($0.baseAddress!, frames: count) }
            for (index, gains) in state.routing.enumerated() where index < list.count {
                guard let destination = list[index].mData?.assumingMemoryBound(to: Float.self) else { continue }
                vDSP_vclr(destination, 1, vDSP_Length(count))
                for (source, gain) in gains.enumerated() where gain != 0 && source < inputs.count {
                    var gain = gain
                    vDSP_vsma(inputs[source], 1, &gain, destination, 1, destination, 1, vDSP_Length(count))
                }
            }
            for index in state.routing.count..<max(state.routing.count, list.count) {
                if let data = list[index].mData { memset(data, 0, Int(bytes)) }
            }
        }
        if routed == nil {
            for index in 0..<list.count {
                if let data = list[index].mData { memset(data, 0, Int(bytes)) }
            }
        }
        var peak: Float = 0
        for index in 0..<list.count {
            guard let data = list[index].mData?.assumingMemoryBound(to: Float.self) else { continue }
            var channelPeak: Float = 0
            vDSP_maxmgv(data, 1, &channelPeak, vDSP_Length(count))
            peak = max(peak, channelPeak)
        }
        // Under -80 dB.
        if peak < 0.0001 { quietFrames.add(count, ordering: .relaxed) } else { quietFrames.store(0, ordering: .relaxed) }
        return noErr
    }
}
