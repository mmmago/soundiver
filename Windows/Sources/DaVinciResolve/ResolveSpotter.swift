/// DaVinci Resolve is only among the destinations on the Mac: not made for Windows yet.
enum ResolveSpotter {
    static func selectedTracks() async throws -> [SpotTrack] { throw ResolveError() }
    static func spot(_ jobs: [SpotJob], sent: @Sendable (Int) async -> Void) async throws -> [SpotTrack] { throw ResolveError() }
}

enum ResolveClient { static let bundleIdentifierPrefix = "Resolve" }

struct ResolveError: Error { var setup: SpotSetup? { nil } }
