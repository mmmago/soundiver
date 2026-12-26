import SwiftUI

/// The number of sounds at the right end of the bar, in the room that is left. It never takes less than a large number needs:
/// the search field would otherwise change its width with each database, in a small window.
struct ResultCount: View {
    let model: AppModel

    var body: some View {
        Text("000,000 sounds")
            .fixedSize()
            .hidden()
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                ViewThatFits(in: .horizontal) {
                    if model.selectedIDs.count > 1 {
                        row(Text("\(model.selectedIDs.count) of \(model.results.count) selected"))
                        row(Text("\(model.selectedIDs.count) selected"))
                    } else {
                        row(Text("^[\(model.results.count) sound](inflect: true)"))
                        row(Text("\(model.results.count)"))
                    }
                }
            }
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    private func row(_ count: Text) -> some View { count.fixedSize() }
}
