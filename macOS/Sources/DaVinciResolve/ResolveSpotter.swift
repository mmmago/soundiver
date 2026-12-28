import AVFoundation

/// Sends sounds, with their settings applied, to the timeline open in DaVinci Resolve Studio, from the playhead on.
/// Resolve doesn't say which tracks are selected: each sound goes whole on the first track of its format that is free there, or on a new one.
enum ResolveSpotter {
    private struct State: Decodable {
        /// Its identifier.
        let timeline: String
        /// In seconds from the start of the timeline, as all that is placed.
        let playhead: Double
        let sampleRate: Double
    }

    private struct Placed: Decodable { let end: Double, track: Int, trackName: String }

    /// The widest track that Resolve has.
    static let mostChannels = 36

    /// Any track that it would go to: they aren't chosen before the sound is ready.
    @concurrent static func selectedTracks(client: ResolveClient? = nil) async throws -> [SpotTrack] {
        let _: State = try await (client ?? .running()).send("state")
        return [SpotTrack(name: "A track of DaVinci Resolve", id: "", channels: mostChannels)]
    }

    /// `sent` is told how many jobs are done. Returns the tracks that got something.
    @concurrent static func spot(_ jobs: [SpotJob], client: ResolveClient? = nil, folder: URL = SpottedFiles.folder,
                                 sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        let client = try client ?? .running()
        let state: State = try await client.send("state")
        var position = state.playhead
        var tracks: [SpotTrack] = []
        var lastTrack = 0

        for (index, job) in jobs.enumerated() {
            try Task.checkCancellation()
            var job = job
            if let offset = job.offset { position = max(position, state.playhead + offset) }
            let sourceChannels = Int(try AVAudioFile(forReading: job.file).processingFormat.channelCount)
            var channels = job.settings.channelCount(from: sourceChannels)
            let layout = job.settings.spottedChannels.isEmpty ? job.settings.conversion.layout(from: sourceChannels) : nil
            if channels > mostChannels {
                job = job.keeping(channels: mostChannels)
                channels = mostChannels
            }
            let url = try await SpottedFiles.write(job, sampleRate: state.sampleRate, in: folder)
            let placed: Placed
            do {
                let file = try AVAudioFile(forReading: url)
                placed = try await client.send("place", [
                    "timeline": state.timeline,
                    "position": position,
                    "duration": Double(file.length) / file.processingFormat.sampleRate,
                    "path": url.path(percentEncoded: false),
                    "name": job.name,
                    "bin": ResolveScript.bin,
                    "kind": trackKind(of: layout, channels: channels),
                    "channels": channels,
                    "track": lastTrack,
                ], timeout: .seconds(60))
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
            position = placed.end
            lastTrack = placed.track
            if !tracks.contains(where: { $0.id == String(placed.track) }) {
                tracks.append(SpotTrack(name: placed.trackName, id: String(placed.track), channels: channels))
            }
            await sent(index + 1)
        }
        return tracks
    }

    /// What Resolve calls a track with these channels. "Adaptive" is only a number of channels.
    static func trackKind(of layout: ChannelFormat?, channels: Int) -> String {
        switch layout {
        case .lcr: "lcr"
        case .lrc: "lrc"
        case .lcrs: "lcrs"
        case .lrcs, .surround40: "lrcs"
        case .quad: "quad"
        case .surround50: "5.0"
        case .surround51: "5.1"
        case .surround70: "7.0"
        case .surround71: "7.1"
        default: channels == 1 ? "mono" : channels == 2 ? "stereo" : "adaptive\(channels)"
        }
    }
}

private extension SpotJob {
    /// Only its first channels.
    func keeping(channels: Int) -> SpotJob {
        var settings = settings
        settings.spottedChannels = Array((settings.spottedChannels.isEmpty ? Array(0..<channels) : settings.spottedChannels).prefix(channels))
        var job = SpotJob(file: file, settings: settings, description: description)
        (job.frames, job.name, job.offset) = (frames, name, offset)
        return job
    }
}
