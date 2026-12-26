@testable import Soundiver

extension SamplerArrangement {
    /// The first standard one, with every module but the modulations: the piano over the velocity at the left, AMP and PITCH beside the waveform.
    static let former = SamplerArrangement(tile: .split(.column, [
        .split(.row, [
            .split(.column, [.module(.keys), .module(.velocity)]),
            .split(.column, [.split(.row, [.module(.amp), .module(.pitch), .module(.waveform)]), .module(.playback), .module(.lines)]),
        ]),
        .module(.mixer),
        .module(.effects),
    ]), sizes: [.waveform: Size(height: 256), .keys: Size(height: 184)])
}
