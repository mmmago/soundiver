import Foundation

/// What Markdown says of a part of a line.
enum InlineLook: AttributedStringKey {
    struct Value: Hashable, Sendable { var isBold = false, isItalic = false, isCode = false, link: URL? }
    static let name = "SDInlineLook"
}

/// Foundation reads no Markdown on Windows: the kit's own reading, that of the texts of SwiftUI.
extension AttributedString {
    public struct MarkdownParsingOptions: Sendable {
        public enum InterpretedSyntax: Sendable { case full, inlineOnly, inlineOnlyPreservingWhitespace }
        public init(interpretedSyntax: InterpretedSyntax = .full) {}
    }
    public init(markdown: String, options: MarkdownParsingOptions = .init()) throws {
        self.init()
        for piece in LocalizedStringKey(markdown).pieces {
            var part = AttributedString(piece.text)
            let style = piece.style
            part[InlineLook.self] = .init(isBold: style.changes.weight == .bold, isItalic: style.changes.isItalic, isCode: style.changes.isMonospaced, link: style.link)
            append(part)
        }
    }
}
