import Foundation

/// Soundiver's own folder for pitch programs, where "Choose…" opens, in Settings > Edit. The program can be anywhere else too.
struct PitchProgramFolder {
    var url = AppIdentity.supportFolder.appending(path: "Programs", directoryHint: .isDirectory)

    func create() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func contains(_ program: URL) -> Bool {
        let folder = url.resolvingSymlinksInPath().pathComponents
        return program.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents.starts(with: folder)
    }

    /// Copies a program here and returns its copy. Another one of the same name is never replaced: the copy gets a number ("sox-2"),
    /// unless it's the same file, which is used as it is.
    func copy(_ program: URL) throws -> URL {
        try create()
        // The program itself: Homebrew's are links.
        let source = program.resolvingSymlinksInPath()
        let name = program.deletingPathExtension().lastPathComponent, suffix = program.pathExtension.isEmpty ? "" : ".\(program.pathExtension)"
        var copy = url.appending(path: name + suffix), number = 2
        while FileManager.default.fileExists(atPath: copy.path(percentEncoded: false)) {
            if FileManager.default.contentsEqual(atPath: source.path(percentEncoded: false), andPath: copy.path(percentEncoded: false)) { return copy }
            copy = url.appending(path: "\(name)-\(number)\(suffix)")
            number += 1
        }
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }
}
