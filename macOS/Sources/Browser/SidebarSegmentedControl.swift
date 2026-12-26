import AppKit
import SwiftUI

/// Full-width macOS segmented control that adapts smoothly to the sidebar width.
struct SidebarSegmentedControl<Selection: Hashable>: NSViewRepresentable {
    let options: [(Selection, String)]
    @Binding var selection: Selection
    let accentColor: RGBColor?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: options.map(\.1),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyAppearance(to: control)
        updateSelection(in: control)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if control.segmentCount != options.count {
            control.segmentCount = options.count
        }
        for (index, option) in options.enumerated() where control.label(forSegment: index) != option.1 {
            control.setLabel(option.1, forSegment: index)
        }
        applyAppearance(to: control)
        updateSelection(in: control)
    }

    private func applyAppearance(to control: NSSegmentedControl) {
        let color = accentColor?.nsColor ?? .controlAccentColor
        if #available(macOS 26, *) {
            control.selectedSegmentBezelColor = color
        } else {
            // Before macOS 26, the gray of the default accent comes out darker than the segments that aren't selected: macOS's own look is clear.
            control.selectedSegmentBezelColor = accentColor?.isClose(to: .defaultAccent) == true ? nil : color
        }
    }

    private func updateSelection(in control: NSSegmentedControl) {
        if let index = options.firstIndex(where: { $0.0 == selection }), control.selectedSegment != index {
            control.selectedSegment = index
        }
    }

    @MainActor final class Coordinator: NSObject {
        var parent: SidebarSegmentedControl

        init(_ parent: SidebarSegmentedControl) { self.parent = parent }

        @objc func changed(_ sender: NSSegmentedControl) {
            let index = sender.selectedSegment
            if parent.options.indices.contains(index) {
                parent.selection = parent.options[index].0
            }
        }
    }
}
