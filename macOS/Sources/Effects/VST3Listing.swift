import Foundation

/// The VST3 bundles that are there, and the effects known of them: what `EffectCatalog` reads from the disk each time that its list is opened.
struct VST3Listing: Sendable {
    /// By the path of the bundle.
    private(set) var plugins: [String: [EffectPlugin]] = [:]
    /// New or changed: only known by their name.
    private(set) var unread: [URL] = []
    let cache: [String: VST3Scanner.Entry]

    init(bundles: [URL] = VST3Scanner.bundles(), cache: [String: VST3Scanner.Entry] = VST3Scanner.loadCache()) {
        self.cache = cache
        for bundle in bundles {
            let path = bundle.path(percentEncoded: false)
            if let classes = VST3Scanner.moduleInfo(of: bundle) {
                plugins[path] = classes.filter(\.isEffect).map { $0.plugin(in: bundle) }
            } else if let entry = cache[path], entry.modified == VST3Scanner.modified(bundle) {
                plugins[path] = (entry.classes ?? []).filter(\.isEffect).map { $0.plugin(in: bundle) }
            } else {
                // Shown by its name until it's read.
                plugins[path] = [EffectPlugin(kind: .vst3(path: path, classID: nil), name: bundle.deletingPathExtension().lastPathComponent, manufacturer: "")]
                unread.append(bundle)
            }
        }
    }
}
