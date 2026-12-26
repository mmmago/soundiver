import AppKit
import SwiftUI

/// A preview of the last minute of the sampler: one small waveform, as a 16-bit machine would show it, with fine pixels and shaded grays. It goes by from the right to the left.
struct SamplerRecorderPicture: NSViewRepresentable {
    let recorder: SamplerRecorder
    let isLit: Bool

    /// Each pixel is a point. As high as the buttons beside it.
    static let size = CGSize(width: SamplerRecorderNSView.width, height: SamplerRecorderNSView.height)

    func makeNSView(context: Context) -> SamplerRecorderNSView { SamplerRecorderNSView(recorder: recorder) }
    func updateNSView(_ view: SamplerRecorderNSView, context: Context) { view.isLit = isLit }
}

final class SamplerRecorderNSView: NSView {
    static let width = SamplerRecorder.columns, height = 20
    /// The most pixels over the middle, and under it: all of the inside of the frame.
    private static let reach = height / 2 - 1

    private let recorder: SamplerRecorder
    private var peaks: [Float?] = []
    private var link: CADisplayLink?
    /// The mouse is over it.
    var isLit = false { didSet { if isLit != oldValue { needsDisplay = true } } }

    init(recorder: SamplerRecorder) {
        self.recorder = recorder
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The button around it takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        advance()
        link = displayLink(target: self, selector: #selector(advance))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
        link?.add(to: .main, forMode: .common)
    }

    @objc private func advance() {
        let new = recorder.shownPeaks
        guard new != peaks else { return }
        peaks = new
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let data = CFDataCreate(nil, Self.pixels(peaks, isLit: isLit), Self.width * Self.height), let provider = CGDataProvider(data: data),
              let image = CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: Self.width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        context.interpolationQuality = .none
        context.draw(image, in: bounds)
    }

    /// The grays of the picture, line by line from the top. Of the 32 that 16-bit colors have.
    static func pixels(_ peaks: [Float?], isLit: Bool) -> [UInt8] {
        var pixels = [UInt8](repeating: 16, count: width * height)
        func set(_ x: Int, _ y: Int, _ gray: Double) { pixels[y * width + x] = UInt8(gray.clamped(0, 255)) & 0xF8 }
        for x in 0..<width { for y in [0, height - 1] { set(x, y, isLit ? 136 : 56) } }
        for y in 0..<height { for x in [0, width - 1] { set(x, y, isLit ? 136 : 56) } }
        for (x, peak) in peaks.suffix(width).enumerated() where (1..<width - 1).contains(x) {
            guard let peak else {
                set(x, height / 2, 40)
                continue
            }
            // The quiet sounds are seen too.
            let level = Double(max(0, peak).squareRoot()).clamped(0, 1), far = level * Double(reach)
            for step in 0..<reach {
                // The last pixel is as strong as what is left for it. A silence is a thin line.
                let share = (far - Double(step)).clamped(step == 0 ? 0.3 : 0, 1)
                guard share > 0 else { break }
                // Lit from above: brighter in the middle and when it's loud, darker toward the ends and underneath.
                let gray = 160 + 95 * level - 110 * Double(step) / Double(reach)
                set(x, height / 2 - 1 - step, 16 + (gray - 16) * share)
                if step > 0 || far >= 1 { set(x, height / 2 + step, 16 + (gray * 0.72 - 16) * share) }
            }
        }
        return pixels
    }
}
