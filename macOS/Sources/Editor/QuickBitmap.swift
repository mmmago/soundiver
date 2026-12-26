import AppKit

/// A picture drawn many times a second, put together with 8 bits per color. On a display with more colors, the views have 16 of them, where images, shadows
/// and all that is see-through take several times longer.
@MainActor
final class QuickBitmap {
    private var context: CGContext?
    private var size = CGSize.zero
    private var space: CGColorSpace?

    /// `size`: in points. `draw` works in points too; only the blur of a shadow isn't scaled there: it's to be multiplied by `scale`.
    func image(_ size: CGSize, scale: CGFloat, isFlipped: Bool, space: CGColorSpace?, _ draw: (_ context: CGContext) -> Void) -> CGImage? {
        let pixels = CGSize(width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up))
        guard pixels.width >= 1, pixels.height >= 1 else { return nil }
        let space = space.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        if context == nil || pixels != self.size || space != self.space {
            self.size = pixels
            self.space = space
            context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        guard let context else { return nil }
        context.clear(CGRect(origin: .zero, size: pixels))
        context.saveGState()
        if isFlipped { context.translateBy(x: 0, y: pixels.height) }
        context.scaleBy(x: scale, y: isFlipped ? -scale : scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: isFlipped)
        draw(context)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
        return context.makeImage()
    }
}
