import AppKit

/// The spectrogram behind the waveform of `WaveformNSView`: the whole sound (`overview`), and once zoomed in closer than its columns,
/// the part in view (`detail`), read only while it's shown. Both are drawn in the tint's colors, the loudest of the whole sound being the top.
@MainActor final class SpectrogramImages {
    /// Something new to draw. `arrived` when it's the first of a sound, which fades in.
    var changed: (_ arrived: Bool) -> Void = { _ in }

    private var url: URL?
    private var conversion = ChannelConversion()
    private var overview: Spectrogram?
    private var detail: Spectrogram?
    private var overviewTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    /// What the detail being read will cover, and how closely.
    private var pendingDetail: (range: Range<Int>, framesPerColumn: Double)?
    private var palette = SpectrogramPalette(tint: .defaultSpectrogram)
    private var overviewImages: [CGImage]?
    private var detailImages: [CGImage]?

    /// As wide as the waveform on a large screen.
    private static let overviewColumns = 2400
    private static let detailColumns = 4096

    var hasOverview: Bool { overview != nil }

    /// Another sound, or other channels, are read again when they're shown.
    func show(url: URL?, conversion: ChannelConversion) {
        guard url != self.url || conversion != self.conversion else { return }
        self.url = url
        self.conversion = conversion
        overviewTask?.cancel()
        overviewTask = nil
        detailTask?.cancel()
        detailTask = nil
        pendingDetail = nil
        overview = nil
        detail = nil
        overviewImages = nil
        detailImages = nil
    }

    func setTint(_ tint: RGBColor) {
        guard tint != palette.tint else { return }
        palette = SpectrogramPalette(tint: tint)
        overviewImages = nil
        detailImages = nil
    }

    /// Reads what is missing to show `visible`, `framesPerPixel` apart.
    func load(visible: Range<Int>, framesPerPixel: Double, frames: Int) {
        guard let url, frames > 0 else { return }
        guard let overview else {
            guard overviewTask == nil else { return }
            let columns = max(1, min(Self.overviewColumns, frames / 64))
            overviewTask = Task { [conversion] in
                guard let loaded = try? await Spectrogram.load(url, 0..<frames, columns: columns, converting: conversion), !Task.isCancelled else { return }
                self.overview = loaded
                self.overviewTask = nil
                self.changed(true)
            }
            return
        }
        // The whole sound is close enough.
        guard overview.framesPerColumn > framesPerPixel * 1.5 else {
            detailTask?.cancel()
            detailTask = nil
            pendingDetail = nil
            return
        }
        if let detail, Self.fits(detail.range, detail.framesPerColumn, visible: visible, framesPerPixel: framesPerPixel) { return }
        if let pendingDetail, Self.fits(pendingDetail.range, pendingDetail.framesPerColumn, visible: visible, framesPerPixel: framesPerPixel) { return }
        // Half as much again on each side, for scrolling.
        let wanted = max(0, visible.lowerBound - visible.count / 2)..<min(frames, visible.upperBound + visible.count / 2)
        let columns = max(1, min(Self.detailColumns, wanted.count, Int(Double(wanted.count) / max(framesPerPixel, 0.01))))
        pendingDetail = (wanted, Double(wanted.count) / Double(columns))
        detailTask?.cancel()
        detailTask = Task { [conversion] in
            // While zooming, only where it stops.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled,
                  let loaded = try? await Spectrogram.load(url, wanted, columns: columns, converting: conversion), !Task.isCancelled else { return }
            self.detail = loaded
            self.detailImages = nil
            self.pendingDetail = nil
            self.detailTask = nil
            self.changed(false)
        }
    }

    private static func fits(_ range: Range<Int>, _ framesPerColumn: Double, visible: Range<Int>, framesPerPixel: Double) -> Bool {
        range.lowerBound <= visible.lowerBound && range.upperBound >= visible.upperBound
            && framesPerColumn <= framesPerPixel * 2 && framesPerColumn * 4 >= framesPerPixel
    }

    /// Draws a channel in its lane, `alpha` opaque. `x` is where a frame is in the view.
    func draw(channel: Int, in lane: CGRect, visible: Range<Int>, framesPerPixel: Double, alpha: CGFloat, x: (Double) -> CGFloat, _ context: CGContext) {
        guard let overview, alpha > 0 else { return }
        let source: Spectrogram, images: [CGImage]
        if let detail, detail.range.lowerBound <= visible.lowerBound, detail.range.upperBound >= visible.upperBound,
           overview.framesPerColumn > framesPerPixel * 1.5 {
            source = detail
            images = detailImages ?? makeImages(of: detail, ceiling: overview.peak)
            detailImages = images
        } else {
            source = overview
            images = overviewImages ?? makeImages(of: overview, ceiling: overview.peak)
            overviewImages = images
        }
        guard images.indices.contains(channel) else { return }
        // Only the columns in view, and one more on each side to go on smoothly.
        let perColumn = source.framesPerColumn
        let first = max(0, Int((Double(visible.lowerBound - source.range.lowerBound) / perColumn).rounded(.down)) - 1)
        let last = min(source.columns, Int((Double(visible.upperBound - source.range.lowerBound) / perColumn).rounded(.up)) + 1)
        guard last > first, let image = images[channel].cropping(to: CGRect(x: first, y: 0, width: last - first, height: Spectrogram.rows)) else { return }
        let start = x(Double(source.range.lowerBound) + Double(first) * perColumn)
        let end = x(Double(source.range.lowerBound) + Double(last) * perColumn)
        context.saveGState()
        context.clip(to: lane)
        context.setAlpha(alpha)
        context.interpolationQuality = .medium
        // In a flipped view, the image's first row, the lowest band, is at the bottom.
        context.draw(image, in: CGRect(x: start, y: lane.minY, width: end - start, height: lane.height))
        context.restoreGState()
    }

    private func makeImages(of spectrogram: Spectrogram, ceiling: Float) -> [CGImage] {
        spectrogram.levels.compactMap { levels in
            palette.image(columns: spectrogram.columns, rows: Spectrogram.rows, ceiling: ceiling) { row, column in
                levels[row * spectrogram.columns + column]
            }
        }
    }
}
