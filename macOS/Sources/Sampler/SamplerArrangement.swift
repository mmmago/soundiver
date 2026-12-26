import Foundation

/// Where the modules of the sampler are, and the sizes that the user gave them, which they keep wherever they go, hidden or not.
struct SamplerArrangement: Codable, Equatable {
    struct Size: Codable, Equatable {
        /// nil: the standard one.
        var width: Double?
        var height: Double?
    }

    var tile = SamplerTile.standard
    var sizes: [SamplerModule: Size] = [:]

    var hiddenModules: [SamplerModule] {
        let shown = Set(tile.modules)
        return SamplerModule.allCases.filter { !shown.contains($0) }
    }

    func with(_ tile: SamplerTile?) -> SamplerArrangement? { tile.map { SamplerArrangement(tile: $0, sizes: sizes) } }

    /// Where a module that is hidden could come back: near those it goes with, or else along an edge of the window.
    func adding(_ module: SamplerModule) -> [SamplerArrangement] {
        let near: [(SamplerTileSide, SamplerModule)] = switch module {
        case .keys: [(.top, .velocity)]
        case .velocity: [(.bottom, .keys), (.left, .lines)]
        case .modulations: [(.right, .waveform)]
        case .amp: [(.left, .pitch), (.left, .waveform)]
        case .pitch: [(.right, .amp), (.left, .waveform)]
        case .playback: [(.top, .lines), (.bottom, .waveform)]
        case .lines: [(.bottom, .playback), (.bottom, .waveform)]
        case .mixer: [(.top, .effects)]
        case .waveform, .effects: []
        }
        let all = Set(tile.modules), isAtLeft = module == .keys || module == .velocity
        return (near.map { ($0, Set([$1])) } + [(isAtLeft ? .left : .bottom, all), (isAtLeft ? .bottom : .right, all)]).compactMap { with(tile.inserting(module, $0, of: $1)) }
    }
}
