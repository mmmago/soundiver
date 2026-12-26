import Foundation
import SDPlatform

/// A view with a window of Windows' own over it, for what draws by itself: the window of a plugin.
@MainActor open class NativeView: NSView {
    /// That window, while the view is in one of the app's.
    public private(set) var native: UnsafeMutableRawPointer?
    /// Once it's there; then when the app's window goes to a screen of another scale.
    public var opened: (UnsafeMutableRawPointer) -> Void = { _ in }, scaleSet: (CGFloat) -> Void = { _ in }
    private var placed = SDRect()

    open override func viewWillMove(toWindow newWindow: NSWindow?) {
        window?.natives(self, false)
        if let native { sd_child_destroy(native) }
        native = nil
    }
    open override func viewDidMoveToWindow() {
        guard let window else { return }
        window.natives(self, true)
        placed = place(in: window)
        native = sd_child_create(window.sd, Int32(placed.x), Int32(placed.y), Int32(placed.width), Int32(placed.height))
        if let native { opened(native) }
    }
    open override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); place() }
    open override func viewDidChangeBackingProperties() { if let window { scaleSet(window.backingScaleFactor) } }

    private func place(in window: NSWindow) -> SDRect {
        let scale = window.backingScaleFactor, corner = topLeftInWindow
        func pixels(_ points: CGFloat) -> Double { (points * scale).rounded() }
        return SDRect(x: pixels(corner.x), y: pixels(corner.y + window.stripHeight), width: max(1, pixels(frame.width)), height: max(1, pixels(frame.height)))
    }
    private var topLeftInWindow: CGPoint { toRoot(CGPoint(x: bounds.minX, y: isFlipped ? bounds.minY : bounds.maxY)) }

    /// Where its view is by now.
    func place() {
        guard let window, let native else { return }
        let place = place(in: window)
        guard place.x != placed.x || place.y != placed.y || place.width != placed.width || place.height != placed.height else { return }
        placed = place
        sd_child_place(native, Int32(place.x), Int32(place.y), Int32(place.width), Int32(place.height))
    }
}
