import AVFoundation

enum SpotError: LocalizedError, Equatable {
    case notRunning, noSession, noTrack, unknownFormat(String), refused(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "Pro Tools isn't running."
        case .noSession: "No session is open in Pro Tools."
        case .noTrack: "Select an audio track in Pro Tools first."
        case .unknownFormat(let track): "The format of the track “\(track)” isn't supported."
        case .refused(let reason): "Pro Tools refused: \(reason)"
        }
    }
}

/// Sends sounds, with their settings applied, to the selected tracks in Pro Tools, from the edit cursor on.
enum Spotter {
    /// The selected audio tracks, in the order of the session.
    @concurrent static func selectedTracks() async throws -> [SpotTrack] {
        try await PTSLClient.connect { try await selectedTracks($0) }
    }

    /// The channels of a file are spread over the tracks, see `TrackShare`. `sent` is told how many jobs are done.
    /// Returns the tracks that got something.
    @concurrent static func spot(_ jobs: [SpotJob], sent: @Sendable (Int) async -> Void = { _ in }) async throws -> [SpotTrack] {
        try await PTSLClient.connect { proTools in
            // Everything that can be wrong is checked before the import: Pro Tools would keep the clip otherwise.
            let tracks = try await selectedTracks(proTools)
            let session = try await session(proTools)
            struct Selection: Decodable { let in_time: String }
            let selection: Selection = try await proTools.send(.getEditSelection, ["location_type": "TLType_Samples"])
            guard let start = Int(selection.in_time) else { throw SpotError.refused("unknown cursor position") }
            var position = start, used = 0

            for (index, job) in jobs.enumerated() {
                try Task.checkCancellation()
                // Rounded to samples of the session, a clip never starts before the end of the previous one.
                if let offset = job.offset { position = max(position, start + Int((offset * session.output.sampleRate).rounded())) }
                let channels = try job.settings.channelCount(from: Int(AVAudioFile(forReading: job.file).processingFormat.channelCount))
                let shares = TrackShare.shares(of: channels, on: tracks)
                position += try await place(job, shares, at: position, in: session, proTools)
                used = max(used, shares.count)
                await sent(index + 1)
            }
            // Pro Tools selects the last clip, on its track. All of them, so that sending again replaces them all.
            if tracks.count > 1 {
                try? await proTools.send(.selectTracksByName, ["track_names": tracks.map(\.name), "selection_mode": "SMode_Replace"])
            }
            if jobs.count > 1 || used > 1 {
                try? await proTools.send(.setTimelineSelection, [
                    "in_time": String(start), "out_time": String(position), "play_start_marker_time": String(start), "location_type": "TLType_Samples",
                ])
            }
            return Array(tracks.prefix(used))
        }
    }

    /// One clip per track, at the same place. Returns their length, in samples of the session.
    private static func place(_ job: SpotJob, _ shares: [TrackShare], at position: Int, in session: Session, _ proTools: PTSLClient) async throws -> Int {
        let folder = AppIdentity.temporaryFolder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The clips are named after the files.
        let parts = shares.map { share in
            Renderer.Part(url: folder.appending(path: (shares.count > 1 ? "\(job.name)_\(share.label)" : job.name) + ".wav"),
                          sourceChannels: share.channels, channels: share.track.channels, speakers: share.track.speakers)
        }
        let length = try await Renderer.render(job.file, frames: job.frames, settings: job.settings, to: parts, as: session.output, description: job.description)

        for (part, share) in zip(parts, shares) {
            // Pro Tools only copies a file that is exactly like those of the session, and only converts one that isn't.
            // It has its own idea of that, so when it refuses one, the other is right. Both write in the session's folder.
            let isLikeSession = (part.channels == 1 || session.isInterleaved) && session.output.encoding != .float32
            let operations = isLikeSession ? ["AOperations_CopyAudio", "AOperations_ConvertAudio"] : ["AOperations_ConvertAudio", "AOperations_CopyAudio"]
            let clips: [String]
            do {
                clips = try await importClips(part.url, operations[0], proTools)
            } catch SpotError.refused {
                clips = try await importClips(part.url, operations[1], proTools)
            }
            try await proTools.send(.spotClipsByID, [
                "src_clips": clips,
                "dst_track_id": share.track.id,
                "dst_location_data": ["location_type": "SLType_Start", "location": ["location": String(position), "time_type": "TLType_Samples"]],
            ])
        }
        return length
    }

    private struct Session {
        /// The format of the session's files.
        let output: Renderer.Output
        let isInterleaved: Bool
    }

    private static func session(_ proTools: PTSLClient) async throws -> Session {
        struct Rate: Decodable { let sample_rate: String }
        struct Depth: Decodable { let current_setting: String }
        struct Interleaved: Decodable { let current_setting: Bool }
        let rate: Rate = try await proTools.send(.getSessionSampleRate)
        let depth: Depth = try await proTools.send(.getSessionBitDepth)
        let interleaved: Interleaved = try await proTools.send(.getSessionInterleavedState)
        guard let sampleRate = Double(rate.sample_rate.drop { !$0.isNumber }) else { throw SpotError.refused("unknown sample rate") }
        let encoding: WAVWriter.Encoding = switch depth.current_setting {
        case "BDepth_16", "Bit16": .int16
        case "BDepth_32Float", "Bit32Float": .float32
        default: .int24
        }
        return Session(output: .init(sampleRate: sampleRate, encoding: encoding), isInterleaved: interleaved.current_setting)
    }

    /// Returns the ids of the new clips, one per channel.
    private static func importClips(_ file: URL, _ operation: String, _ proTools: PTSLClient) async throws -> [String] {
        struct Import: Decodable {
            struct Entry: Decodable { let destination_file_list: [Destination] }
            struct Destination: Decodable { let clip_id_list: [String] }
            let file_list: [Entry]
        }
        let imported: Import = try await proTools.send(.importAudioToClipList, [
            "file_list": [file.path(percentEncoded: false)], "audio_operations": operation,
        ], timeout: .seconds(600))
        let clips = imported.file_list.flatMap { $0.destination_file_list.flatMap(\.clip_id_list) }
        guard !clips.isEmpty else { throw SpotError.refused("the file couldn't be imported") }
        return clips
    }

    private static func selectedTracks(_ proTools: PTSLClient) async throws -> [SpotTrack] {
        struct Tracks: Decodable { let track_list: [Track] }
        struct Track: Decodable { let name: String, id: String, type: String, format: String }
        let tracks: Tracks = try await proTools.send(.getTrackList, [
            "track_filter_list": [["filter": "TLFilter_Selected", "is_inverted": false]],
            "pagination_request": ["limit": 1000, "offset": 0],
        ])
        let audio = tracks.track_list.filter { $0.type == "TType_Audio" || $0.type == "TT_Audio" }
        guard !audio.isEmpty else { throw SpotError.noTrack }
        return try audio.map {
            guard let track = SpotTrack(name: $0.name, id: $0.id, format: $0.format) else { throw SpotError.unknownFormat($0.name) }
            return track
        }
    }
}
