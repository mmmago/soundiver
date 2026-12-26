import SwiftUI

/// The symbols of a few categories, one after the other, every half second.
struct CategorySymbolCarousel: View {
    static let symbols = ["birds", "vehicles", "weather", "footsteps", "music", "doors", "trains", "animals"]
        .compactMap { key in BuiltInCategory.all.first { $0.key == key }?.symbolName }

    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Image(systemName: Self.symbols[index])
            .font(.system(size: 52))
            .foregroundStyle(.primary)
            .contentTransition(reducesMotion ? .identity : .symbolEffect(.replace, options: .speed(2)))
            // As large as the widest symbol, so that nothing moves around it.
            .frame(width: 110, height: 72)
            .accessibilityHidden(true)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    withAnimation { index = (index + 1) % Self.symbols.count }
                }
            }
    }
}
