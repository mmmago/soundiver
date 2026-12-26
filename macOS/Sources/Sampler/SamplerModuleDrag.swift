import Foundation

/// A module of the sampler under the mouse, and what dropping it there would do.
struct SamplerModuleDrag: Equatable {
    let module: SamplerModule
    let point: CGPoint
    let drop: SamplerDrop?
}
