import AudioToolbox
import AVFoundation

extension AudioMetadata {
    /// Core Audio's tags of a file (`kAFInfoDictionary_…`), each on one line.
    static func infoDictionary(of url: URL) -> [String: String] {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return [:] }
        defer { AudioFileClose(file) }
        var info: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<CFDictionary?>.size)
        guard AudioFileGetProperty(file, kAudioFilePropertyInfoDictionary, &size, &info) == noErr,
              let tags = info?.takeRetainedValue() as? [String: Any] else { return [:] }
        return tags.compactMapValues { value in
            let text = ((value as? String) ?? (value as? NSNumber)?.stringValue)?.oneLine
            return text?.isEmpty == false ? text : nil
        }
    }
}
