import AppKit
import SwiftUI

/// Gives the first pane of an HSplitView its width when the window opens: HSplitView ignores the ideal width and opens it at its minimum.
/// Goes in the background of that pane. The divider can only be placed once the window is on screen: until `placed` is called, the pane's
/// minimum has to be `width`, so that nothing moves in front of the user. After that, the divider is the user's.
struct InitialSplitWidth: NSViewRepresentable {
    let width: CGFloat
    let placed: () -> Void

    func makeNSView(context: Context) -> PlacingView { PlacingView(width: width, placed: placed) }
    func updateNSView(_ view: PlacingView, context: Context) {}

    final class PlacingView: NSView {
        private let width: CGFloat
        private let placed: () -> Void
        private var isPlaced = false

        init(width: CGFloat, placed: @escaping () -> Void) {
            self.width = width
            self.placed = placed
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layout() {
            super.layout()
            guard !isPlaced, window != nil else { return }
            // Once the split view has laid out its panes: it would undo it.
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        private func place() {
            guard !isPlaced, let splitView, splitView.bounds.width > width else { return }
            isPlaced = true
            splitView.setPosition(width, ofDividerAt: 0)
            placed()
        }

        /// The nearest one with its panes side by side.
        private var splitView: NSSplitView? {
            sequence(first: self as NSView, next: \.superview).lazy
                .compactMap { $0 as? NSSplitView }
                .first { $0.isVertical }
        }
    }
}
