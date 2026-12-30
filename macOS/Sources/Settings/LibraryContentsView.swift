import SwiftUI

/// What is in the library and the room it takes, as a disk's storage is shown: a bar, then what its colors are.
struct LibraryContentsView: View {
    /// nil until it's read.
    let contents: LibraryContents?
    let fileCount: Int
    let databaseCount: Int

    private static let barHeight: CGFloat = 22, gap: CGFloat = 1, thinnest: CGFloat = 2, columns = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(fileCount.formatted()) \(fileCount == 1 ? "sound" : "sounds") in \(databaseCount.formatted()) \(databaseCount == 1 ? "database" : "databases")")
                Spacer()
                Text(contents.map { Self.text($0.total) } ?? " ")
                    .monospacedDigit()
            }
            GeometryReader { bar in
                HStack(spacing: Self.gap) {
                    ForEach(widths(in: bar.size.width), id: \.part) { part, width in
                        Rectangle()
                            .fill(part.color.color)
                            .frame(width: width)
                            .help(help(part))
                    }
                }
            }
            .frame(height: Self.barHeight)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 6))
            // Its room is always that of every part: nothing moves once it's read.
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: LibraryPart.allCases.count, by: Self.columns)), id: \.self) { start in
                    GridRow {
                        ForEach(Array(LibraryPart.allCases[start..<min(start + Self.columns, LibraryPart.allCases.count)]), id: \.self, content: legend)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func legend(_ part: LibraryPart) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(part.color.color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(part.title)
                Text(contents.map { Self.text($0.sizes[part] ?? 0) } ?? " ")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .help(part.note)
    }

    /// As large as they are, but the smallest, which would not be seen.
    private func widths(in width: CGFloat) -> [(part: LibraryPart, width: CGFloat)] {
        guard let contents, contents.total > 0 else { return [] }
        let parts = contents.parts
        let room = max(0, width - Self.gap * CGFloat(parts.count - 1) - Self.thinnest * CGFloat(parts.count))
        return parts.map { ($0.part, Self.thinnest + room * CGFloat($0.size) / CGFloat(contents.total)) }
    }

    private func help(_ part: LibraryPart) -> String { "\(part.title): \(Self.text(contents?.sizes[part] ?? 0)). \(part.note)" }

    private static func text(_ size: Int64) -> String { size.formatted(.byteCount(style: .file)) }
}
