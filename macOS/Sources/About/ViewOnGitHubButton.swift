import SwiftUI

/// The black "View on GitHub" button of the About window (white in dark mode, where black wouldn't stand out).
/// Fills the width it's offered, to line up with `BuyMeACoffeeButton`.
struct ViewOnGitHubButton: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Link(destination: URL(string: "https://github.com/mmmago/Soundiver")!) {
            Label {
                Text("View on GitHub")
            } icon: {
                Image("GitHubMark")
                    .resizable()
                    .frame(width: 16, height: 16)
            }
            .foregroundStyle(colorScheme == .dark ? .black : .white)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(AboutButtonStyle(color: colorScheme == .dark ? .white : .black))
    }
}
