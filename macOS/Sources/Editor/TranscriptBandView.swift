import AppKit

/// The words of the soloed channel, at the top of the waveform, over the first channel, where they are said (see `TranscriptLayout`).
/// The phrase being heard is shown whole, its word lit. The mouse goes through to the waveform.
final class TranscriptBandView: NSView {
    static let height: CGFloat = 20

    private static let font = NSFont.systemFont(ofSize: 11)
    private static let activeFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    var transcript: Transcript? {
        didSet { if transcript != oldValue { relayout() } }
    }
    var highlightColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }

    /// From a time in seconds to a position.
    private var origin = 0.0
    private var framesPerPoint = 1.0
    private var sampleRate = 48000.0
    /// Where the playhead is, in seconds, and whether it's playing.
    private var time = 0.0
    private var isPlaying = false
    private var placement: TranscriptLayout?
    private var activeWord: Int?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setGeometry(origin: Double, framesPerPoint: Double, sampleRate: Double) {
        guard origin != self.origin || framesPerPoint != self.framesPerPoint || sampleRate != self.sampleRate else { return }
        self.origin = origin
        self.framesPerPoint = framesPerPoint
        self.sampleRate = sampleRate
        relayout()
    }

    /// While it plays, the phrase stays up for a moment after it's said, as a subtitle would.
    func setTime(_ time: Double, isPlaying: Bool) {
        self.time = time
        self.isPlaying = isPlaying
        let (phrase, word) = active()
        if phrase != placement?.subtitle?.phrase { relayout() } else if word != activeWord {
            activeWord = word
            needsDisplay = true
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    private func x(of seconds: Double) -> CGFloat { CGFloat((seconds * sampleRate - origin) / framesPerPoint) }

    private func active() -> (phrase: Int?, word: Int?) {
        guard let transcript else { return (nil, nil) }
        var phrase = transcript.phrase(at: time)
        if phrase == nil, isPlaying, let last = transcript.phrases.lastIndex(where: { $0.end <= time }), time - transcript.phrases[last].end < 1 {
            phrase = last
        }
        return (phrase, phrase.flatMap { transcript.word(at: time, in: transcript.phrases[$0]) })
    }

    private func relayout() {
        guard let transcript, bounds.width > 0 else {
            placement = nil
            needsDisplay = true
            return
        }
        let (phrase, word) = active()
        activeWord = word
        let space = (" " as NSString).size(withAttributes: [.font: Self.font]).width
        placement = TranscriptLayout(transcript, width: bounds.width, active: phrase, x: x(of:),
                                  measure: { ($0 as NSString).size(withAttributes: [.font: Self.activeFont]).width },
                                  space: space, ellipsis: ("…" as NSString).size(withAttributes: [.font: Self.font]).width)
        needsDisplay = true
    }

    /// The word drawn at `x`, and the time it starts.
    func word(at x: CGFloat) -> TranscriptWord? {
        placement?.word(at: x).flatMap { transcript?.words[$0] }
    }

    /// The whole phrase with the word at `x`.
    func phraseText(at x: CGFloat) -> String? {
        guard let transcript, let index = placement?.word(at: x),
              let phrase = transcript.phrases.first(where: { $0.words.contains(index) }) else { return nil }
        return transcript.text(of: phrase)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let transcript, let placement else { return }
        NSColor.windowBackgroundColor.withAlphaComponent(0.75).setFill()
        bounds.fill(using: .sourceOver)

        // Where something is said, all along the bottom of the band.
        highlightColor.withAlphaComponent(0.45).setFill()
        for phrase in transcript.phrases {
            let start = x(of: phrase.start), end = x(of: phrase.end)
            guard end >= 0, start <= bounds.width else { continue }
            CGRect(x: start, y: bounds.height - 2, width: max(1, end - start), height: 2).fill(using: .sourceOver)
        }

        let baseline = (bounds.height - 2 - Self.font.boundingRectForFont.height) / 2
        let quiet: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor]
        for word in placement.words {
            (transcript.words[word.index].text as NSString).draw(at: CGPoint(x: word.x, y: baseline), withAttributes: quiet)
        }
        for x in placement.ellipses {
            ("…" as NSString).draw(at: CGPoint(x: x, y: baseline), withAttributes: quiet)
        }

        guard let subtitle = placement.subtitle else { return }
        let frame = subtitle.frame
        let pill = CGRect(x: frame.minX - 5, y: 1, width: frame.maxX - frame.minX + 10, height: bounds.height - 4)
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
        for word in subtitle.words {
            let isActive = word.index == activeWord && (isPlaying || transcript.words[word.index].start <= time)
            let attributes: [NSAttributedString.Key: Any] = [.font: Self.activeFont, .foregroundColor: isActive ? highlightColor : NSColor.labelColor]
            (transcript.words[word.index].text as NSString).draw(at: CGPoint(x: word.x, y: baseline), withAttributes: attributes)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
