import Foundation

/// A file that Soundiver wrote for a DAW, remembered so that nothing else is ever taken out of the folder it's in.
struct SpottedFile: Codable, Hashable, Sendable {
    let path: String
    /// `SpotTarget`'s name, nil for those from before they were remembered.
    let target: String?
    let date: Date
    /// The file's own number on its disk: another file under the same name has another one. Its size and date don't tell, some DAWs write in it.
    let number: UInt64
    /// Not kept once its DAW is closed.
    var isTemporary: Bool

    var url: URL { URL(filePath: path) }

    init?(_ url: URL, target: SpotTarget?, date: Date? = nil, isTemporary: Bool = false) {
        path = url.path(percentEncoded: false)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path), let number = attributes[.systemFileNumber] as? UInt64 else { return nil }
        self.target = target?.rawValue
        self.date = date ?? .now
        self.number = number
        self.isTemporary = isTemporary
    }

    enum State { case there(size: Int64), gone, unreachable }

    /// `unreachable` while its folder isn't there: a disk that isn't connected.
    var state: State {
        let files = FileManager.default
        guard let attributes = try? files.attributesOfItem(atPath: path) else {
            return files.fileExists(atPath: url.deletingLastPathComponent().path(percentEncoded: false)) ? .gone : .unreachable
        }
        return attributes[.systemFileNumber] as? UInt64 == number ? .there(size: attributes[.size] as? Int64 ?? 0) : .gone
    }
}
