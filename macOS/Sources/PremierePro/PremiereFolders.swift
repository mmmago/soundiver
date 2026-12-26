import Foundation

/// Where Adobe's apps look for their extensions, and what makes them take one that isn't signed.
extension PremiereExtension {
    static var extensions: URL { URL.homeDirectory.appending(path: "Library/Application Support/Adobe/CEP/extensions", directoryHint: .isDirectory) }

    /// Returns whether it wasn't on yet.
    static func enableDebugMode(_ version: Int) -> Bool {
        let defaults = UserDefaults(suiteName: "com.adobe.CSXS.\(version)")
        guard defaults?.string(forKey: "PlayerDebugMode") != "1" else { return false }
        defaults?.set("1", forKey: "PlayerDebugMode")
        return true
    }
}
