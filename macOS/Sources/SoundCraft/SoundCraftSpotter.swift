import AVFoundation

/// Sends sounds, with their settings applied, to the selected audio tracks in SoundCraft, from the edit cursor on.
enum SoundCraftSpotter {
    private struct State: Decodable {
        struct Track: Decodable { let id: Int, name: String, kind: String, format: String }
        /// In samples of the session.
        struct Selection: Decodable { let start: Int, tracks: [Int] }
        let tracks: [Track]
        let selection: Selection
        let sample_rate: Double
    }

    private struct Imported: Decodable {
        struct Clip: Decodable { let clip: Int }
        let imported: [Clip]
    }

    /// For the answers that don't matter.
    private struct Done: Decodable {}

    /// The order of the channels in all of SoundCraft's formats, that of the bits of a WAV mask: rear surrounds before the side ones, L R C.
    private static let speakerOrder: [Speaker] = [
        .left, .right, .center, .lfe, .leftSurround, .rightSurround, .leftRearSurround, .rightRearSurround, .leftCenter, .rightCenter,
        .leftWide, .rightWide, .leftSideSurround, .rightSideSurround, .centerSurround,
        .topFrontLeft, .topFrontRight, .topRearLeft, .topRearRight, .topSideLeft, .topSideRight,
    ]

    /// The selected audio tracks, in the order of the session.
    @concurrent static func selectedTracks(port: Int = SoundCraftClient.port) async throws -> [SpotTrack] {
        try await connect(port: port) { try spotTracks(in: try $0.send("session.inspect")) }
    }

    /// `sent` is told how many jobs are done. Returns the tracks that got something.
    @concurrent static func spot(_ jobs: [SpotJob], port: Int = SoundCraftClient.port, folder: URL = SpottedFiles.folder,
                                 sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        try await connect(port: port) { soundCraft in
            let state: State = try soundCraft.send("session.inspect")
            let tracks = try spotTracks(in: state)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            let start = state.selection.start
            var position = start
            var used = 0

            for (index, job) in jobs.enumerated() {
                try Task.checkCancellation()
                if let offset = job.offset { position = max(position, start + Int((offset * state.sample_rate).rounded())) }
                let sourceChannels = Int(try AVAudioFile(forReading: job.file).processingFormat.channelCount)
                let shares = TrackShare.shares(of: job.settings.channelCount(from: sourceChannels), on: tracks)
                guard !shares.isEmpty else { continue }

                let layout = shares.count == 1 && job.settings.spottedChannels.isEmpty ? job.settings.conversion.layout(from: sourceChannels) : nil
                var settings = job.settings
                if let layout, layout.speakers.count == shares[0].channels.count, let order = channelOrder(of: layout.speakers) { settings.spottedChannels = order }

                let rendered: [(part: Renderer.Part, share: TrackShare, name: String)] = shares.map { share in
                    let name = shares.count > 1 ? "\(job.name)_\(share.label)" : job.name
                    // SoundCraft repeats the channels of a clip over a wider track. That's right for a mono sound on a stereo one; past that,
                    // the other speakers have to be silent.
                    let isFilled = share.track.channels > 2 && share.channels.count < share.track.channels
                    let part = Renderer.Part(url: SpottedFiles.newFile(named: name, in: folder), sourceChannels: share.channels,
                                             channels: isFilled ? share.track.channels : share.channels.count,
                                             speakers: isFilled ? share.track.speakers : layout?.waveMask ?? 0)
                    return (part, share, name)
                }

                var placed = 0
                do {
                    let frames = try await Renderer.render(job.file, frames: job.frames, settings: settings, to: rendered.map(\.part),
                                                           as: .init(sampleRate: state.sample_rate, encoding: .float32), description: job.description)
                    for entry in rendered {
                        let answer: Imported = try soundCraft.execute("file.import_audio", [
                            "path": entry.part.url.path(percentEncoded: false),
                            "track": Int(entry.share.track.id) ?? 0,
                            "at": position,
                        ], timeout: .seconds(60))
                        placed += 1
                        // The clip is named after its file, which can have a number more. Renaming is one more step to undo: only when needed.
                        if let clip = answer.imported.first?.clip, entry.part.url.deletingPathExtension().lastPathComponent != entry.name {
                            let _: Done = try soundCraft.execute("clip.rename", ["clip": clip, "name": entry.name])
                        }
                    }
                    position += frames
                    used = max(used, shares.count)
                } catch {
                    // Those already in the session are kept: it refers to them.
                    for entry in rendered[placed...] { try? FileManager.default.removeItem(at: entry.part.url) }
                    throw error
                }
                await sent(index + 1)
            }
            // What was spotted, on the same tracks as before: a second spot replaces it.
            if used > 0 {
                let _: Done = try soundCraft.execute("edit.select", ["tracks": state.selection.tracks, "start": start, "end": position, "exact": true])
            }
            return Array(tracks.prefix(used))
        }
    }

    /// Which channel goes where to be in SoundCraft's order. nil when they already are, or when some speakers aren't in its formats.
    static func channelOrder(of speakers: [Speaker]) -> [Int]? {
        let places = speakers.compactMap(speakerOrder.firstIndex(of:))
        guard places.count == speakers.count, places != places.sorted() else { return nil }
        return places.indices.sorted { places[$0] < places[$1] }
    }

    /// Turns the control server on, for the next time SoundCraft is opened, when it doesn't answer.
    private static func connect<Result>(port: Int, _ body: (SoundCraftClient) async throws -> Result) async throws -> Result {
        do {
            return try await SoundCraftClient.connect(port: port, body)
        } catch SoundCraftError.notConnected {
            try? SoundCraftClient.enableControl()
            throw SoundCraftError.notConnected
        }
    }

    private static func spotTracks(in state: State) throws -> [SpotTrack] {
        let selected = Set(state.selection.tracks)
        let tracks = state.tracks.filter { selected.contains($0.id) && $0.kind == "audio" }
        guard !tracks.isEmpty else { throw SoundCraftError.noTrack }
        return try tracks.map { track in
            // "7.1.4", "7.1 SDDS": as Pro Tools' "7_1_4" and "7_1_SDDS".
            let format = track.format.replacing(".", with: "_").replacing(" SDDS", with: "_SDDS")
            guard let spotTrack = SpotTrack(name: track.name, id: String(track.id), format: format) else {
                throw SoundCraftError.refused("“\(track.name)” has a format that Soundiver doesn't know (\(track.format))")
            }
            return spotTrack
        }
    }
}
