import Foundation

/// One case per column. To add one: a case here, its text or its view, and its sort if it has one.
enum FileColumn: String, CaseIterable {
    case mark, name, waveform, duration, channels, sampleRate, description

    var title: String {
        switch self {
        case .mark: "•"
        case .name: "Name"
        case .waveform: "Waveform"
        case .duration: "Duration"
        case .channels: "Ch"
        case .sampleRate: "Rate"
        case .description: "Description"
        }
    }

    var width: (ideal: CGFloat, min: CGFloat, max: CGFloat) {
        switch self {
        case .mark: (24, 24, 24)
        case .name: (270, 100, 900)
        case .waveform: (190, 60, 600)
        case .duration: (74, 60, 120)
        case .channels: (36, 30, 60)
        case .sampleRate: (66, 50, 100)
        case .description: (360, 80, 3000)
        }
    }

    var sort: FileSort? {
        switch self {
        case .mark: .marked
        case .name: .name
        case .waveform: nil
        case .duration: .duration
        case .channels: .channels
        case .sampleRate: .sampleRate
        case .description: .description
        }
    }

    /// How it's sorted on the first click: the marked files come first.
    var sortsAscending: Bool { self != .mark }

    var isNumeric: Bool { [.duration, .channels, .sampleRate].contains(self) }

    func text(for file: SoundFile) -> String {
        switch self {
        case .name: file.name
        case .mark, .waveform: ""
        case .duration: file.duration > 0 ? TimeText.string(file.duration, decimals: file.duration < 60 ? 2 : 0) : "–"
        case .channels: file.channels > 0 ? String(file.channels) : "–"
        case .sampleRate: file.sampleRate > 0 ? "\((file.sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz" : "–"
        case .description: file.description
        }
    }
}
