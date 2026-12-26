import Foundation

/// t-SNE (van der Maaten and Hinton, 2008), exact: lays points out in two dimensions so that those that are close in
/// many dimensions stay close. For up to a few thousand points; the others are placed around them (`UniverseMap`).
enum TSNE {
    /// `distances`: `count`×`count` squared distances. `initial`: where to start, already small (PCA).
    static func embed(distances: [Float], count n: Int, initial: [SIMD2<Float>], perplexity: Float = 30, iterations: Int = 750,
                      isCancelled: () -> Bool = { false }) -> [SIMD2<Float>] {
        guard n > 2 else { return initial }
        let p = affinities(distances, count: n, perplexity: min(perplexity, Float(n - 1) / 3))
        var y = initial
        var velocity = [SIMD2<Float>](repeating: .zero, count: n)
        var gains = [SIMD2<Float>](repeating: .one, count: n)
        var gradient = [SIMD2<Float>](repeating: .zero, count: n)
        var kernel = [Float](repeating: 0, count: n * n)
        let learningRate = max(Float(n) / 12, 50)
        let chunks = min(n, ProcessInfo.processInfo.activeProcessorCount * 4)

        for iteration in 0..<iterations {
            if iteration % 50 == 0, isCancelled() { break }
            let exaggeration: Float = iteration < 250 ? 12 : 1
            let momentum: Float = iteration < 250 ? 0.5 : 0.8

            // Student-t kernel between every pair, and its sum.
            var partialSums = [Float](repeating: 0, count: chunks)
            y.withUnsafeBufferPointer { yBuffer in
                kernel.withUnsafeMutableBufferPointer { kernelBuffer in
                    partialSums.withUnsafeMutableBufferPointer { sumsBuffer in
                        nonisolated(unsafe) let ys = yBuffer.baseAddress!
                        nonisolated(unsafe) let q = kernelBuffer.baseAddress!
                        nonisolated(unsafe) let sums = sumsBuffer.baseAddress!
                        DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                            var sum: Float = 0
                            for i in stride(from: chunk, to: n, by: chunks) {
                                let yi = ys[i]
                                let row = q + i * n
                                for j in 0..<n {
                                    let d = yi - ys[j]
                                    let value = j == i ? 0 : 1 / (1 + d.x * d.x + d.y * d.y)
                                    row[j] = value
                                    sum += value
                                }
                            }
                            sums[chunk] = sum
                        }
                    }
                }
            }
            let z = max(partialSums.reduce(0, +), 1e-12)

            // Attraction by the affinities, repulsion by the kernel.
            y.withUnsafeBufferPointer { yBuffer in
                kernel.withUnsafeBufferPointer { kernelBuffer in
                    p.withUnsafeBufferPointer { pBuffer in
                        gradient.withUnsafeMutableBufferPointer { gradientBuffer in
                            nonisolated(unsafe) let ys = yBuffer.baseAddress!
                            nonisolated(unsafe) let q = kernelBuffer.baseAddress!
                            nonisolated(unsafe) let ps = pBuffer.baseAddress!
                            nonisolated(unsafe) let g = gradientBuffer.baseAddress!
                            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                                for i in stride(from: chunk, to: n, by: chunks) {
                                    let yi = ys[i]
                                    var sum = SIMD2<Float>.zero
                                    let qRow = q + i * n, pRow = ps + i * n
                                    for j in 0..<n {
                                        let k = qRow[j]
                                        sum += (exaggeration * pRow[j] - k / z) * k * (yi - ys[j])
                                    }
                                    g[i] = 4 * sum
                                }
                            }
                        }
                    }
                }
            }

            var mean = SIMD2<Float>.zero
            for i in 0..<n {
                for axis in 0..<2 {
                    let sameDirection = (gradient[i][axis] > 0) == (velocity[i][axis] > 0)
                    gains[i][axis] = max(0.01, sameDirection ? gains[i][axis] * 0.8 : gains[i][axis] + 0.2)
                }
                velocity[i] = momentum * velocity[i] - learningRate * gains[i] * gradient[i]
                y[i] += velocity[i]
                mean += y[i]
            }
            mean /= Float(n)
            for i in 0..<n { y[i] -= mean }
        }
        return y
    }

    /// Symmetric affinities: each point's neighbors by a Gaussian whose width gives the wanted perplexity.
    static func affinities(_ distances: [Float], count n: Int, perplexity: Float) -> [Float] {
        var conditional = [Float](repeating: 0, count: n * n)
        let target = log(max(perplexity, 2))
        distances.withUnsafeBufferPointer { dBuffer in
            conditional.withUnsafeMutableBufferPointer { pBuffer in
                nonisolated(unsafe) let d = dBuffer.baseAddress!
                nonisolated(unsafe) let p = pBuffer.baseAddress!
                DispatchQueue.concurrentPerform(iterations: n) { i in
                    let row = d + i * n, out = p + i * n
                    // Distances relative to the nearest one, so that exp doesn't underflow.
                    var nearest = Float.greatestFiniteMagnitude
                    for j in 0..<n where j != i { nearest = min(nearest, row[j]) }
                    var beta: Float = 1, low: Float = 0, high = Float.greatestFiniteMagnitude
                    var mean: Float = 0
                    for j in 0..<n where j != i { mean += row[j] - nearest }
                    beta = mean > 0 ? Float(n) / mean : 1
                    for _ in 0..<64 {
                        var sum: Float = 0, weighted: Float = 0
                        for j in 0..<n where j != i {
                            let shifted = row[j] - nearest
                            let value = exp(-shifted * beta)
                            out[j] = value
                            sum += value
                            weighted += shifted * value
                        }
                        sum = max(sum, 1e-20)
                        let entropy = log(sum) + beta * weighted / sum
                        let difference = entropy - target
                        if abs(difference) < 1e-4 { break }
                        if difference > 0 {
                            low = beta
                            beta = high == .greatestFiniteMagnitude ? beta * 2 : (beta + high) / 2
                        } else {
                            high = beta
                            beta = (beta + low) / 2
                        }
                    }
                    var sum: Float = 0
                    for j in 0..<n where j != i { sum += out[j] }
                    sum = max(sum, 1e-20)
                    for j in 0..<n { out[j] = j == i ? 0 : out[j] / sum }
                }
            }
        }
        var joint = [Float](repeating: 0, count: n * n)
        let scale = 1 / (2 * Float(n))
        for i in 0..<n {
            for j in 0..<n where j != i {
                joint[i * n + j] = max((conditional[i * n + j] + conditional[j * n + i]) * scale, 1e-12)
            }
        }
        return joint
    }
}
