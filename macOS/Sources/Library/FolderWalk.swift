import Darwin
import Foundation

extension Indexer {
    struct FoundFile { let path: String, size: Int64, modified: Double }

    static func walk(_ root: String) throws -> (files: [FoundFile], isComplete: Bool) {
        var files: [FoundFile] = []
        var isComplete = true
        guard let rootPath = strdup(root) else { throw CocoaError(.fileReadUnknown) }
        defer { free(rootPath) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [rootPath, nil]
        guard let tree = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { throw CocoaError(.fileReadNoSuchFile) }
        defer { fts_close(tree) }
        while let entry = fts_read(tree) {
            let info = Int32(entry.pointee.fts_info)
            let isRoot = entry.pointee.fts_level == 0
            switch info {
            case FTS_D:
                guard !isRoot else { continue }
                let path = String(cString: entry.pointee.fts_path)
                let name = (path as NSString).lastPathComponent
                if name.hasPrefix(".") || packages.contains((name as NSString).pathExtension.lowercased()) {
                    fts_set(tree, entry, FTS_SKIP)
                }
            case FTS_F:
                let path = String(cString: entry.pointee.fts_path)
                let name = (path as NSString).lastPathComponent
                guard !name.hasPrefix("."), AudioMetadata.extensions.contains((name as NSString).pathExtension.lowercased()),
                      let stat = entry.pointee.fts_statp?.pointee,
                      // Only in the cloud: reading it would download it.
                      stat.st_flags & UInt32(SF_DATALESS) == 0 else { continue }
                let relative = path.dropFirst(root.count).drop { $0 == "/" }
                files.append(FoundFile(path: String(relative), size: Int64(stat.st_size),
                                       modified: Double(stat.st_mtimespec.tv_sec) + Double(stat.st_mtimespec.tv_nsec) / 1e9))
            case FTS_DNR, FTS_ERR, FTS_NS:
                if isRoot { throw CocoaError(.fileReadNoPermission) }
                isComplete = false
            default: break
            }
        }
        return (files, isComplete)
    }
}
