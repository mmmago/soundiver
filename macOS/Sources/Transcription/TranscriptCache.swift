import Foundation

/// The transcripts made since the app was opened, in memory only: they're gone once it's closed.
/// One is only used while its file has the size and date it had when it was read.
struct TranscriptCache {
    struct Stamp: Equatable {
        let size: Int?
        let modified: Date?

        /// nil when the file can't be found.
        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            size = attributes[.size] as? Int
            modified = attributes[.modificationDate] as? Date
        }
    }

    private var entries: [TranscriptRequest: (transcript: Transcript, stamp: Stamp)] = [:]

    func transcript(for request: TranscriptRequest) -> Transcript? {
        guard let entry = entries[request], entry.stamp == Stamp(request.source.url) else { return nil }
        return entry.transcript
    }

    /// `stamp` is the file's, taken before it was read. Nothing is kept without it.
    mutating func keep(_ transcript: Transcript, for request: TranscriptRequest, stamp: Stamp?) {
        entries[request] = stamp.map { (transcript, $0) }
    }
}
