import SwiftUI

/// Top left of the universe: the color of each category. A click lights that category only; another click, all of them.
struct UniverseLegend: View {
    let universe: UniverseModel
    let categories: [SoundCategory]
    @State private var isExpanded = true
    private static let rowHeight: CGFloat = 21

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .font(.caption2.weight(.bold))
                    Text("Categories")
                        .font(.callout.weight(.semibold))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            if isExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(universe.legend) { entry in
                            row(entry)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 6)
                }
                // As tall as its rows, up to 15 of them; the others scroll.
                .frame(height: CGFloat(min(universe.legend.count, 15)) * Self.rowHeight + 6)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(width: 200, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private func row(_ entry: CategoryCount) -> some View {
        let isLit = universe.highlightedCategory.map { $0 == entry.categoryID } ?? true
        let isOnly = universe.highlightedCategory.map { $0 == entry.categoryID } ?? false
        return Button {
            universe.highlightedCategory = isOnly ? nil : .some(entry.categoryID)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(CategoryPalette.color(for: entry.categoryID).color)
                    .frame(width: 9, height: 9)
                Text(name(of: entry.categoryID))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(entry.count, format: .number)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.caption)
            .padding(.horizontal, 6)
            .frame(height: Self.rowHeight - 1)
            .background(isOnly ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
            .opacity(isLit ? 1 : 0.45)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isOnly ? "Show every category" : "Show only this category")
    }

    private func name(of id: Int64?) -> String {
        guard let id else { return "Uncategorized" }
        return categories.first { $0.id == id }?.name ?? "Category"
    }
}
