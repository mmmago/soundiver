import AudioToolbox
import Synchronization

/// The audio thread's side of `FadeUnit`: a gain that goes to 0 or 1 in `FadeRenderer.duration`, sample by sample.
final class FadeRenderer: @unchecked Sendable {
    /// From silence to full level, or back.
    static let duration = 0.01

    /// Where the gain goes: open (1) or closed (0).
    private let isOpen = Atomic<Bool>(true)
    /// The gain is closed and has reached 0.
    private let reachedSilence = Atomic<Bool>(false)
    /// The audio thread's own.
    private var gain: Float = 1
    private var step: Float = 1 / Float(48000 * duration)

    var isSilent: Bool { reachedSilence.load(ordering: .acquiring) }

    func open() {
        reachedSilence.store(false, ordering: .releasing)
        isOpen.store(true, ordering: .releasing)
    }

    func close() {
        isOpen.store(false, ordering: .releasing)
    }

    /// Before rendering starts, never during.
    func prepare(sampleRate: Double) {
        step = Float(1 / max(1, sampleRate * Self.duration))
    }

    func render(_ frames: AUAudioFrameCount, _ output: UnsafeMutablePointer<AudioBufferList>, _ timestamp: UnsafePointer<AudioTimeStamp>,
                _ pull: AURenderPullInputBlock?) -> AUAudioUnitStatus {
        guard let pull else { return kAudioUnitErr_NoConnection }
        var flags = AudioUnitRenderActionFlags()
        // In place: the input is rendered in the output's buffers, or the output takes the input's.
        let status = pull(&flags, timestamp, frames, 0, output)
        guard status == noErr else { return status }
        let goal: Float = isOpen.load(ordering: .acquiring) ? 1 : 0
        let count = Int(frames)
        let list = UnsafeMutableAudioBufferListPointer(output)
        if gain == goal {
            if goal == 0 {
                for buffer in list { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
                reachedSilence.store(true, ordering: .releasing)
            }
            return noErr
        }
        let start = gain, step = goal > start ? step : -step
        for buffer in list {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            var level = start
            for frame in 0..<min(count, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) {
                level = step > 0 ? min(goal, level + step) : max(goal, level + step)
                data[frame] *= level
            }
        }
        gain = step > 0 ? min(goal, start + step * Float(count)) : max(goal, start + step * Float(count))
        if gain == 0 { reachedSilence.store(true, ordering: .releasing) }
        return noErr
    }
}
