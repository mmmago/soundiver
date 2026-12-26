import Foundation

/// The room that a module needs, and what it does with more.
struct SamplerModuleSpec: Equatable {
    let module: SamplerModule
    let state: SamplerModuleState
    /// Something is at its left or at its right (`SamplerTile.isBeside`).
    var isAtSide = false

    /// From this width, the options are in one row. Otherwise the envelope of the notes is under them.
    static let playbackRow: CGFloat = 940
    /// From this width, the knobs of the pitch are side by side when they're too high on top of each other.
    static let pitchRow: CGFloat = 178, pitchColumn: CGFloat = 256
    /// From this width, the knobs of the grains are in one row.
    static let grainRow: CGFloat = 632
    /// Of the title of what folds.
    static let title: CGFloat = 20

    /// The mixer at a side: its tracks are rows, one under the other, until it's wide enough for all of them side by side.
    func hasRows(width: CGFloat) -> Bool { module == .mixer && isAtSide && width < SamplerMixer.wholeWidth }

    var minimumWidth: CGFloat {
        switch module {
        case .keys, .modulations: 200
        case .velocity: 170
        case .amp: 108
        case .pitch: 62
        case .waveform: 340
        case .playback: 540
        case .lines: 600
        case .mixer: isAtSide ? 230 : 320
        case .effects: 200
        }
    }

    /// Until the user gives it another.
    var standardWidth: CGFloat {
        switch module {
        case .velocity: 200
        case .amp: 121
        case .pitch: 69
        case .waveform: 600
        case .playback: Self.playbackRow
        case .lines: 800
        case .mixer: isAtSide ? 300 : SamplerMixer.wholeWidth
        case .effects: 600
        default: minimumWidth
        }
    }

    /// Those with the highest take the room that is left, and give way first.
    var widthStretch: Int {
        switch module {
        case .waveform, .lines: 4
        case .mixer: 3
        case .playback, .effects: 2
        default: 1
        }
    }

    /// 0: it's as high as what it has.
    var heightStretch: Int {
        switch module {
        case .velocity, .modulations: 3
        case .lines: state.isLineShown ? 3 : 0
        case .waveform, .amp, .pitch: 2
        case .keys: state.showsModulations ? 3 : 1
        case .mixer: state.isMixerShown ? 1 : 0
        case .playback, .effects: 0
        }
    }

    var isHeightFixed: Bool { heightStretch == 0 }

    func minimumHeight(width: CGFloat) -> CGFloat {
        switch module {
        case .keys: 112
        case .velocity: 142
        case .modulations: 120
        case .amp: 150
        case .pitch: width < Self.pitchRow ? Self.pitchColumn : 112
        case .waveform: 150 + (state.showsGrain ? width < Self.grainRow ? 84 : 44 : 0)
        case .playback: width < Self.playbackRow ? 64 : 28
        case .lines: Self.title + (state.isLineShown ? 6 + SamplerLinePanel.least : 0)
        case .mixer: Self.title + (state.isMixerShown ? 6 + 180 : 0)
        case .effects: 22
        }
    }

    func standardHeight(width: CGFloat) -> CGFloat {
        switch module {
        case .velocity, .modulations: 200
        case .amp, .pitch: 256
        case .waveform: 220
        case .lines where state.isLineShown: 200
        case .mixer where state.isMixerShown: 262
        default: minimumHeight(width: width)
        }
    }
}
