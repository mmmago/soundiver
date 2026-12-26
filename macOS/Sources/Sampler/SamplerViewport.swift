import Foundation

/// The part of the sound in view, the same in the waveform and in the line of the track, which may not be as wide: the sound is then stretched to its own width.
@MainActor
final class SamplerViewport {
    weak var waveform: SamplerWaveformNSView?
    weak var line: SamplerLineNSView?
    /// In place of the line.
    weak var lfo: SamplerLFONSView?

    /// First visible frame, and how many frames a point covers: nil shows the whole sound.
    private(set) var origin = 0.0
    private var zoomLevel: Double?
    private var sample: SampleData?
    private var width: CGFloat = 0
    /// The frame that the last note plays.
    private(set) var playhead: Int?
    /// Those that are drawn: of every note, but for those in grains, which have none.
    private(set) var playheads: [Int] = []

    /// What is heard now of the track shown. `isMoving`: its LFOs go on, heard or not.
    func follow(_ output: SamplerTrackOutput?, isSounding: Bool, isMoving: Bool) {
        playhead = isSounding ? output?.position : nil
        let shown = playhead == nil ? [] : output?.shownPlayheads ?? []
        if shown != playheads {
            playheads = shown
            line?.playheadMoved()
        }
        lfo?.follow(isMoving ? output : nil, isPlaying: !shown.isEmpty)
    }

    /// Another sound is shown whole.
    func show(_ sample: SampleData?) {
        guard sample != self.sample else { return }
        self.sample = sample
        zoomLevel = nil
        origin = 0
        moved()
    }

    func resize(to width: CGFloat) {
        guard width != self.width else { return }
        self.width = width
        if zoomLevel != nil { setZoom(framesPerPoint, around: 0) } else { moved() }
    }

    private var frames: Int { sample?.frames ?? 0 }
    private var fitZoom: Double { Double(max(1, frames)) / Double(max(1, width)) }
    var framesPerPoint: Double { zoomLevel ?? fitZoom }

    /// `across`: the width of the view, that of the waveform by default.
    func framesPerPoint(across width: CGFloat) -> Double { framesPerPoint / scale(width) }
    func x(of frame: Double, across width: CGFloat? = nil) -> CGFloat { CGFloat((frame - origin) / framesPerPoint * scale(width)) }
    func frame(at x: CGFloat, across width: CGFloat? = nil) -> Double { origin + Double(x) / scale(width) * framesPerPoint }

    private func scale(_ width: CGFloat?) -> Double { width.map { $0 > 0 && self.width > 0 ? Double($0 / self.width) : 1 } ?? 1 }

    /// Around the playhead or the middle of the view.
    func zoom(by factor: Double) {
        let x = playhead.map { x(of: Double($0)) }.flatMap { (0...width).contains($0) ? $0 : nil } ?? width / 2
        setZoom(framesPerPoint / factor, around: x)
    }

    private func setZoom(_ level: Double, around x: CGFloat) {
        guard frames > 0 else { return }
        let anchor = frame(at: x)
        // As close as 20 points per sample.
        let clamped = level.clamped(min(0.05, fitZoom), fitZoom)
        zoomLevel = clamped >= fitZoom ? nil : clamped
        scroll(to: anchor - Double(x) * framesPerPoint)
    }

    private func scroll(to frame: Double) {
        origin = frame.clamped(0, max(0, Double(frames) - framesPerPoint * width))
        moved()
    }

    private func moved() {
        waveform?.viewportMoved()
        line?.viewportMoved()
        lfo?.viewportMoved()
    }

    // MARK: Trackpad and wheel, over either view

    func magnify(by amount: CGFloat, at x: CGFloat, across width: CGFloat? = nil) { setZoom(framesPerPoint / (1 + amount), around: x / scale(width)) }

    /// `zooms`: with ⌘.
    func scroll(by delta: CGSize, isPrecise: Bool, zooms: Bool, at x: CGFloat, across width: CGFloat? = nil) {
        let speed: Double = isPrecise ? 1 : 10
        if zooms {
            setZoom(framesPerPoint * pow(1.01, -delta.height * speed), around: x / scale(width))
        } else {
            let distance = abs(delta.width) > abs(delta.height) ? delta.width : delta.height
            scroll(to: origin - Double(distance) * framesPerPoint * speed / scale(width))
        }
    }
}
