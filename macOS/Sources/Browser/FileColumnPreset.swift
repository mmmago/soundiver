import Foundation

/// A set of columns of the file list, in order, shown in one click. Some come with the app, the others are the user's.
struct FileColumnPreset: Equatable, Identifiable, Sendable {
    let name: String
    let columns: [FileColumn]

    var id: String { name }

    static let builtIn = [
        FileColumnPreset(name: "Standard", columns: FileColumn.standard),
        FileColumnPreset(name: "Sound Effects", columns: [.mark, .name, .waveform, .duration, .category, .manufacturer, .library, .channels, .sampleRate, .description]),
        FileColumnPreset(name: "Field Recording", columns: [.mark, .name, .waveform, .timecode, .duration, .scene, .take, .tape, .channels, .trackNames, .notes]),
        FileColumnPreset(name: "Technical", columns: [.mark, .name, .waveform, .duration, .channels, .sampleRate, .bitDepth, .fileType, .encoding, .peak, .loudness, .fileSize]),
        FileColumnPreset(name: "Music", columns: [.mark, .name, .waveform, .duration, .title, .artist, .library, .genre, .year]),
        FileColumnPreset(name: "Minimal", columns: [.mark, .name, .waveform, .duration]),
    ]
}
