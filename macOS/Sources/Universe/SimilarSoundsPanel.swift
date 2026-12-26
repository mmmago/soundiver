import SwiftUI

/// Right of the universe: the sounds that sound most like the selected one, closest first. A click selects one;
/// "<" and ">" go back to the sounds selected before, and forward again.
struct SimilarSoundsPanel: View {
    let model: AppModel
    let universe: UniverseModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Similar Sounds")
                        .font(.callout.weight(.semibold))
                    if let file = model.file {
                        Text(file.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    // The arrows stay 34 points apart; their zones go further out on each side.
                    historyButton("Previous Sound", "chevron.left", step: -1, enabled: universe.canGoBack, width: 46, alignment: .trailing)
                    historyButton("Next Sound", "chevron.right", step: 1, enabled: universe.canGoForward, width: 36, alignment: .leading)
                }
                // Easier to reach: into the header's margins, up to the panel's edge, without making it taller.
                .padding(.vertical, -9)
                .padding(.trailing, -10)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)
            Divider()
            content
        }
        .frame(width: 250)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    @ViewBuilder private var content: some View {
        if universe.similar.isEmpty {
            Text(emptyMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            // At most `UniverseModel.similarCount`: scrolls only when the universe isn't tall enough for them.
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(universe.similar) { sound in
                row(sound)
            }
        }
        .padding(4)
    }

    /// The whole zone is in the label: with the plain style, only the label can be clicked, not a frame around the button.
    private func historyButton(_ title: LocalizedStringKey, _ symbol: String, step: Int, enabled: Bool,
                               width: CGFloat, alignment: Alignment) -> some View {
        Button {
            guard let id = universe.step(step) else { return }
            model.selectFromUniverse(id)
            universe.commands.reveal(id)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 34, height: 40)
                .frame(width: width, alignment: alignment)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .disabled(!enabled)
        .accessibilityLabel(Text(title))
        .help(Text(title))
    }

    private var emptyMessage: String {
        guard let file = model.file else { return "Select a sound to see those that sound like it." }
        if universe.map == nil || universe.map?.index[file.id] == nil {
            return universe.isListening || universe.isLayingOut ? "Listening to this sound…" : "This sound isn't in this universe."
        }
        return "No other sound here yet."
    }

    private func row(_ sound: SimilarSound) -> some View {
        Button {
            model.selectFromUniverse(sound.id)
            universe.commands.reveal(sound.id)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(CategoryPalette.color(for: sound.categoryID).color)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sound.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        Capsule()
                            .fill(.tint)
                            .frame(width: 44 * CGFloat(sound.closeness), height: 3)
                            .frame(width: 44, alignment: .leading)
                            .background(.quaternary, in: .capsule)
                        Text(TimeText.string(sound.duration, decimals: sound.duration < 60 ? 2 : 0))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.caption2)
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(sound.name)
    }
}
