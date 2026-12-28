import SwiftUI

/// Beside the waveform: the time being heard, and the selected portions.
struct TimeReadouts: View {
    let model: AppModel

    private static let columnSpacing: CGFloat = 8
    private static let lineSpacing: CGFloat = 5

    var body: some View {
        let portions = model.portions.isEmpty ? Portions([0..<model.frameCount]) : model.portions
        Grid(alignment: .trailing, horizontalSpacing: Self.columnSpacing, verticalSpacing: Self.lineSpacing) {
            GridRow {
                Text("Current").foregroundStyle(.secondary)
                // Over the longest it can be, not in the grid: otherwise the whole window was laid out again at each change, half of a core.
                Text(time(model.frameCount))
                    .hidden()
                    .overlay(alignment: .trailing) {
                        // The position isn't observable: it's read as often as it can be seen to change.
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: !model.player.isPlaying)) { _ in
                            Text(time(model.player.position ?? model.restingPlayhead)).fixedSize()
                        }
                    }
            }
            TimeReadout(title: "In", text: time(portions.start ?? 0))
            TimeReadout(title: "Out", text: time(portions.end ?? 0))
            TimeReadout(title: "Length", text: time(portions.length))
        }
        // Hung under the last line, not in the grid: the others don't move when they come and go, whatever their width.
        .overlay(alignment: .bottomTrailing) {
            let length = time(portions.length)
            VStack(alignment: .trailing, spacing: Self.lineSpacing) {
                if model.settings.changesLength {
                    line(model.settings.speedChange.isNormal ? "Pitched" : "Speed",
                         time(Int(portions.ranges.reduce(0) { $0 + model.settings.playedLength(of: $1) })), as: length)
                        .help(model.settings.speedChange.isNormal ? "The length once pitched, as sent to Pro Tools" : "The length with the speed change, as sent to Pro Tools")
                }
                if portions.count > 1 {
                    line("Portions", portions.count.formatted(), as: length)
                        .help("Length is that of all the portions together")
                }
            }
            .fixedSize()
            .padding(.top, Self.lineSpacing)
            // Without a height, it goes down from the bottom of the grid.
            .frame(height: 0, alignment: .top)
        }
        .font(.callout.monospacedDigit())
        .frame(width: 128)
        // In the middle of what is between the edge of the window and the marks of the gain fader, which are a little further than its frame.
        .offset(x: 3)
        // The fader's own middle: its title and its value are as high.
        .frame(maxHeight: .infinity)
    }

    /// A line under the grid, its title where the grid's are: its value takes the room of `template`, a time like the grid's values.
    private func line(_ title: LocalizedStringKey, _ value: String, as template: String) -> some View {
        HStack(spacing: Self.columnSpacing) {
            Text(title).foregroundStyle(.secondary)
            ZStack(alignment: .trailing) {
                Text(template).hidden()
                Text(value)
            }
        }
    }

    private func time(_ frame: Int) -> String {
        TimeText.string(Double(frame) / model.sampleRate, decimals: 3)
    }
}
