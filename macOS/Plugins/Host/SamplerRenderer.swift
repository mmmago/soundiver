/// The Host doesn't play anything itself: only how many tracks there are, for `SamplerLink`, in place of the app's own.
enum SamplerRenderer {
    static let trackCount = 8, master = trackCount, stripCount = trackCount + 1
}
