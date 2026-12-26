import AudioToolbox
import AVFoundation

struct AudioMetadata: Equatable, Sendable {
    var duration: Double = 0
    var channels = 0
    var sampleRate: Double = 0
    var bitDepth = 0
    var description = ""
    /// The sound library it comes from, when its metadata says it: iXML (UCS, Soundminer, ASWG), the product of RIFF INFO, or the album of other formats.
    var library = ""

    static let extensions: Set<String> = ["wav", "wave", "bwf", "rf64", "w64", "aif", "aiff", "aifc", "caf", "flac", "mp3", "m4a", "aac"]

    /// WAV and AIFF headers are read directly: it's much faster than opening the audio, and Core Audio
    /// doesn't give their descriptions. Everything else goes through Core Audio.
    static func read(_ url: URL) throws -> AudioMetadata {
        if let reader = ChunkReader(url: url), let metadata = reader.riff() ?? reader.aiff(), metadata.sampleRate > 0, metadata.channels > 0 {
            return metadata
        }
        let file = try AVAudioFile(forReading: url)
        let format = file.fileFormat
        var metadata = AudioMetadata(duration: Double(file.length) / format.sampleRate, channels: Int(format.channelCount),
                                     sampleRate: format.sampleRate, bitDepth: Int(format.streamDescription.pointee.mBitsPerChannel))
        let tags = infoDictionary(of: url)
        metadata.description = [kAFInfoDictionary_Comments, kAFInfoDictionary_Title].lazy.compactMap { tags[$0] }.first { !$0.isEmpty } ?? ""
        metadata.library = tags[kAFInfoDictionary_Album] ?? ""
        return metadata
    }

    /// The names a recorder gave the channels of a WAV ("MixL", "Boom"…), by channel from 0: from iXML, or else from "bext".
    static func channelNames(of url: URL) -> [Int: String] {
        ChunkReader(url: url)?.channelNames() ?? [:]
    }
}

extension String {
    /// Descriptions are shown on one line: field recorders put line breaks in theirs.
    var oneLine: String {
        split { $0.isWhitespace || $0.isNewline || $0 == "\0" }.joined(separator: " ")
    }
}

/// Field recorders fill the description with technical fields, one per line: "sSPEED=024.000-ND", "sTAKE=01", "sNOTE=wind"…
/// Sound Devices starts their names with an s, Zoom with a z.
struct RecorderFields {
    /// What the sound engineer typed, the only one that describes the sound.
    let note: String
    /// The names of the tracks, by channel from 0: "sTRK1=MixL".
    let tracks: [Int: String]
    /// Every field by its name without the recorder's letter: "TAKE", "SCENE", "TAPE"…
    let values: [String: String]

    /// nil when the text is an ordinary description.
    init?(_ text: String) {
        let fields = text.split(whereSeparator: \.isNewline).compactMap { $0.wholeMatch(of: /\s*[a-z]?([A-Z][A-Z0-9_]*)=(.*)/)?.output }
        guard fields.count >= 2 else { return nil }
        note = fields.first { $0.1 == "NOTE" }.map { String($0.2).oneLine } ?? ""
        var tracks: [Int: String] = [:]
        for field in fields {
            guard let number = field.1.wholeMatch(of: /TRK([0-9]+)/).flatMap({ Int($0.output.1) }), number >= 1 else { continue }
            let name = String(field.2).oneLine
            if !name.isEmpty { tracks[number - 1] = name }
        }
        self.tracks = tracks
        values = Dictionary(fields.map { (String($0.1), String($0.2).oneLine) }, uniquingKeysWith: { a, _ in a })
    }
}
