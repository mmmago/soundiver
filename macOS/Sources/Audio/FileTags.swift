import Foundation

/// The chunks of a WAV or an AIFF as they are, for the panel's metadata (`SoundDetails`). Read when a sound is shown, never stored.
struct FileTags: Sendable {
    /// "RIFF", "RF64", "BW64", "AIFF" or "AIFC".
    var container = ""
    /// The chunks in the order of the file: "fmt", "bext", "iXML", "data"…
    var chunks: [String] = []
    /// WAV: 1 integer PCM, 3 floating point, 0xFFFE extensible (see `subFormat`).
    var formatTag: UInt16 = 0
    var subFormat: UInt16 = 0
    var validBits = 0
    var channelMask: UInt32 = 0
    /// AIFF-C: "NONE", "sowt", "fl32"…
    var compression = ""
    var broadcast: BroadcastExtension?
    var ixml = ""
    /// RIFF INFO: "IART", "ICOP", "IKEY"…
    var info: [String: String] = [:]
    /// AIFF: "NAME", "AUTH", "(c) ", "ANNO".
    var text: [String: String] = [:]

    /// The fields of the recorder in "bext" (Sound Devices, Zoom), when it wrote some.
    var recorder: RecorderFields? { broadcast.flatMap { RecorderFields($0.rawDescription) } }
}
