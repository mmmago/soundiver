import Foundation

/// Reads the simple XML of iXML without a parser: the text of the first element of a name, or one of its blocks.
enum XMLTag {
    /// The text of the first `<name>`, entities decoded, on one line. "" without it.
    static func value(_ name: String, in xml: String, ignoringCase: Bool = false) -> String {
        guard let range = inner(name, in: xml, ignoringCase: ignoringCase) else { return "" }
        let entities = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")]
        return entities.reduce(String(xml[range])) { $0.replacing($1.0, with: $1.1) }.oneLine
    }

    /// What is between `<name>` and `</name>`, its tags included, to look into: "USER", "ASWG", "SPEED"…
    static func block(_ name: String, in xml: String) -> String {
        inner(name, in: xml, ignoringCase: false).map { String(xml[$0]) } ?? ""
    }

    private static func inner(_ name: String, in xml: String, ignoringCase: Bool) -> Range<String.Index>? {
        let options: String.CompareOptions = ignoringCase ? [.caseInsensitive] : []
        guard let open = xml.range(of: "<\(name)>", options: options),
              let close = xml.range(of: "</\(name)>", options: options, range: open.upperBound..<xml.endIndex) else { return nil }
        return open.upperBound..<close.lowerBound
    }
}
