import Foundation
import SDPlatform
import SoundiverKit

extension Indexer {
    struct FoundFile { let path: String, size: Int64, modified: Double }

    private final class Found { var files: [FoundFile] = [] }

    /// The paths have "/" between their folders, as on the Mac.
    static func walk(_ root: String) throws -> (files: [FoundFile], isComplete: Bool) {
        let found = Found()
        var isComplete = true
        let isRead = root.withWide { root in
            sd_walk(root, Unmanaged.passUnretained(found).toOpaque(), { _, _, name in
                let name = String(decodingCString: name!, as: UTF16.self)
                return !name.hasPrefix(".") && !Indexer.packages.contains((name as NSString).pathExtension.lowercased())
            }, { user, path, name, size, modified in
                let name = String(decodingCString: name!, as: UTF16.self)
                guard !name.hasPrefix("."), AudioMetadata.extensions.contains((name as NSString).pathExtension.lowercased()) else { return }
                Unmanaged<Found>.fromOpaque(user!).takeUnretainedValue().files.append(FoundFile(path: String(decodingCString: path!, as: UTF16.self), size: size, modified: modified))
            }, &isComplete)
        }
        guard isRead else { throw CocoaError(FileManager.default.fileExists(atPath: root) ? .fileReadNoPermission : .fileReadNoSuchFile) }
        return (found.files, isComplete)
    }
}
