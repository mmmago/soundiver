import SwiftUI

/// A tab of `BrowserTabBar`: its title in the middle, the cross that closes it on the left while the mouse is over it.
/// A click brings it in front; ⇧-click selects the tabs from the one in front to it, ⌘-click one more or one less: closed together.
struct BrowserTabItem: View {
    let model: AppModel
    let tab: BrowserTab
    let isHovered: Bool
    let close: () -> Void

    var body: some View {
        let isCurrent = tab.id == model.currentTabID
        let isSelected = model.isTabSelected(tab.id)
        let title = model.title(of: tab)
        Button(action: click) {
            Text(title)
                .font(.callout.weight(isCurrent ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, minHeight: BrowserTabBar.height)
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .background(background(isCurrent: isCurrent, isSelected: isSelected), in: .rect(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(isSelected ? AnyShapeStyle(.tint.opacity(isCurrent ? 0.5 : 0.3)) : AnyShapeStyle(.separator))
                }
                .contentShape(.rect(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) {
            if isHovered {
                Button(closeTitle, systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
                    .padding(.leading, 6)
                    // The key closes the tabs in front, not those the mouse is over.
                    .help(model.isTabSelected(tab.id) ? model.keys.hint(closeTitle, .closeTab) : closeTitle)
            }
        }
        .help(title)
        .contextMenu {
            Button(closeTitle) { model.closeTab(tab.id) }
            Button("Close Other Tabs") { model.closeOtherTabs(than: tab.id) }
        }
    }

    private var closeTitle: String {
        let count = model.closingCount(of: tab.id)
        return count > 1 ? "Close \(count) Tabs" : "Close Tab"
    }

    private func click() {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift) {
            model.extendTabSelection(to: tab.id)
        } else if modifiers.contains(.command) {
            model.toggleTabSelection(tab.id)
        } else {
            model.selectTab(tab.id)
        }
    }

    private func background(isCurrent: Bool, isSelected: Bool) -> AnyShapeStyle {
        if isCurrent { AnyShapeStyle(.tint.opacity(0.16)) }
        else if isSelected { AnyShapeStyle(.tint.opacity(0.08)) }
        else if isHovered { AnyShapeStyle(.quaternary) }
        else { AnyShapeStyle(.quinary) }
    }
}
