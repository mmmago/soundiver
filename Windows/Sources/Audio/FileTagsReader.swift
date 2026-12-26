import AVFoundation
import SoundiverKit

let kAFInfoDictionary_Title = "title", kAFInfoDictionary_Artist = "artist", kAFInfoDictionary_Composer = "composer", kAFInfoDictionary_Album = "album"
let kAFInfoDictionary_Genre = "genre", kAFInfoDictionary_Year = "year", kAFInfoDictionary_RecordedDate = "recorded date", kAFInfoDictionary_Copyright = "copyright"
let kAFInfoDictionary_EncodingApplication = "encoding application", kAFInfoDictionary_Comments = "comments"

extension AudioMetadata {
    /// Windows' tags of a file, each on one line.
    static func infoDictionary(of url: URL) -> [String: String] {
        AVAudioFile.tags(of: url).compactMapValues { $0.oneLine.isEmpty ? nil : $0.oneLine }
    }
}
