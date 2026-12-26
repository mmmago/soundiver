import SwiftUI

/// The yellow "Buy me a coffee" link of the About window.
struct BuyMeACoffeeButton: View {
    var body: some View {
        Link(destination: URL(string: "https://buymeacoffee.com/mmmago")!) {
            Label("Buy me a coffee", systemImage: "cup.and.saucer.fill")
                .foregroundStyle(.black)
        }
        .buttonStyle(AboutButtonStyle(color: .yellow))
    }
}
