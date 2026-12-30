import Foundation

/// The channel the user soloed, to solo it again in the next files: the one with the same name ("Boom"), wherever the recorder put it,
/// or else the one with the same number.
struct FollowedSolo: Equatable, Sendable {
    let channel: Int
    /// The name the recorder gave it.
    let name: String?
    /// The only channel of a mono sound, chosen to be transcribed: followed in the mono sounds, and only there.
    var isMono = false

    /// In a file with `count` channels. nil when it has no such channel, or only one: there is then nothing to solo.
    /// Without `url`, only the number counts.
    func channel(in url: URL?, count: Int) -> Int? {
        if isMono { return count == 1 ? 0 : nil }
        guard count >= 2 else { return nil }
        if let name, let url {
            let same = AudioMetadata.channelNames(of: url).filter { $0.key < count && $0.value.caseInsensitiveCompare(name) == .orderedSame }.keys
            if let found = same.contains(channel) ? channel : same.min() { return found }
        }
        return channel < count ? channel : nil
    }
}
