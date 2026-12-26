import Foundation

/// Real spherical harmonics in AmbiX: ACN order, SN3D, no Condon-Shortley phase. W Y Z X for the first order.
enum Ambisonics {
    /// The gain of each channel of `order` for a sound coming from `direction` (degrees, azimuth to the left, elevation up).
    static func encoding(_ direction: (azimuth: Double, elevation: Double), order: Int) -> [Float] {
        let azimuth = direction.azimuth * .pi / 180, elevation = direction.elevation * .pi / 180
        let legendre = associatedLegendre(sin(elevation), order: order)
        var gains = [Float](repeating: 0, count: (order + 1) * (order + 1))
        for degree in 0...order {
            for index in -degree...degree {
                let m = abs(index)
                let normalization = ((m == 0 ? 1 : 2) * factorial(degree - m) / factorial(degree + m)).squareRoot()
                let angle = index >= 0 ? cos(Double(m) * azimuth) : sin(Double(m) * azimuth)
                gains[degree * degree + degree + index] = Float(normalization * legendre[degree][m] * angle)
            }
        }
        return gains
    }

    /// A virtual microphone pointed at `direction`: 1 for a sound from there, less elsewhere. The max-rE weights keep the side lobes low,
    /// so that a sound is mostly heard on the speakers nearest to it.
    static func decoding(_ direction: (azimuth: Double, elevation: Double), order: Int) -> [Float] {
        let weights = (0...order).map { legendre(cos(137.9 / (Double(order) + 1.51) * .pi / 180), degree: $0) }
        let total = (0...order).reduce(0) { $0 + weights[$1] * Double(2 * $1 + 1) }
        return encoding(direction, order: order).enumerated().map { channel, gain in
            let degree = Int(Double(channel).squareRoot())
            return gain * Float(weights[degree] * Double(2 * degree + 1) / total)
        }
    }

    /// P(n, m)(x) for every degree up to `order`, without the Condon-Shortley phase.
    private static func associatedLegendre(_ x: Double, order: Int) -> [[Double]] {
        var values = [[Double]](repeating: [Double](repeating: 0, count: order + 1), count: order + 1)
        let root = max(0, 1 - x * x).squareRoot()
        for m in 0...order {
            // P(m, m) = (2m - 1)!! (1 - x²)^(m/2)
            var diagonal = 1.0
            for k in stride(from: 1, through: 2 * m - 1, by: 2) { diagonal *= Double(k) }
            values[m][m] = diagonal * pow(root, Double(m))
            if m + 1 <= order { values[m + 1][m] = x * Double(2 * m + 1) * values[m][m] }
            if m + 2 <= order {
                for n in (m + 2)...order {
                    values[n][m] = (Double(2 * n - 1) * x * values[n - 1][m] - Double(n + m - 1) * values[n - 2][m]) / Double(n - m)
                }
            }
        }
        return values
    }

    private static func legendre(_ x: Double, degree: Int) -> Double { associatedLegendre(x, order: degree)[degree][0] }

    private static func factorial(_ n: Int) -> Double { n < 2 ? 1 : (2...n).reduce(1.0) { $0 * Double($1) } }
}
