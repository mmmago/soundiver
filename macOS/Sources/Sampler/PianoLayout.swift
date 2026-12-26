import Foundation

/// Where the keys of the small piano are, in a view whose top is at 0: two octaves, from a C to a C.
struct PianoLayout {
    /// All the octaves it can be moved to: from C0 to C7.
    static let notes = 24...108
    static let span = 24
    private static let blackSteps: Set<Int> = [1, 3, 6, 8, 10]

    let size: CGSize
    /// The C it starts from.
    let first: Int

    var shownNotes: ClosedRange<Int> { first...first + Self.span }

    static func isBlack(_ note: Int) -> Bool { blackSteps.contains(note % 12) }

    /// "C3" is 60.
    static func name(of note: Int) -> String {
        ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][note % 12] + String(note / 12 - 2)
    }

    var whiteWidth: CGFloat { size.width / CGFloat(shownNotes.count { !Self.isBlack($0) }) }

    func rect(of note: Int) -> CGRect {
        // How many white keys are before it.
        let before = CGFloat((first..<max(first, note)).count { !Self.isBlack($0) })
        guard Self.isBlack(note) else { return CGRect(x: before * whiteWidth, y: 0, width: whiteWidth, height: size.height) }
        let width = whiteWidth * 0.7
        return CGRect(x: before * whiteWidth - width / 2, y: 0, width: width, height: size.height * 0.62)
    }

    /// The black keys are over the white ones.
    func note(at point: CGPoint) -> Int? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        return shownNotes.first { Self.isBlack($0) && rect(of: $0).contains(point) } ?? shownNotes.first { !Self.isBlack($0) && rect(of: $0).contains(point) }
    }
}
