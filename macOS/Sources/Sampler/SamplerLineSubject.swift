/// What `SamplerLineNSView` shows of a track: one of its lines, or one of its ENVs.
enum SamplerLineSubject: Equatable {
    case line(SamplerLine), env(Int)

    var title: String {
        switch self {
        case .line(let line): line.title
        case .env(let index): SamplerENV.title(index)
        }
    }

    /// Where it is without any point.
    var rest: Double {
        switch self {
        case .line(let line): line.rest
        case .env: 0
        }
    }

    /// Where what it changes is drawn from.
    var ground: Double {
        switch self {
        case .line(let line): line.rest
        case .env: -1
        }
    }

    func envelope(of track: SamplerTrack) -> Envelope {
        switch self {
        case .line(let line): track.lines[line]
        case .env(let index): track.envs[index].line
        }
    }

    func set(_ envelope: Envelope, of track: inout SamplerTrack) {
        switch self {
        case .line(let line): track.lines[line] = envelope
        case .env(let index): track.envs[index].line = envelope
        }
    }

    /// What a height means. An ENV with only one control says its values: `place` is where it goes on its travel.
    @MainActor func text(ofHeight height: Double, on track: SamplerTrack, moving target: SamplerTarget?, place: (Double) -> Double) -> String {
        guard case .env = self else {
            guard case .line(let line) = self else { return "" }
            return line.text(ofHeight: height)
        }
        let position = SamplerENV.position(ofHeight: height)
        switch target {
        case .parameter(let parameter, _)?, .lfo(_, let parameter, _)?: return parameter.text(at: place(position), on: track)
        case .source(let parameter, _)?: return parameter.text(at: place(position))
        case .plugin?, nil: break
        }
        return "\(Int((position * 100).rounded()))%"
    }
}
