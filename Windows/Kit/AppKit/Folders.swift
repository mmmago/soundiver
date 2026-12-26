import Foundation
import SDPlatform

extension URL {
    /// `path(percentEncoded: false)` as on the Mac, where a folder ends with "/". On Windows, Foundation's starts with "/C:/", which programs and other apps don't take.
    public var filePath: String { hasDirectoryPath && !path.hasSuffix("/") ? path + "/" : path }
    /// As Windows writes it.
    public var shownPath: String { filePath.replacing("/", with: "\\") }

    public static var applicationSupportDirectory: URL { folder(.applicationSupportDirectory, "AppData/Local") }
    /// The settings that follow the user from one PC to another: most apps keep theirs there.
    public static var roamingDirectory: URL { ProcessInfo.processInfo.environment["APPDATA"].map { URL(filePath: $0, directoryHint: .isDirectory) } ?? folder(.applicationSupportDirectory, "AppData/Roaming") }
    public static var musicDirectory: URL { folder(.musicDirectory, "Music") }
    public static var documentsDirectory: URL { folder(.documentDirectory, "Documents") }
    public static var libraryDirectory: URL { folder(.applicationSupportDirectory, "AppData/Local") }

    private static func folder(_ kind: FileManager.SearchPathDirectory, _ usual: String) -> URL {
        FileManager.default.urls(for: kind, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: usual, directoryHint: .isDirectory)
    }
}

extension FileManager {
    /// To Windows' Recycle Bin.
    public func trashItem(at url: URL, resultingItemURL: UnsafeMutablePointer<NSURL?>?) throws {
        guard url.windowsPath.withWide({ sd_recycle($0) }) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
    }
}
