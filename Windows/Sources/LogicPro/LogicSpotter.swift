/// Logic Pro is only on the Mac: it isn't among the destinations.
enum LogicSpotter {
    static func selectedTracks() async throws -> [SpotTrack] { throw LogicError() }
    static func spot(_ jobs: [SpotJob], sent: @Sendable (Int) async -> Void) async throws -> [SpotTrack] { throw LogicError() }
}

struct LogicError: Error { var setup: SpotSetup? { nil } }
