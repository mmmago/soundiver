import SwiftUI

/// Behind a control at the top of the window, where there is little else to take it by: dragged, the control moves the window, and it isn't clicked.
/// With `movesWindow` false (a field with a text), a drag is the control's: it selects the text (`WindowDragHandleNSView`).
struct WindowDragHandle: NSViewRepresentable {
    var movesWindow = true

    func makeNSView(context: Context) -> WindowDragHandleNSView { WindowDragHandleNSView() }
    func updateNSView(_ view: WindowDragHandleNSView, context: Context) { view.movesWindow = movesWindow }
}
