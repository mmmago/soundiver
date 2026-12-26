import SwiftUI

struct TimeReadout: View {
    let title: LocalizedStringKey
    let text: String

    var body: some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(text)
        }
    }
}
