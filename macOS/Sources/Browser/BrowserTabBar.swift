import SwiftUI

/// Under the bar of the file list, while there is more than one tab: one button per tab, all as wide, the one in front lit.
/// Closing tabs with their cross keeps the width they had until the mouse leaves the bar: the next one comes under the mouse,
/// with its cross where the last one was, so several are closed without moving it.
struct BrowserTabBar: View {
    let model: AppModel

    static let height = 28.0, spacing = 4.0

    @State private var width = 0.0
    @State private var frozenWidth: Double?
    /// Where the mouse is over the tabs. The tab under it is worked out from it, not from the tabs' own hover:
    /// a tab that slides under a mouse that doesn't move isn't told.
    @State private var mouse: CGPoint?

    var body: some View {
        let count = model.tabs.count
        let tabWidth = frozenWidth ?? max(0, (width - Self.spacing * Double(count - 1)) / Double(max(1, count)))
        let hovered = mouse.flatMap { index(at: $0, tabWidth: tabWidth, count: count) }
        HStack(spacing: Self.spacing) {
            ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                BrowserTabItem(model: model, tab: tab, isHovered: hovered == index) {
                    frozenWidth = tabWidth
                    model.closeTab(tab.id)
                }
                .frame(width: tabWidth)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        // A tab opened meanwhile (⌘T): they all have to fit again.
        .onChange(of: count) { old, new in if new > old { frozenWidth = nil } }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location): mouse = location
            case .ended:
                mouse = nil
                if frozenWidth != nil { withAnimation(.easeOut(duration: 0.2)) { frozenWidth = nil } }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .modifier(BarBackground())
    }

    private func index(at point: CGPoint, tabWidth: Double, count: Int) -> Int? {
        guard tabWidth > 0, point.x >= 0, point.y >= 0, point.y <= Self.height else { return nil }
        let index = Int(point.x / (tabWidth + Self.spacing))
        let start = Double(index) * (tabWidth + Self.spacing)
        return index < count && point.x <= start + tabWidth ? index : nil
    }
}
