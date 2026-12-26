import AVFoundation

/// Sends sounds, with their settings applied, to the selected track in Logic Pro, at the playhead (or Marquee selection).
enum LogicSpotter {
    /// Verifies Logic Pro is running, permitted, and has an open project.
    /// Logic's Spot Region event doesn't report the selected track's format, so no channel shortage is assumed.
    @concurrent static func selectedTracks() async throws -> [SpotTrack] {
        _ = try LogicClient.querySong()
        return []
    }

    /// `sent` is told how many jobs are done.
    @concurrent static func spot(_ jobs: [SpotJob], folder: URL = SpottedFiles.folder,
                                 sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        let song = try LogicClient.querySong()

        for (index, job) in jobs.enumerated() {
            try Task.checkCancellation()
            let url = try await SpottedFiles.write(job, sampleRate: song.sampleRate > 0 ? song.sampleRate : nil, in: folder)
            do {
                try LogicClient.spotFile(url, name: job.name)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
            await sent(index + 1)
        }
        return []
    }
}
