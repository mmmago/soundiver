import AppKit

/// How the groups of a panel to choose from are laid out: in columns, from top to bottom then to the right, as many as it takes to show them all at once.
struct SamplerPickLayout: Equatable {
    /// A group, or what is left of it at the top of the next column.
    struct Part: Hashable {
        let group: Int
        /// Those of its lines that are there.
        let lines: Range<Int>
    }

    /// What a group takes: how many lines without its title, and how wide.
    struct Size: Equatable {
        var lines: Int
        var width: CGFloat
    }

    private(set) var columns: [[Part]] = []
    /// Of each column: that of its widest group.
    private(set) var widths: [CGFloat] = []
    /// How many lines each column has room for, the titles being one each and the space over them another.
    private(set) var height = 0

    static let lineHeight: CGFloat = 15
    static let spacing: CGFloat = 8
    static var font: NSFont { .systemFont(ofSize: 11) }
    static var titleFont: NSFont { .systemFont(ofSize: 10, weight: .semibold) }
    /// Lower than that, it would only be a long strip.
    private static let lowest = 24

    var size: CGSize { CGSize(width: widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * Self.spacing, height: CGFloat(height) * Self.lineHeight) }

    /// The lowest that fits in `room` and isn't too wide for its height, or else, as high as there is room for.
    init(_ groups: [Size], in room: CGSize) {
        let highest = max(Self.lowest, Int(room.height / Self.lineHeight))
        for height in Self.lowest...highest {
            self.height = height
            columns = Self.columns(groups.map(\.lines), height: height)
            widths = columns.map { $0.reduce(0) { max($0, groups[$1.group].width) } }
            if size.width <= min(room.width, size.height * 1.7) { return }
        }
    }

    private static func columns(_ groups: [Int], height: Int) -> [[Part]] {
        var columns: [[Part]] = [[]], used = 0
        for (group, count) in groups.enumerated() where count > 0 {
            var next = 0
            while next < count {
                // The title, and the space over it but at the top.
                let header = used == 0 ? 1 : 2, left = height - used - header
                // One is only cut when it's too long for a column, and never for a line or two.
                let isWhole = count - next <= left, isTooLong = count + 1 > height
                guard isWhole || isTooLong && left >= 3 else {
                    columns.append([])
                    used = 0
                    continue
                }
                let end = min(count, next + left)
                columns[columns.count - 1].append(Part(group: group, lines: next..<end))
                used += header + end - next
                next = end
            }
        }
        return columns
    }
}
