import Foundation

extension String {
    /// As a file can be named on this system: Windows also refuses these characters, and forgets the dots and spaces at the end.
    var asFileName: String {
        let name = String(map { "/:\\*?\"<>|".contains($0) || $0.unicodeScalars.allSatisfy { $0.value < 32 } ? "-" : $0 })
        return String(name.reversed().drop { $0 == "." || $0 == " " }.reversed())
    }
}
