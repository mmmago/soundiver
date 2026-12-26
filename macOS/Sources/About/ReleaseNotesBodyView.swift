import SwiftUI

/// A release's Markdown notes as native text (see `ReleaseNoteBlock`).
struct ReleaseNotesBodyView: View {
    private let blocks: [ReleaseNoteBlock]

    init(markdown: String) {
        blocks = ReleaseNoteBlock.parse(markdown)
    }

    var body: some View {
        if blocks.isEmpty {
            Text("No release notes.").foregroundStyle(.tertiary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(blocks) { block in
                    switch block.kind {
                    case .heading:
                        Text(block.text).font(.headline).padding(.top, 4)
                    case .bullet(let level):
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\u{2022}").foregroundStyle(.tertiary)
                            Text(block.text)
                        }
                        .padding(.leading, CGFloat(level) * 16)
                    case .paragraph:
                        Text(block.text)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}

/// One line of a release's Markdown notes: a heading, a (nested) bullet or a paragraph, with its inline styling (bold,
/// italic, code, links) kept in `text`.
struct ReleaseNoteBlock: Identifiable {
    enum Kind: Equatable {
        case heading
        case bullet(level: Int)
        case paragraph
    }

    let id: Int
    let kind: Kind
    let text: AttributedString

    static func parse(_ markdown: String) -> [ReleaseNoteBlock] {
        var blocks: [ReleaseNoteBlock] = []
        for line in markdown.split(whereSeparator: \.isNewline) {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            var content = line.trimmingCharacters(in: .whitespaces)
            // Blank lines and horizontal rules only separate blocks.
            guard !content.isEmpty, !content.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) else { continue }

            let kind: Kind
            if content.hasPrefix("#") {
                kind = .heading
                content = String(content.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            } else if let marker = ["- ", "* ", "+ ", "• "].first(where: content.hasPrefix) {
                kind = .bullet(level: indent / 2)
                content = String(content.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            } else {
                kind = .paragraph
            }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let text = (try? AttributedString(markdown: content, options: options)) ?? AttributedString(content)
            blocks.append(ReleaseNoteBlock(id: blocks.count, kind: kind, text: text))
        }
        return blocks
    }
}
