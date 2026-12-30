import Foundation
import Testing
@testable import Soundiver

/// What the list of effects shows before anything is loaded.
@Suite struct VST3ListingTests {
    private func bundle(_ name: String, in folder: URL, moduleInfo: String? = nil) throws -> URL {
        let bundle = folder.appending(path: name + ".vst3")
        let resources = bundle.appending(path: "Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        if let moduleInfo { try Data(moduleInfo.utf8).write(to: resources.appending(path: "moduleinfo.json")) }
        return bundle
    }

    @Test func onlyNewAndChangedBundlesAreRead() throws {
        let scratch = try Scratch()
        let told = try bundle("Told", in: scratch.url, moduleInfo: """
            {"Name": "Told", "Classes": [{"CID": "0123456789ABCDEF0123456789ABCDEF", "Category": "Audio Module Class", "Name": "Told", "Vendor": "Maker", "Sub Categories": ["Fx"]}]}
            """)
        let known = try bundle("Known", in: scratch.url), changed = try bundle("Changed", in: scratch.url), new = try bundle("New", in: scratch.url), broken = try bundle("Broken", in: scratch.url)
        func entry(_ bundle: URL, _ name: String?, age: TimeInterval = 0) -> VST3Scanner.Entry {
            let classes = name.map { [VST3Class(scanned: ["classID": "FEDCBA9876543210FEDCBA9876543210", "name": $0, "vendor": "Maker", "category": "Audio Module Class", "subCategories": "Fx"])] }
            return VST3Scanner.Entry(modified: VST3Scanner.modified(bundle).addingTimeInterval(-age), classes: classes)
        }
        func path(_ bundle: URL) -> String { bundle.path(percentEncoded: false) }
        // As it comes back from the disk: a date that changed on the way would have everything read again each time.
        let cache = try JSONDecoder().decode([String: VST3Scanner.Entry].self, from: JSONEncoder().encode([path(known): entry(known, "Known effect"), path(changed): entry(changed, "Former", age: 60), path(broken): entry(broken, nil)]))
        let listing = VST3Listing(bundles: [told, known, changed, new, broken], cache: cache)
        #expect(listing.unread == [changed, new])
        #expect(listing.plugins[path(told)]?.map(\.name) == ["Told"])
        #expect(listing.plugins[path(known)]?.map(\.name) == ["Known effect"])
        // By the names of their files until they're read.
        #expect(listing.plugins[path(changed)] == [EffectPlugin(kind: .vst3(path: path(changed), classID: nil), name: "Changed", manufacturer: "")])
        #expect(listing.plugins[path(new)]?.map(\.name) == ["New"])
        // One that couldn't be read isn't tried again.
        #expect(listing.plugins[path(broken)] == [])
    }

    /// Three that can't be read, one after the other: the count goes to its end.
    @MainActor @Test func newBundlesAreCounted() async throws {
        let scratch = try Scratch(), catalog = EffectCatalog()
        let bundles = try (1...3).map { try bundle("New \($0)", in: scratch.url) }
        await catalog.read(VST3Listing(bundles: bundles, cache: [:]), saves: false)
        #expect(catalog.scan == EffectCatalog.ScanProgress(done: 3, total: 3))
        #expect(catalog.plugins == [])
    }
}
