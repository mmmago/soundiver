import simd

/// The universe's points sorted into square cells, to find the one under the mouse without looking at all of them.
struct PointGrid {
    private let origin: SIMD2<Float>
    private let cellSize: Float
    private let columns: Int
    private let rows: Int
    /// Where each cell's points start in `items`, plus the end.
    private let starts: [Int32]
    private let items: [Int32]

    init(_ points: [SIMD2<Float>]) {
        guard !points.isEmpty else {
            origin = .zero; cellSize = 1; columns = 1; rows = 1; starts = [0, 0]; items = []
            return
        }
        var low = points[0], high = points[0]
        for point in points {
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        let size = simd_max(high - low, SIMD2(repeating: 1e-3))
        // About 8 points per cell.
        let cell = max((size.x * size.y * 8 / Float(points.count)).squareRoot(), 1e-4)
        let columns = min(2048, Int(size.x / cell) + 1)
        let rows = min(2048, Int(size.y / cell) + 1)
        origin = low
        cellSize = cell
        self.columns = columns
        self.rows = rows
        var counts = [Int32](repeating: 0, count: columns * rows + 1)
        let cells = points.map { point -> Int in
            let column = min(columns - 1, max(0, Int((point.x - low.x) / cell)))
            let row = min(rows - 1, max(0, Int((point.y - low.y) / cell)))
            return row * columns + column
        }
        for cell in cells { counts[cell + 1] += 1 }
        for index in 1..<counts.count { counts[index] += counts[index - 1] }
        var next = counts
        var items = [Int32](repeating: 0, count: points.count)
        for (index, cell) in cells.enumerated() {
            items[Int(next[cell])] = Int32(index)
            next[cell] += 1
        }
        starts = counts
        self.items = items
    }

    /// The nearest point within `radius` that `accepts`, if any.
    func nearest(to target: SIMD2<Float>, within radius: Float, in points: [SIMD2<Float>], accepting accepts: (Int) -> Bool = { _ in true }) -> Int? {
        let firstColumn = max(0, Int((target.x - radius - origin.x) / cellSize))
        let lastColumn = min(columns - 1, Int((target.x + radius - origin.x) / cellSize))
        let firstRow = max(0, Int((target.y - radius - origin.y) / cellSize))
        let lastRow = min(rows - 1, Int((target.y + radius - origin.y) / cellSize))
        guard firstColumn <= lastColumn, firstRow <= lastRow else { return nil }
        var best: Int?
        var bestDistance = radius * radius
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                let cell = row * columns + column
                for item in Int(starts[cell])..<Int(starts[cell + 1]) {
                    let index = Int(items[item])
                    let distance = simd_distance_squared(points[index], target)
                    if distance <= bestDistance, accepts(index) {
                        best = index
                        bestDistance = distance
                    }
                }
            }
        }
        return best
    }
}
