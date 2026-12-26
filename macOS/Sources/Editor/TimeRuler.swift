import AppKit

/// The times over a waveform, at the top of its (flipped) view.
enum TimeRuler {
    static func draw(origin: Double, framesPerPoint: Double, sampleRate: Double, width: CGFloat, height: CGFloat) {
        let secondsPerPoint = framesPerPoint / sampleRate
        let steps: [Double] = [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200]
        let step = steps.first { $0 / secondsPerPoint >= 80 } ?? 14400
        let decimals = step >= 1 ? 0 : step >= 0.1 ? 1 : step >= 0.01 ? 2 : 3
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        let first = Int(origin / sampleRate / step)
        for index in first...max(first, Int((origin + framesPerPoint * width) / sampleRate / step)) {
            let x = CGFloat((Double(index) * step * sampleRate - origin) / framesPerPoint)
            NSColor.tertiaryLabelColor.setFill()
            CGRect(x: x, y: 0, width: 1, height: height).fill(using: .sourceOver)
            for minor in 1..<5 { CGRect(x: x + CGFloat(Double(minor) / 5 * step / secondsPerPoint), y: height - 4, width: 1, height: 4).fill(using: .sourceOver) }
            (TimeText.string(Double(index) * step, decimals: decimals) as NSString).draw(at: CGPoint(x: x + 4, y: 2), withAttributes: attributes)
        }
    }
}
