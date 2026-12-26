import Foundation

/// One clip to make and to place in Pro Tools.
struct SpotJob: Equatable, Sendable {
    let file: URL
    /// nil sends the whole file.
    var frames: Range<Int>?
    /// For the sampler: those that are selected in the file, which goes there whole.
    var portions = Portions()
    let settings: AudioSettings
    let description: String
    /// What the clip is called.
    var name: String
    /// How many seconds after the start of the first clip this one starts. nil puts it right after the previous one.
    var offset: Double?

    init(file: URL, settings: AudioSettings, description: String) {
        self.file = file
        self.settings = settings
        self.description = description
        name = file.deletingPathExtension().lastPathComponent
    }

    /// One job per portion, or one for the whole file when there is none.
    func split(into portions: Portions, sampleRate: Double, placement: PortionPlacement) -> [SpotJob] {
        portions.ranges.enumerated().map { index, range in
            var job = self
            job.frames = range
            if portions.count > 1 { job.name += "-" + (index + 1).formatted(.number.precision(.integerLength(2...)).grouping(.never).locale(.init(identifier: "en_US_POSIX"))) }
            if placement == .originalSpacing {
                // The gaps are stretched like the sound itself.
                job.offset = settings.playedLength(of: portions.ranges[0].lowerBound..<range.lowerBound) / sampleRate
            }
            return job
        }.nonEmpty ?? [self]
    }
}

private extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}
