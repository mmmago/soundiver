import AVFoundation
import SoundiverKit

extension SoundDetails {
    /// The picture in the metadata of a file.
    @concurrent static func artwork(of url: URL) async -> Data? { AVAudioFile.artwork(of: url) }
}
