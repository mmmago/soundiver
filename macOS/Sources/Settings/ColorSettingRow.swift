import SwiftUI

/// A color that can be chosen, or left at its default.
struct ColorSettingRow: View {
    let title: String
    /// nil uses `fallback`.
    @Binding var color: RGBColor?
    let fallback: RGBColor

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                // Kept in the layout so showing or hiding it never shifts the row's height.
                Button("Reset to Default", systemImage: "arrow.clockwise", action: reset)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .opacity(color == nil ? 0 : 1)
                    .allowsHitTesting(color != nil)
                    .accessibilityHidden(color == nil)
                    .help(color == nil ? "" : "Reset to default")
                ColorPicker(title, selection: picked, supportsOpacity: false)
                    .labelsHidden()
            }
        }
    }

    private var picked: Binding<Color> {
        Binding {
            (color ?? fallback).color
        } set: { new in
            guard let new = RGBColor(color: new) else { return }
            // The color panel sends back the color it's given: that isn't a choice.
            if new.isClose(to: fallback) {
                color = nil
                return
            }
            color = new
        }
    }

    private func reset() { color = nil }
}
