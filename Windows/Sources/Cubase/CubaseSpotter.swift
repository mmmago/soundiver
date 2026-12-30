import Foundation

/// Cubase is only among the destinations on the Mac: its script needs a virtual MIDI port, which an app can't make on Windows.
enum CubaseSpotter {
    static func selectedTracks() async throws -> [SpotTrack] { throw CubaseError() }
    static func spot(_ jobs: [SpotJob], sent: @Sendable (Int) async -> Void) async throws -> [SpotTrack] { throw CubaseError() }
}

enum CubaseClient { static let bundleIdentifierPrefix = "Cubase" }

enum CubaseRemoteScript {
    static let filename = "", folder = URL(filePath: "C:/")
    static func install() throws { throw CubaseError() }
}

struct CubasePort {
    static let shared = CubasePort()
    func open() throws { throw CubaseError() }
}

struct CubaseError: Error {
    static let importSettings = ""
    var setup: SpotSetup? { nil }
}
