import Foundation
import Synchronization

/// Hears of the files made for a DAW while they are (`SpottedFiles.newFile`), whichever spotter makes them.
final class SpottedFilesJournal: Sendable {
    @TaskLocal static var current: SpottedFilesJournal?

    private let names = Mutex<[URL]>([])

    var urls: [URL] { names.withLock { $0 } }
    func add(_ url: URL) { names.withLock { $0.append(url) } }
}
