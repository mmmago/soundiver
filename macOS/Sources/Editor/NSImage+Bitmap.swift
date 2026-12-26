import AppKit

extension NSImage {
    /// Drawn once and for all, for a Retina display: much faster to draw again and again.
    var bitmap: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: 2))])
    }
}
