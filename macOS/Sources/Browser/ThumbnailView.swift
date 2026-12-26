import AppKit

/// A cell of the waveform column.
final class ThumbnailView: NSTableCellView {
    var thumbnail: Thumbnail? { didSet { if thumbnail != oldValue { needsDisplay = true } } }
    /// nil is the accent color of macOS.
    var color: RGBColor? { didSet { if color != oldValue { needsDisplay = true } } }
    /// The file isn't on disk (disconnected disk, moved file): its waveform is faded. Set with `setMissing(_:animated:)`.
    private(set) var isMissing = false

    private static let missingAlpha: CGFloat = 0.3
    /// The icon of the database in the sidebar takes the same time (`DatabaseLabel`).
    static let fadeDuration: TimeInterval = 0.3

    /// Set by the table when the row is selected.
    override var backgroundStyle: NSView.BackgroundStyle { didSet { needsDisplay = true } }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        // The fade is the layer's opacity, so that it can be animated.
        wantsLayer = true
    }

    /// Fades the waveform when its file can't be found, and back when it's there again. Animated when a disk comes or goes, not when the cell is shown for another row.
    func setMissing(_ missing: Bool, animated: Bool) {
        let alpha = missing ? Self.missingAlpha : 1
        if animated {
            guard missing != isMissing else { return }
            isMissing = missing
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().alphaValue = alpha
            }
        } else {
            isMissing = missing
            // A reused cell may still be fading for the row it had before.
            layer?.removeAllAnimations()
            alphaValue = alpha
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let thumbnail, let context = NSGraphicsContext.current?.cgContext else { return }
        let area = bounds.insetBy(dx: 2, dy: 3)
        let scale = CGFloat(min(1, thumbnail.peak)) / 127 * area.height / 2
        let step = area.width / CGFloat(Thumbnail.binCount)
        let path = CGMutablePath()
        for bin in 0..<Thumbnail.binCount {
            let x = area.minX + CGFloat(bin) * step
            path.addLine(orMoveTo: CGPoint(x: x, y: area.midY + max(0.25, CGFloat(thumbnail.bins[bin * 2 + 1]) * scale)), first: bin == 0)
        }
        for bin in (0..<Thumbnail.binCount).reversed() {
            path.addLine(to: CGPoint(x: area.minX + CGFloat(bin) * step, y: area.midY + min(-0.25, CGFloat(thumbnail.bins[bin * 2]) * scale)))
        }
        path.closeSubpath()
        let fill = backgroundStyle == .emphasized ? NSColor.alternateSelectedControlTextColor : (color?.nsColor ?? .controlAccentColor)
        context.setFillColor(fill.cgColor)
        context.addPath(path)
        context.fillPath()
    }
}

private extension CGMutablePath {
    func addLine(orMoveTo point: CGPoint, first: Bool) {
        if first { move(to: point) } else { addLine(to: point) }
    }
}
