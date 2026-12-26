import SwiftUI

/// The room a search field takes when it's just as wide as its prompt. What is laid over it doesn't change it.
struct SearchFieldSpace: View {
    let prompt: String
    let symbol: String

    var body: some View {
        HStack(spacing: SearchField.spacing) {
            Image(systemName: symbol)
            Text(prompt)
                .fixedSize()
                // The field draws its text a little inside.
                .padding(.trailing, 8)
        }
        .padding(.horizontal, SearchField.horizontalPadding)
        .frame(height: SearchField.height)
        .hidden()
    }
}
