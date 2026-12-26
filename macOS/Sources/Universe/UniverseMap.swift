import Accelerate
import Foundation
import simd

/// Where each sound of a database is in the universe, and what it sounds like.
/// Made by `UniverseMap.build`: a sample of the sounds (the landmarks) is laid out by t-SNE, then every other sound is put
/// among the landmarks it sounds most like. Sounds listened to later are placed the same way, without moving the others.
struct UniverseMap: Sendable {
    static let landmarkCount = 2000
    /// The squared distance between two sounds of the same category is multiplied by this: they gather a little more,
    /// so that the colors make regions, while the sound still decides where each one goes.
    static let categoryPull: Float = 0.6

    private(set) var ids: [Int64] = []
    private(set) var categories: [Int64?] = []
    /// Around (0, 0), most of them within 1.
    private(set) var positions: [SIMD2<Float>] = []
    /// Scaled and weighted features, `SoundFeatures.count` per sound.
    private(set) var vectors: [Float] = []
    private(set) var index: [Int64: Int] = [:]
    /// Different for each map, and each time sounds are added or their categories change.
    private(set) var version = Int.random(in: 0...Int.max)

    private let scaling: FeatureScaling
    private let landmarkPositions: [SIMD2<Float>]
    private let landmarkCategories: [Int64?]
    /// Transposed: `SoundFeatures.count` rows of `landmarkPositions.count`.
    private let landmarkColumns: [Float]
    private let landmarkNorms: [Float]
    /// The usual distance from a landmark to the nearest other one: in the features, and in the universe.
    private let featureSpacing: Float
    private let spacing: Float

    var count: Int { ids.count }

    // MARK: Building

    static func build(_ set: FeatureSet, isCancelled: () -> Bool = { false }) -> UniverseMap {
        let dimension = SoundFeatures.count
        let scaling = FeatureScaling(set)
        let vectors = scaling.scaled(set.values)

        // Always the same sample for the same sounds, whatever order they were listened to in.
        let chosen = set.ids.indices.sorted { hash(set.ids[$0]) < hash(set.ids[$1]) }.prefix(landmarkCount).sorted()
        let m = chosen.count
        var landmarks = [Float](repeating: 0, count: m * dimension)
        for (row, source) in chosen.enumerated() {
            for column in 0..<dimension { landmarks[row * dimension + column] = vectors[source * dimension + column] }
        }
        let landmarkCategories = chosen.map { set.categories[$0] }
        let norms = rowNorms(landmarks, rows: m)

        // Squared distances between landmarks: |a|² + |b|² − 2 a·b.
        var gram = [Float](repeating: 0, count: m * m)
        let columns = transpose(landmarks, rows: m, columns: dimension)
        vDSP_mmul(landmarks, 1, columns, 1, &gram, 1, vDSP_Length(m), vDSP_Length(m), vDSP_Length(dimension))
        var distances = gram
        var nearestFeature = [Float](repeating: .greatestFiniteMagnitude, count: m)
        for i in 0..<m {
            for j in 0..<m {
                var d = i == j ? 0 : max(0, norms[i] + norms[j] - 2 * gram[i * m + j])
                if i != j { nearestFeature[i] = min(nearestFeature[i], d) }
                if i != j, let a = landmarkCategories[i], a == landmarkCategories[j] { d *= categoryPull }
                distances[i * m + j] = d
            }
        }

        var y = principalPlane(landmarks, rows: m)
        y = TSNE.embed(distances: distances, count: m, initial: y, isCancelled: isCancelled)
        normalize(&y)

        let featureSpacing = median(nearestFeature.map { $0 == .greatestFiniteMagnitude ? 1 : $0.squareRoot() })
        let spacing = median(y.indices.map { i in
            y.indices.lazy.filter { $0 != i }.map { simd_distance_squared(y[i], y[$0]) }.min()?.squareRoot() ?? 0.05
        })

        var map = UniverseMap(scaling: scaling, landmarkPositions: y, landmarkCategories: landmarkCategories, landmarkColumns: columns,
                              landmarkNorms: norms, featureSpacing: max(featureSpacing, 1e-3), spacing: max(spacing, 0.002))
        map.ids = set.ids
        map.categories = set.categories
        map.vectors = vectors
        map.positions = map.place(vectors, ids: set.ids, categories: set.categories)
        for (row, source) in chosen.enumerated() { map.positions[source] = y[row] }
        map.index = Dictionary(set.ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return map
    }

    private init(scaling: FeatureScaling, landmarkPositions: [SIMD2<Float>], landmarkCategories: [Int64?], landmarkColumns: [Float],
                 landmarkNorms: [Float], featureSpacing: Float, spacing: Float) {
        self.scaling = scaling
        self.landmarkPositions = landmarkPositions
        self.landmarkCategories = landmarkCategories
        self.landmarkColumns = landmarkColumns
        self.landmarkNorms = landmarkNorms
        self.featureSpacing = featureSpacing
        self.spacing = spacing
    }

    // MARK: Changes

    /// Sounds listened to since the universe was made, placed without moving the others. A sound already there moves.
    func adding(_ set: FeatureSet) -> UniverseMap {
        guard !set.isEmpty else { return self }
        let dimension = SoundFeatures.count
        let vectors = scaling.scaled(set.values)
        let placed = place(vectors, ids: set.ids, categories: set.categories)
        var map = self
        for row in 0..<set.count {
            let id = set.ids[row]
            let slice = vectors[row * dimension..<(row + 1) * dimension]
            if let existing = map.index[id] {
                map.positions[existing] = placed[row]
                map.categories[existing] = set.categories[row]
                map.vectors.replaceSubrange(existing * dimension..<(existing + 1) * dimension, with: slice)
            } else {
                map.index[id] = map.ids.count
                map.ids.append(id)
                map.categories.append(set.categories[row])
                map.positions.append(placed[row])
                map.vectors += slice
            }
        }
        map.version = Int.random(in: 0...Int.max)
        return map
    }

    /// The colors follow the categories; the places stay.
    func recategorized(_ categoryOf: [Int64: Int64]) -> UniverseMap {
        var map = self
        map.categories = ids.map { categoryOf[$0] }
        guard map.categories != categories else { return self }
        map.version = Int.random(in: 0...Int.max)
        return map
    }

    // MARK: Similar sounds

    /// The sounds that sound most like this one, closest first, with how close they are (0 to 1).
    func nearest(to id: Int64, count wanted: Int) -> [(id: Int64, closeness: Float)] {
        guard let row = index[id] else { return [] }
        let dimension = SoundFeatures.count
        var best: [(index: Int, distance: Float)] = []
        vectors.withUnsafeBufferPointer { values in
            let target = values.baseAddress! + row * dimension
            var worst = Float.greatestFiniteMagnitude
            for other in 0..<count where other != row {
                var distance: Float = 0
                vDSP_distancesq(target, 1, values.baseAddress! + other * dimension, 1, &distance, vDSP_Length(dimension))
                guard best.count < wanted || distance < worst else { continue }
                let at = best.firstIndex { $0.distance > distance } ?? best.count
                best.insert((other, distance), at: at)
                if best.count > wanted { best.removeLast() }
                worst = best.count == wanted ? best[best.count - 1].distance : .greatestFiniteMagnitude
            }
        }
        // The usual distance between neighbors is about 70 %.
        return best.map { (ids[$0.index], exp(-$0.distance.squareRoot() / (featureSpacing * 2.8))) }
    }

    // MARK: Placing

    /// Each sound goes among the landmarks it sounds most like, a little apart so that sounds don't pile up.
    private func place(_ vectors: [Float], ids: [Int64], categories: [Int64?]) -> [SIMD2<Float>] {
        let dimension = SoundFeatures.count
        let rows = ids.count
        let m = landmarkPositions.count
        guard rows > 0, m > 0 else { return [SIMD2<Float>](repeating: .zero, count: rows) }
        var result = [SIMD2<Float>](repeating: .zero, count: rows)
        let chunk = 256
        let chunks = (rows + chunk - 1) / chunk
        let norms = Self.rowNorms(vectors, rows: rows)
        let neighborCount = min(6, m)
        result.withUnsafeMutableBufferPointer { output in
            nonisolated(unsafe) let out = output.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { part in
                let first = part * chunk
                let count = min(chunk, rows - first)
                var gram = [Float](repeating: 0, count: count * m)
                vectors.withUnsafeBufferPointer { values in
                    vDSP_mmul(values.baseAddress! + first * dimension, 1, landmarkColumns, 1, &gram, 1,
                              vDSP_Length(count), vDSP_Length(m), vDSP_Length(dimension))
                }
                var nearest = [(landmark: Int, distance: Float)]()
                nearest.reserveCapacity(neighborCount + 1)
                for row in 0..<count {
                    let source = first + row
                    nearest.removeAll(keepingCapacity: true)
                    var worst = Float.greatestFiniteMagnitude
                    for landmark in 0..<m {
                        var d = max(0, norms[source] + landmarkNorms[landmark] - 2 * gram[row * m + landmark])
                        if let a = categories[source], a == landmarkCategories[landmark] { d *= Self.categoryPull }
                        guard nearest.count < neighborCount || d < worst else { continue }
                        let at = nearest.firstIndex { $0.distance > d } ?? nearest.count
                        nearest.insert((landmark, d), at: at)
                        if nearest.count > neighborCount { nearest.removeLast() }
                        worst = nearest.count == neighborCount ? nearest[neighborCount - 1].distance : .greatestFiniteMagnitude
                    }
                    // The nearest counts most; the next ones as much as they are nearly as close.
                    let closest = nearest[0].distance
                    let width = max(closest, featureSpacing * featureSpacing * 0.25)
                    var position = SIMD2<Float>.zero, total: Float = 0
                    for neighbor in nearest {
                        let weight = exp(-(neighbor.distance - closest) / width)
                        position += weight * landmarkPositions[neighbor.landmark]
                        total += weight
                    }
                    position /= total
                    // Farther from every landmark: more scattered.
                    var random = SeededRandom(seed: UInt64(bitPattern: ids[source]) &* 0x2545_F491_4F6C_DD1D)
                    let scatter = spacing * 0.6 * min(max(closest.squareRoot() / featureSpacing, 0.5), 2)
                    out[source] = position + SIMD2(random.gaussian(), random.gaussian()) * scatter
                }
            }
        }
        return result
    }

    // MARK: Helpers

    private static func hash(_ id: Int64) -> UInt64 {
        var random = SeededRandom(seed: UInt64(bitPattern: id))
        return random.next()
    }

    private static func rowNorms(_ values: [Float], rows: Int) -> [Float] {
        let dimension = SoundFeatures.count
        return values.withUnsafeBufferPointer { buffer in
            (0..<rows).map { row in
                var norm: Float = 0
                vDSP_svesq(buffer.baseAddress! + row * dimension, 1, &norm, vDSP_Length(dimension))
                return norm
            }
        }
    }

    private static func transpose(_ values: [Float], rows: Int, columns: Int) -> [Float] {
        var result = [Float](repeating: 0, count: values.count)
        vDSP_mtrans(values, 1, &result, 1, vDSP_Length(columns), vDSP_Length(rows))
        return result
    }

    /// The plane the landmarks are most spread over (PCA), very small: where t-SNE starts.
    private static func principalPlane(_ values: [Float], rows: Int) -> [SIMD2<Float>] {
        let dimension = SoundFeatures.count
        var covariance = [Float](repeating: 0, count: dimension * dimension)
        let columns = transpose(values, rows: rows, columns: dimension)
        vDSP_mmul(columns, 1, values, 1, &covariance, 1, vDSP_Length(dimension), vDSP_Length(dimension), vDSP_Length(rows))
        func dominant(_ matrix: [Float]) -> [Float] {
            var vector = (0..<dimension).map { Float(1 + $0 % 3) }
            for _ in 0..<200 {
                var next = [Float](repeating: 0, count: dimension)
                vDSP_mmul(matrix, 1, vector, 1, &next, 1, vDSP_Length(dimension), 1, vDSP_Length(dimension))
                let norm = next.reduce(0) { $0 + $1 * $1 }.squareRoot()
                guard norm > 1e-12 else { break }
                vector = next.map { $0 / norm }
            }
            return vector
        }
        let first = dominant(covariance)
        var deflated = covariance
        var eigenvalue: Float = 0
        for i in 0..<dimension { for j in 0..<dimension { eigenvalue += first[i] * covariance[i * dimension + j] * first[j] } }
        for i in 0..<dimension { for j in 0..<dimension { deflated[i * dimension + j] -= eigenvalue * first[i] * first[j] } }
        let second = dominant(deflated)
        var plane = (0..<rows).map { row -> SIMD2<Float> in
            var x: Float = 0, y: Float = 0
            for column in 0..<dimension {
                x += values[row * dimension + column] * first[column]
                y += values[row * dimension + column] * second[column]
            }
            return SIMD2(x, y)
        }
        let deviation = (plane.reduce(0) { $0 + $1.x * $1.x } / Float(max(1, rows))).squareRoot()
        if deviation > 0 { plane = plane.map { $0 / deviation * 1e-4 } }
        return plane
    }

    /// Centered, with 98 % of the points within 1.
    private static func normalize(_ points: inout [SIMD2<Float>]) {
        guard !points.isEmpty else { return }
        let center = points.reduce(.zero, +) / Float(points.count)
        let radii = points.map { simd_length($0 - center) }.sorted()
        let radius = max(radii[min(radii.count - 1, Int(Float(radii.count) * 0.98))], 1e-6)
        points = points.map { ($0 - center) / radius }
    }

    private static func median(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }
}
