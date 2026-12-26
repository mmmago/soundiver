import Foundation
import SDPlatform
import SoundiverKit

/// Where Adobe's apps look for their extensions, and what makes them take one that isn't signed.
extension PremiereExtension {
    static var extensions: URL { URL.roamingDirectory.appending(path: "Adobe/CEP/extensions", directoryHint: .isDirectory) }

    /// Returns whether it wasn't on yet.
    static func enableDebugMode(_ version: Int) -> Bool {
        "Software\\Adobe\\CSXS.\(version)".withWide { key in "PlayerDebugMode".withWide { name in "1".withWide { sd_registry_set(key, name, $0) } } }
    }
}
