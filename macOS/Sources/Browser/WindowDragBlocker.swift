import SwiftUI

/// Behind a field at the top of the window: a drag that starts in it selects its text instead of moving the window (`WindowDragBlockerNSView`).
struct WindowDragBlocker: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragBlockerNSView { WindowDragBlockerNSView() }
    func updateNSView(_ view: WindowDragBlockerNSView, context: Context) {}
}
