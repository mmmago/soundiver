import Accelerate

/// Runs plugins one after the other on the same channels, in place. What the audio thread uses, live and when spotting.
final class EffectPass: @unchecked Sendable {
    /// The most a plugin is given at a time.
    static let maximumFrames = 4096

    let stages: [EffectStage]
    let channels: Int
    private let block: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let stereo: UnsafeMutablePointer<UnsafeMutablePointer<Float>>

    init(stages: [EffectStage], channels: Int) {
        self.stages = stages
        self.channels = channels
        block = .allocate(capacity: max(1, channels))
        stereo = .allocate(capacity: 2)
        for side in 0..<2 {
            stereo[side] = .allocate(capacity: Self.maximumFrames)
            stereo[side].initialize(repeating: 0, count: Self.maximumFrames)
        }
    }

    deinit {
        for side in 0..<2 { stereo[side].deallocate() }
        stereo.deallocate()
        block.deallocate()
    }

    func process(_ buffers: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int) {
        guard !stages.isEmpty else { return }
        var done = 0
        while done < frames {
            let count = min(Self.maximumFrames, frames - done)
            for channel in 0..<channels { block[channel] = buffers[channel] + done }
            for stage in stages {
                if stage.throughStereo, channels == 1 {
                    stereo[0].update(from: block[0], count: count)
                    stereo[1].update(from: block[0], count: count)
                    stage.processor.process(stereo, count: 2, frames: count)
                    var half: Float = 0.5
                    vDSP_vasm(stereo[0], 1, stereo[1], 1, &half, block[0], 1, vDSP_Length(count))
                } else {
                    stage.processor.process(block, count: channels, frames: count)
                }
                silenceIfBroken(count)
            }
            done += count
        }
    }

    /// A plugin gone wrong gives values that aren't numbers, or infinite ones: they'd go through all that comes next, up to the speakers.
    private func silenceIfBroken(_ count: Int) {
        for channel in 0..<channels {
            var sum: Float = 0
            vDSP_svemg(block[channel], 1, &sum, vDSP_Length(count))
            if !sum.isFinite { vDSP_vclr(block[channel], 1, vDSP_Length(count)) }
        }
    }
}
