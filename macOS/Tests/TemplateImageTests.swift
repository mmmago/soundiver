import SwiftUI
import Testing
@testable import Soundiver

/// The shapes of the LFOs and the lines of the surround panel are drawn in black, as templates: in another color than the text's, they're lost in the dark.
@MainActor @Suite struct TemplateImageTests {
    @Test(arguments: [true, false]) func drawnTemplatesTakeTheColor(isTemplate: Bool) throws {
        let image = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { bounds in
            NSColor.black.setFill()
            NSBezierPath(rect: bounds).fill()
            return true
        }
        image.isTemplate = isTemplate
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: Image(nsImage: image).foregroundStyle(.white))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        let color = try #require(picture.colorAt(x: picture.pixelsWide / 2, y: picture.pixelsHigh / 2))
        #expect(color.alphaComponent > 0.95 && (isTemplate ? color.redComponent > 0.95 : color.redComponent < 0.05), "\(color)")
    }
}
