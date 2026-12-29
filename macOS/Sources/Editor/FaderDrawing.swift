import AppKit

/// Core Graphics renderer for the hardware console vertical fader and horizontal slider.
enum FaderDrawing {
    static let verticalCapMinHeight: CGFloat = 34
    static let verticalCapMaxHeight: CGFloat = 46
    static let verticalCapAspect: CGFloat = 0.61
    static let verticalPaddingY: CGFloat = 1

    static let horizontalThumbWidth: CGFloat = 15
    static let horizontalThumbHeight: CGFloat = 24
    static let horizontalPaddingX: CGFloat = 4

    static func verticalCapSize(in bounds: CGRect) -> CGSize {
        let height = min(verticalCapMaxHeight, max(verticalCapMinHeight, (bounds.height * 0.28).rounded()))
        let width = min(28, max(19, (height * verticalCapAspect).rounded()))
        return CGSize(width: width, height: height)
    }

    static func verticalTravelRange(in bounds: CGRect) -> ClosedRange<CGFloat> {
        let cap = verticalCapSize(in: bounds)
        let top = cap.height / 2 + verticalPaddingY
        let bottom = max(top, bounds.height - cap.height / 2 - verticalPaddingY)
        return top...bottom
    }

    static func horizontalTravelRange(in bounds: CGRect) -> ClosedRange<CGFloat> {
        let left = horizontalThumbWidth / 2 + horizontalPaddingX
        let right = max(left, bounds.width - horizontalThumbWidth / 2 - horizontalPaddingX)
        return left...right
    }

    static func verticalCapRect(in bounds: CGRect, normalized: CGFloat) -> CGRect {
        let cap = verticalCapSize(in: bounds)
        let travel = verticalTravelRange(in: bounds)
        let centerY = travel.upperBound - normalized * (travel.upperBound - travel.lowerBound)
        return CGRect(
            x: (bounds.midX - cap.width / 2).rounded(),
            y: (centerY - cap.height / 2).rounded(),
            width: cap.width,
            height: cap.height
        )
    }

    static func horizontalThumbRect(in bounds: CGRect, normalized: CGFloat) -> CGRect {
        let travel = horizontalTravelRange(in: bounds)
        let centerX = travel.lowerBound + normalized * (travel.upperBound - travel.lowerBound)
        return CGRect(
            x: (centerX - horizontalThumbWidth / 2).rounded(),
            y: (bounds.midY - horizontalThumbHeight / 2).rounded(),
            width: horizontalThumbWidth,
            height: horizontalThumbHeight
        )
    }

    // MARK: - Vertical Console Fader

    /// `motion`: where the cap is, in place of `normalized`, while something moves it.
    @MainActor static func drawVerticalFader(
        in context: CGContext,
        bounds: CGRect,
        normalized: CGFloat,
        motion: ControlMotion? = nil,
        marks: Int,
        neutralNormalized: CGFloat?,
        accent: NSColor,
        isDark: Bool,
        isPressed: Bool,
        mark: (normalized: CGFloat, color: NSColor)? = nil
    ) {
        let cap = verticalCapSize(in: bounds)
        let travel = verticalTravelRange(in: bounds)
        let capRect = verticalCapRect(in: bounds, normalized: normalized)

        drawVerticalScale(
            in: context,
            bounds: bounds,
            capWidth: cap.width,
            travel: travel,
            marks: marks,
            neutralNormalized: neutralNormalized,
            isDark: isDark
        )
        drawVerticalSlot(in: context, midX: bounds.midX, capHeight: cap.height, travel: travel, bounds: bounds, isDark: isDark)
        if let mark { drawVerticalMark(in: context, midX: bounds.midX, y: travel.upperBound - mark.normalized * (travel.upperBound - travel.lowerBound), color: mark.color) }
        if let motion {
            let image = thumbImage(.cap, size: capRect.size, color: accent, isDark: isDark) { drawVerticalCap(in: $0, rect: $1, accent: accent, isDark: isDark, isPressed: false) }
            drawMoving(image, motion.places(own: normalized), in: context) {
                CGRect(x: capRect.minX, y: travel.upperBound - $0 * (travel.upperBound - travel.lowerBound) - cap.height / 2, width: cap.width, height: cap.height)
            }
        } else {
            drawVerticalCap(in: context, rect: capRect, accent: accent, isDark: isDark, isPressed: isPressed)
        }
    }

    // MARK: - Moving

    private struct ThumbKey: Hashable {
        enum Kind { case cap, thumb }
        let kind: Kind
        let size: CGSize
        let color: NSColor
        let isDark: Bool
    }
    @MainActor private static var thumbImages: [ThumbKey: CGImage] = [:]
    /// Around a thumb, for its shadow.
    private static let thumbMargin: CGFloat = 8

    /// Drawn once, then many times a second in as many places.
    @MainActor private static func thumbImage(_ kind: ThumbKey.Kind, size: CGSize, color: NSColor, isDark: Bool, draw: @escaping (CGContext, CGRect) -> Void) -> CGImage? {
        let key = ThumbKey(kind: kind, size: size, color: color, isDark: isDark)
        if let image = thumbImages[key] { return image }
        let image = NSImage(size: CGSize(width: size.width + 2 * thumbMargin, height: size.height + 2 * thumbMargin), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context, CGRect(x: thumbMargin, y: thumbMargin, width: size.width, height: size.height))
            return true
        }.bitmap
        // The window being resized, or the colors being chosen.
        if thumbImages.count > 40 { thumbImages = [:] }
        thumbImages[key] = image
        return image
    }

    /// Each place as strong as its weight: they add up to a whole one where they're over each other.
    @MainActor private static func drawMoving(_ image: CGImage?, _ places: [ControlMotion.Place], in context: CGContext, rect: (CGFloat) -> CGRect) {
        guard let image, let first = places.first else { return }
        // It goes either way: up and down, or left and right.
        let start = rect(first.position), end = rect(places.last!.position), isVertical = abs(end.minY - start.minY) > abs(end.minX - start.minX)
        let bands = ControlMotion.bands(places) { isVertical ? rect($0).minY : rect($0).minX }
        let gain = ControlMotion.gain(bands, width: isVertical ? start.height : start.width, atLeast: 0.65)
        drawMoving(image, bands, every: 2.5, gain: gain, in: context) {
            CGRect(origin: isVertical ? CGPoint(x: start.minX, y: $0) : CGPoint(x: $0, y: start.minY), size: start.size).insetBy(dx: -thumbMargin, dy: -thumbMargin)
        }
    }

    /// In a flipped view. `step`: how far apart it's drawn, in points, to look continuous.
    @MainActor static func drawMoving(_ image: CGImage, _ bands: [ControlMotion.Band], every step: CGFloat, gain: CGFloat, in context: CGContext, rect: (CGFloat) -> CGRect) {
        guard let first = bands.first, let last = bands.last else { return }
        let whole = rect(min(first.from, last.from)).union(rect(max(first.to, last.to)))
        blending(in: context, within: whole) {
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .none
            func draw(_ position: CGFloat, _ weight: CGFloat) {
                let place = rect(position)
                context.setAlpha(min(1, weight * gain))
                // On the pixels of a Retina display.
                context.draw(image, in: CGRect(x: (place.minX * 2).rounded() / 2, y: -(place.maxY * 2).rounded() / 2, width: place.width, height: place.height))
            }
            // Those too close to be told from each other are drawn as one.
            var sum: CGFloat = 0, weight: CGFloat = 0, from: CGFloat?
            func flush() {
                if weight > 0 { draw(sum / weight, weight) }
                (sum, weight, from) = (0, 0, nil)
            }
            for band in bands {
                let count = Int(((band.to - band.from) / step).rounded(.up))
                if count > 1 {
                    flush()
                    for index in 0..<count { draw(band.from + (band.to - band.from) * (CGFloat(index) + 0.5) / CGFloat(count), band.weight / CGFloat(count)) }
                    continue
                }
                let middle = (band.from + band.to) / 2
                if let from, abs(middle - from) >= step { flush() }
                from = from ?? middle
                sum += middle * band.weight
                weight += band.weight
            }
            flush()
        }
    }

    /// A line `thickness` points thick that moves across itself: `rect` is what it covers between two places.
    static func drawMovingLine(_ places: [ControlMotion.Place], thickness: CGFloat, color: NSColor, atLeast strongest: CGFloat = 0.45, in context: CGContext, turn: (CGFloat) -> CGFloat,
                               rect: (_ from: CGFloat, _ to: CGFloat) -> CGRect) {
        let bands = ControlMotion.bands(places, turn: turn).map { band in
            let missing = max(0, thickness - (band.to - band.from)) / 2
            return ControlMotion.Band(from: band.from - missing, to: band.to + missing, weight: band.weight * thickness / max(thickness, band.to - band.from))
        }
        let gain = bands.count > 1 ? max(1, strongest / max(0.001, bands.map(\.weight).max()!)) : 1
        // Side by side: nothing to add up.
        for band in bands {
            context.setFillColor(color.withAlphaComponent(min(1, color.alphaComponent * band.weight * gain)).cgColor)
            context.fill(rect(band.from, band.to))
        }
    }

    /// What is drawn adds up, its alpha too, then goes over what is there. `rect`: all that is drawn is in it, which is faster in a large view.
    static func blending(in context: CGContext, within rect: CGRect? = nil, _ draw: () -> Void) {
        context.saveGState()
        if let rect { context.clip(to: rect) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setBlendMode(.plusLighter)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func drawVerticalScale(
        in context: CGContext,
        bounds: CGRect,
        capWidth: CGFloat,
        travel: ClosedRange<CGFloat>,
        marks: Int,
        neutralNormalized: CGFloat?,
        isDark: Bool
    ) {
        guard marks >= 2, travel.upperBound > travel.lowerBound else { return }
        let intervals = marks - 1
        let span = travel.upperBound - travel.lowerBound
        let majorSpacing = span / CGFloat(intervals)
        let subdivisions = majorSpacing >= 32 ? 4 : (majorSpacing >= 14 ? 2 : 1)
        let totalSteps = intervals * subdivisions

        let centerX = bounds.midX.rounded()
        let innerGap: CGFloat = 5.5
        let maxReach = min(bounds.width / 2 - 2, capWidth / 2 + 12)
        let majorOuter = max(innerGap + 4, maxReach)
        let minorInner = min(majorOuter - 3, innerGap + 4.5)
        let minorOuter = max(minorInner + 3, majorOuter - 2.5)

        let majorColor = (isDark ? NSColor(white: 0.90, alpha: 0.50) : NSColor(white: 0.12, alpha: 0.45)).cgColor
        let neutralColor = (isDark ? NSColor(white: 0.96, alpha: 0.72) : NSColor(white: 0.08, alpha: 0.68)).cgColor
        let minorColor = (isDark ? NSColor(white: 0.84, alpha: 0.24) : NSColor(white: 0.18, alpha: 0.22)).cgColor

        for step in 0...totalSteps {
            let t = CGFloat(step) / CGFloat(totalSteps)
            let y = (travel.upperBound - t * span).rounded() + 0.5
            let isMajor = step % subdivisions == 0
            let isNeutral = neutralNormalized.map { abs($0 - t) < 0.005 } ?? false

            let inner = isMajor ? innerGap : minorInner
            let outer = isMajor ? majorOuter : minorOuter
            let thickness: CGFloat = isNeutral ? 1.5 : (isMajor ? 1.2 : 1.0)
            let halfT = thickness / 2

            context.setFillColor(isNeutral ? neutralColor : (isMajor ? majorColor : minorColor))
            context.fill(CGRect(x: centerX - outer, y: y - halfT, width: outer - inner, height: thickness))
            context.fill(CGRect(x: centerX + inner, y: y - halfT, width: outer - inner, height: thickness))
        }
    }

    private static func drawVerticalSlot(
        in context: CGContext,
        midX: CGFloat,
        capHeight: CGFloat,
        travel: ClosedRange<CGFloat>,
        bounds: CGRect,
        isDark: Bool
    ) {
        let slotWidth: CGFloat = 5.5
        let overhang = min(capHeight * 0.36, travel.lowerBound - 2)
        let slotTop = max(2, travel.lowerBound - overhang)
        let slotBottom = min(bounds.height - 2, travel.upperBound + overhang)
        let slotRect = CGRect(
            x: (midX - slotWidth / 2).rounded(),
            y: slotTop,
            width: slotWidth,
            height: max(slotWidth, slotBottom - slotTop)
        )
        let slotPath = CGPath(roundedRect: slotRect, cornerWidth: slotWidth / 2, cornerHeight: slotWidth / 2, transform: nil)

        // Subtle outer milled bevel lip
        context.saveGState()
        context.setStrokeColor((isDark ? NSColor(white: 1, alpha: 0.11) : NSColor(white: 1, alpha: 0.65)).cgColor)
        context.setLineWidth(1)
        let rimRect = slotRect.insetBy(dx: -0.5, dy: -0.5)
        context.addPath(CGPath(roundedRect: rimRect, cornerWidth: slotWidth / 2 + 0.5, cornerHeight: slotWidth / 2 + 0.5, transform: nil))
        context.strokePath()
        context.restoreGState()

        // Deep dark recessed slot interior
        context.saveGState()
        context.addPath(slotPath)
        context.clip()
        let slotColors = isDark
            ? [NSColor(white: 0.02, alpha: 1).cgColor, NSColor(white: 0.07, alpha: 1).cgColor, NSColor(white: 0.02, alpha: 1).cgColor]
            : [NSColor(white: 0.62, alpha: 1).cgColor, NSColor(white: 0.74, alpha: 1).cgColor, NSColor(white: 0.62, alpha: 1).cgColor]
        drawGradient(
            in: context,
            colors: slotColors,
            locations: [0, 0.5, 1],
            start: CGPoint(x: slotRect.minX, y: slotRect.midY),
            end: CGPoint(x: slotRect.maxX, y: slotRect.midY)
        )
        context.restoreGState()
    }

    /// A console fader cap: a saddle lit from above (charcoal in dark mode, white in light mode), ribbed above and below a thin indicator line.
    private static func drawVerticalCap(
        in context: CGContext,
        rect: CGRect,
        accent: NSColor,
        isDark: Bool,
        isPressed: Bool
    ) {
        let radius: CGFloat = min(3.5, rect.width * 0.16)
        let capPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let palette = glowPalette(from: accent)
        let h = rect.height

        // Shadow on the panel below.
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: isPressed ? -1.5 : -2.5),
            blur: isPressed ? 3.5 : 5,
            color: NSColor.black.withAlphaComponent(isDark ? 0.75 : 0.40).cgColor
        )
        context.setFillColor(NSColor(white: isDark ? 0.10 : 0.70, alpha: 1).cgColor)
        context.addPath(capPath)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(capPath)
        context.clip()

        // The body: the top slope catches the light, the upper face is in shade, the lower face is lighter,
        // the bottom slope turns away.
        let topSlope: CGFloat = 0.17
        let bottomSlope: CGFloat = 0.86
        let bodyWhites: [CGFloat] = isDark
            ? [0.40, 0.31, 0.22, 0.14, 0.17, 0.24, 0.30, 0.34, 0.20, 0.11]
            : [1.00, 0.97, 0.92, 0.83, 0.87, 0.93, 0.97, 0.99, 0.86, 0.74]
        drawGradient(
            in: context,
            colors: bodyWhites.map { NSColor(white: $0, alpha: 1).cgColor },
            locations: [0, 0.03, topSlope - 0.01, topSlope + 0.01, 0.48, 0.52, bottomSlope - 0.02, bottomSlope, bottomSlope + 0.02, 1],
            start: CGPoint(x: rect.midX, y: rect.minY),
            end: CGPoint(x: rect.midX, y: rect.maxY)
        )

        // Rounded sides.
        let side = max(2, rect.width * 0.12)
        let sideColors = [NSColor(white: 0, alpha: isDark ? 0.45 : 0.20).cgColor, NSColor(white: 1, alpha: 0.06).cgColor, NSColor(white: 0, alpha: 0).cgColor]
        drawGradient(in: context, colors: sideColors, locations: [0, 0.4, 1],
                     start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.minX + side, y: rect.midY))
        drawGradient(in: context, colors: sideColors, locations: [0, 0.4, 1],
                     start: CGPoint(x: rect.maxX, y: rect.midY), end: CGPoint(x: rect.maxX - side, y: rect.midY))

        // Edges between the slopes and the faces.
        context.setFillColor(NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.16 : 0.10).cgColor)
        context.fill(CGRect(x: rect.minX + side, y: rect.minY + h * topSlope - 0.5, width: rect.width - side * 2, height: 0.5))
        context.fill(CGRect(x: rect.minX + side, y: rect.minY + h * bottomSlope - 0.25, width: rect.width - side * 2, height: 0.5))
        context.setFillColor(NSColor(white: 1, alpha: 0.30).cgColor)
        context.fill(CGRect(x: rect.minX + radius, y: rect.minY + 1, width: rect.width - radius * 2, height: 0.5))

        // Ribs: three above the line, three below.
        let ribInset = max(2.5, rect.width * 0.14)
        let ribHeight: CGFloat = h > 40 ? 1 : 0.75
        let ribs: [CGFloat] = [0.25, 0.335, 0.42, 0.58, 0.665, 0.75]
        for (index, fraction) in ribs.enumerated() {
            let y = ((rect.minY + h * fraction) * 2).rounded() / 2 - ribHeight / 2
            drawGripGroove(in: context,
                           rect: CGRect(x: rect.minX + ribInset, y: y, width: rect.width - ribInset * 2, height: ribHeight),
                           lipAlpha: index < 3 ? 0.08 : 0.16, isDark: isDark)
        }

        // The indicator: a thin lit line across the middle.
        let lineHeight = max(1.5, (h * 0.045 * 2).rounded() / 2)
        let lineRect = CGRect(x: rect.minX + 1, y: ((rect.midY - lineHeight / 2) * 2).rounded() / 2,
                              width: rect.width - 2, height: lineHeight)
        context.setFillColor(NSColor(white: isDark ? 0.03 : 0.30, alpha: isDark ? 0.9 : 0.6).cgColor)
        context.fill(lineRect.insetBy(dx: 0, dy: -0.5))
        context.saveGState()
        context.setShadow(offset: .zero, blur: isPressed ? 4 : 2.5,
                          color: palette.glow.withAlphaComponent(isPressed ? 0.75 : 0.5).cgColor)
        context.setFillColor(palette.body.cgColor)
        context.fill(lineRect)
        context.restoreGState()
        drawGradient(
            in: context,
            colors: [palette.deepEdge.cgColor, palette.body.cgColor, palette.hotCore.cgColor, palette.body.cgColor, palette.deepEdge.cgColor],
            locations: [0, 0.12, 0.5, 0.88, 1],
            start: CGPoint(x: lineRect.minX, y: lineRect.midY),
            end: CGPoint(x: lineRect.maxX, y: lineRect.midY),
            clippedTo: lineRect
        )
        if isPressed {
            context.setFillColor(NSColor(white: 1, alpha: 0.18).cgColor)
            context.fill(lineRect)
        }

        context.restoreGState()

        // Outline.
        context.saveGState()
        context.setStrokeColor(NSColor(white: isDark ? 0.02 : 0.45, alpha: 0.95).cgColor)
        context.setLineWidth(1)
        context.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.strokePath()
        context.restoreGState()
    }

    private static func drawGripGroove(in context: CGContext, rect: CGRect, lipAlpha: CGFloat, isDark: Bool) {
        context.setFillColor(isDark ? NSColor(white: 0.03, alpha: 0.7).cgColor : NSColor(white: 0.35, alpha: 0.45).cgColor)
        context.fill(rect)
        context.setFillColor(NSColor(white: 1, alpha: isDark ? lipAlpha : 0.8).cgColor)
        context.fill(CGRect(x: rect.minX, y: rect.maxY, width: rect.width, height: 0.5))
    }

    // MARK: - Horizontal Hardware Slider

    @MainActor static func drawHorizontalSlider(
        in context: CGContext,
        bounds: CGRect,
        normalized: CGFloat,
        motion: ControlMotion? = nil,
        marks: Int,
        neutralNormalized: CGFloat?,
        accent: NSColor,
        isDark: Bool,
        isPressed: Bool,
        line: NSColor? = nil,
        mark: (normalized: CGFloat, color: NSColor)? = nil
    ) {
        let travel = horizontalTravelRange(in: bounds)
        let thumbRect = horizontalThumbRect(in: bounds, normalized: normalized)

        drawHorizontalScale(
            in: context,
            bounds: bounds,
            travel: travel,
            marks: marks,
            neutralNormalized: neutralNormalized,
            isDark: isDark
        )
        drawHorizontalSlot(in: context, midY: bounds.midY, travel: travel, isDark: isDark)
        if let mark { drawHorizontalMark(in: context, midY: bounds.midY, x: travel.lowerBound + min(max(mark.normalized, 0), 1) * (travel.upperBound - travel.lowerBound), color: mark.color) }
        if let motion {
            drawMovingThumb(motion.places(own: normalized), y: thumbRect.minY, color: line ?? accent, isDark: isDark, in: context) {
                travel.lowerBound + $0 * (travel.upperBound - travel.lowerBound) - horizontalThumbWidth / 2
            }
        } else {
            drawHorizontalThumb(in: context, rect: thumbRect, accent: accent, isDark: isDark, isPressed: isPressed, line: line)
        }
    }

    /// `x`: the left of the thumb.
    @MainActor private static func drawMovingThumb(_ places: [ControlMotion.Place], y: CGFloat, color: NSColor, isDark: Bool, in context: CGContext, x: (CGFloat) -> CGFloat) {
        let size = CGSize(width: horizontalThumbWidth, height: horizontalThumbHeight)
        let image = thumbImage(.thumb, size: size, color: color, isDark: isDark) { drawHorizontalThumb(in: $0, rect: $1, accent: color, isDark: isDark, isPressed: false, line: color) }
        drawMoving(image, places, in: context) { CGRect(origin: CGPoint(x: x($0), y: y), size: size) }
    }

    /// Two thumbs side by side when the range is empty: each has its own part of the groove.
    static func rangeThumbRects(in bounds: CGRect, low: Double, high: Double) -> (low: CGRect, high: CGRect) {
        let travel = rangeTravel(in: bounds)
        func rect(_ value: Double, after left: CGFloat) -> CGRect {
            CGRect(x: (horizontalPaddingX + left + CGFloat(value) * travel).rounded(), y: (bounds.midY - horizontalThumbHeight / 2).rounded(), width: horizontalThumbWidth, height: horizontalThumbHeight)
        }
        return (rect(low, after: 0), rect(high, after: horizontalThumbWidth))
    }

    /// How far each thumb goes.
    static func rangeTravel(in bounds: CGRect) -> CGFloat { max(0, bounds.width - 2 * horizontalPaddingX - 2 * horizontalThumbWidth) }

    /// The groove is lit between the two.
    @MainActor static func drawRangeSlider(in context: CGContext, bounds: CGRect, low: Double, high: Double, lowMotion: ControlMotion? = nil, highMotion: ControlMotion? = nil, color: NSColor,
                                           isDark: Bool, isLowPressed: Bool, isHighPressed: Bool) {
        let low = lowMotion.map { min(high, Double($0.places(own: low).reduce(0) { $0 + $1.position * $1.weight })) } ?? low
        let high = highMotion.map { max(low, Double($0.places(own: high).reduce(0) { $0 + $1.position * $1.weight })) } ?? high
        let rects = rangeThumbRects(in: bounds, low: low, high: high)
        drawHorizontalSlot(in: context, midY: bounds.midY, travel: horizontalTravelRange(in: bounds), isDark: isDark)
        context.setFillColor(color.withAlphaComponent(0.8).cgColor)
        context.fill(CGRect(x: rects.low.midX, y: (bounds.midY - 2.25).rounded(), width: rects.high.midX - rects.low.midX, height: 4.5))
        // One doesn't go past the other.
        func draw(_ motion: ControlMotion?, _ own: Double, _ rect: CGRect, after left: CGFloat, in limits: ClosedRange<Double>, isPressed: Bool) {
            guard let motion else { return drawHorizontalThumb(in: context, rect: rect, accent: color, isDark: isDark, isPressed: isPressed, line: color) }
            drawMovingThumb(motion.places(own: own), y: rect.minY, color: color, isDark: isDark, in: context) {
                horizontalPaddingX + left + CGFloat(Double($0).clamped(limits.lowerBound, limits.upperBound)) * rangeTravel(in: bounds)
            }
        }
        draw(lowMotion, low, rects.low, after: 0, in: 0...high, isPressed: isLowPressed)
        draw(highMotion, high, rects.high, after: horizontalThumbWidth, in: low...1, isPressed: isHighPressed)
    }

    /// Another value, across the groove, lit like the knob's.
    private static func drawVerticalMark(in context: CGContext, midX: CGFloat, y: CGFloat, color: NSColor) {
        let palette = glowPalette(from: color)
        let y = y.rounded() + 0.5
        context.saveGState()
        context.setLineWidth(2)
        context.setShadow(offset: .zero, blur: 2.5, color: palette.glow.withAlphaComponent(0.5).cgColor)
        context.setStrokeColor(palette.body.cgColor)
        context.addLines(between: [CGPoint(x: midX - 5.5, y: y), CGPoint(x: midX + 5.5, y: y)])
        context.strokePath()
        context.restoreGState()
    }

    private static func drawHorizontalMark(in context: CGContext, midY: CGFloat, x: CGFloat, color: NSColor) {
        let palette = glowPalette(from: color)
        let x = x.rounded() + 0.5
        context.saveGState()
        context.setLineWidth(2)
        context.setShadow(offset: .zero, blur: 2.5, color: palette.glow.withAlphaComponent(0.5).cgColor)
        context.setStrokeColor(palette.body.cgColor)
        context.addLines(between: [CGPoint(x: x, y: midY - 4.5), CGPoint(x: x, y: midY + 4.5)])
        context.strokePath()
        context.restoreGState()
    }

    private static func drawHorizontalScale(
        in context: CGContext,
        bounds: CGRect,
        travel: ClosedRange<CGFloat>,
        marks: Int,
        neutralNormalized: CGFloat?,
        isDark: Bool
    ) {
        guard marks >= 2, travel.upperBound > travel.lowerBound else { return }
        let intervals = marks - 1
        let span = travel.upperBound - travel.lowerBound
        let majorSpacing = span / CGFloat(intervals)
        let subdivisions = majorSpacing >= 28 ? 4 : (majorSpacing >= 14 ? 2 : 1)
        let totalSteps = intervals * subdivisions

        let midY = bounds.midY.rounded()
        let innerGap: CGFloat = 4.5
        let majorLength: CGFloat = 4.5
        let minorLength: CGFloat = 2.6

        let majorColor = (isDark ? NSColor(white: 0.88, alpha: 0.45) : NSColor(white: 0.14, alpha: 0.42)).cgColor
        let neutralColor = (isDark ? NSColor(white: 0.96, alpha: 0.68) : NSColor(white: 0.08, alpha: 0.65)).cgColor
        let minorColor = (isDark ? NSColor(white: 0.82, alpha: 0.22) : NSColor(white: 0.20, alpha: 0.22)).cgColor

        for step in 0...totalSteps {
            let t = CGFloat(step) / CGFloat(totalSteps)
            let x = (travel.lowerBound + t * span).rounded() + 0.5
            let isMajor = step % subdivisions == 0
            let isNeutral = neutralNormalized.map { abs($0 - t) < 0.005 } ?? false

            let length = isMajor ? majorLength : minorLength
            let thickness: CGFloat = isNeutral ? 1.5 : (isMajor ? 1.15 : 1.0)
            let halfT = thickness / 2

            context.setFillColor(isNeutral ? neutralColor : (isMajor ? majorColor : minorColor))
            context.fill(CGRect(x: x - halfT, y: midY - innerGap - length, width: thickness, height: length))
            context.fill(CGRect(x: x - halfT, y: midY + innerGap, width: thickness, height: length))
        }
    }

    private static func drawHorizontalSlot(in context: CGContext, midY: CGFloat, travel: ClosedRange<CGFloat>, isDark: Bool) {
        let slotHeight: CGFloat = 4.5
        let slotRect = CGRect(
            x: travel.lowerBound - 3,
            y: (midY - slotHeight / 2).rounded(),
            width: (travel.upperBound - travel.lowerBound) + 6,
            height: slotHeight
        )
        let slotPath = CGPath(roundedRect: slotRect, cornerWidth: slotHeight / 2, cornerHeight: slotHeight / 2, transform: nil)

        // Bottom catch-light bevel lip (milled panel recess, matching reference image 1)
        context.saveGState()
        context.setFillColor((isDark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 1, alpha: 0.72)).cgColor)
        context.fill(CGRect(x: slotRect.minX + 1.5, y: slotRect.maxY, width: slotRect.width - 3, height: 1.0))
        context.restoreGState()

        // Deep dark recessed horizontal track
        context.saveGState()
        context.addPath(slotPath)
        context.clip()
        let slotColors = isDark
            ? [NSColor(white: 0.02, alpha: 1).cgColor, NSColor(white: 0.08, alpha: 1).cgColor, NSColor(white: 0.04, alpha: 1).cgColor]
            : [NSColor(white: 0.60, alpha: 1).cgColor, NSColor(white: 0.74, alpha: 1).cgColor, NSColor(white: 0.66, alpha: 1).cgColor]
        drawGradient(
            in: context,
            colors: slotColors,
            locations: [0, 0.65, 1],
            start: CGPoint(x: slotRect.midX, y: slotRect.minY),
            end: CGPoint(x: slotRect.midX, y: slotRect.maxY)
        )
        context.restoreGState()
    }

    /// Two grey blocks split by a light line, as on a console's pan or send knob slider. White blocks and a dark line in light mode.
    /// With `line`, the line is lit in that color.
    private static func drawHorizontalThumb(
        in context: CGContext,
        rect: CGRect,
        accent: NSColor,
        isDark: Bool,
        isPressed: Bool,
        line: NSColor? = nil
    ) {
        let radius: CGFloat = 3
        let thumbPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // Shadow on the track, and the dark shell around the blocks.
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: isPressed ? -1.2 : -2),
            blur: isPressed ? 3 : 4.5,
            color: NSColor.black.withAlphaComponent(isDark ? 0.72 : 0.38).cgColor
        )
        context.setFillColor(NSColor(white: isDark ? 0.07 : 0.55, alpha: 1).cgColor)
        context.addPath(thumbPath)
        context.fillPath()
        context.restoreGState()

        let lineWidth: CGFloat = 1.5
        let gap: CGFloat = lineWidth + 1.5
        let inner = rect.insetBy(dx: 1, dy: 1)
        let halfWidth = (inner.width - gap) / 2
        let blocks = [
            CGRect(x: inner.minX, y: inner.minY, width: halfWidth, height: inner.height),
            CGRect(x: inner.maxX - halfWidth, y: inner.minY, width: halfWidth, height: inner.height),
        ]
        let lift: CGFloat = isPressed ? (isDark ? 0.05 : -0.04) : 0
        let blockWhites: [CGFloat] = isDark ? [0.50, 0.38, 0.33, 0.29, 0.20] : [1.00, 0.96, 0.92, 0.88, 0.78]
        for block in blocks {
            let path = CGPath(roundedRect: block, cornerWidth: radius - 1, cornerHeight: radius - 1, transform: nil)
            context.saveGState()
            context.addPath(path)
            context.clip()
            drawGradient(
                in: context,
                colors: blockWhites.map { NSColor(white: $0 + lift, alpha: 1).cgColor },
                locations: [0, 0.07, 0.3, 0.88, 1],
                start: CGPoint(x: block.midX, y: block.minY),
                end: CGPoint(x: block.midX, y: block.maxY)
            )
            // Soft shoulders on both sides of each block.
            let shoulder = [NSColor(white: 0, alpha: isDark ? 0.22 : 0.12).cgColor, NSColor(white: 0, alpha: 0).cgColor]
            drawGradient(in: context, colors: shoulder, locations: [0, 1],
                         start: CGPoint(x: block.minX, y: block.midY), end: CGPoint(x: block.minX + 2, y: block.midY))
            drawGradient(in: context, colors: shoulder, locations: [0, 1],
                         start: CGPoint(x: block.maxX, y: block.midY), end: CGPoint(x: block.maxX - 2, y: block.midY))
            context.restoreGState()
        }

        // The light line between the blocks.
        let lineRect = CGRect(x: rect.midX - lineWidth / 2, y: inner.minY + 0.5, width: lineWidth, height: inner.height - 1)
        if let line {
            let palette = glowPalette(from: line)
            context.saveGState()
            context.setShadow(offset: .zero, blur: 3, color: palette.glow.withAlphaComponent(0.7).cgColor)
            context.setFillColor(palette.body.cgColor)
            context.fill(lineRect)
            context.restoreGState()
            drawGradient(in: context, colors: [palette.body.cgColor, palette.hotCore.cgColor, palette.body.cgColor], locations: [0, 0.5, 1],
                         start: CGPoint(x: lineRect.midX, y: lineRect.minY), end: CGPoint(x: lineRect.midX, y: lineRect.maxY), clippedTo: lineRect)
        } else {
            drawGradient(
                in: context,
                colors: isDark
                    ? [NSColor(white: 0.62, alpha: 1).cgColor, NSColor(white: isPressed ? 0.88 : 0.78, alpha: 1).cgColor, NSColor(white: 0.62, alpha: 1).cgColor]
                    : [NSColor(white: 0.42, alpha: 1).cgColor, NSColor(white: isPressed ? 0.22 : 0.30, alpha: 1).cgColor, NSColor(white: 0.42, alpha: 1).cgColor],
                locations: [0, 0.5, 1],
                start: CGPoint(x: lineRect.midX, y: lineRect.minY),
                end: CGPoint(x: lineRect.midX, y: lineRect.maxY),
                clippedTo: lineRect
            )
        }

        // Outline.
        context.saveGState()
        context.setStrokeColor(NSColor(white: isDark ? 0.02 : 0.45, alpha: 0.95).cgColor)
        context.setLineWidth(1)
        context.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.strokePath()
        context.restoreGState()
    }

    // MARK: - Knob

    /// How far the knob turns each way from the top, in radians.
    static let knobSweep = CGFloat.pi * 0.75

    /// A round cap like the faders', its pointer lit like their line, in a groove that is lit from the top to the pointer.
    /// `normalized` 0.5 points up. `rest`: where the lit part of the groove starts, when it isn't the top.
    /// `motion`: where it points, in place of `normalized`, while something moves it.
    static func drawKnob(in context: CGContext, bounds: CGRect, normalized: CGFloat, motion: ControlMotion? = nil, rest: CGFloat = 0.5, accent: NSColor, mark: (normalized: CGFloat, color: NSColor)? = nil,
                         isDark: Bool, isPressed: Bool) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let ringRadius = min(bounds.width, bounds.height) / 2 - 1.25
        let capRadius = ringRadius - 2.75
        let palette = glowPalette(from: accent)
        let places = motion?.places(own: normalized) ?? [.init(position: normalized, weight: 1)]
        func turn(_ position: CGFloat) -> CGFloat { (min(max(position, 0), 1) * 2 - 1) * knobSweep }
        let angle = turn(places[0].position), restAngle = turn(rest)
        // From the top, clockwise, in a flipped view.
        func point(_ angle: CGFloat, _ radius: CGFloat) -> CGPoint { CGPoint(x: center.x + sin(angle) * radius, y: center.y - cos(angle) * radius) }
        func arc(from start: CGFloat, to end: CGFloat, radius: CGFloat) -> CGPath {
            let path = CGMutablePath()
            let steps = max(2, Int(abs(end - start) / 0.05))
            path.addLines(between: (0...steps).map { point(start + (end - start) * CGFloat($0) / CGFloat(steps), radius) })
            return path
        }

        // The groove, and what of it is lit.
        context.saveGState()
        context.setLineCap(.round)
        context.setLineWidth(2.5)
        context.setStrokeColor((isDark ? NSColor(white: 0.02, alpha: 1) : NSColor(white: 0.62, alpha: 1)).cgColor)
        context.addPath(arc(from: -knobSweep, to: knobSweep, radius: ringRadius))
        context.strokePath()
        context.setLineWidth(1)
        context.setStrokeColor((isDark ? NSColor(white: 0.96, alpha: 0.5) : NSColor(white: 0.08, alpha: 0.5)).cgColor)
        context.addLines(between: [point(restAngle, ringRadius - 1), point(restAngle, ringRadius + 1)])
        context.strokePath()
        if places.count > 1 {
            // Each part of the groove, as strong as the time it's lit.
            context.setLineCap(.butt)
            context.setLineWidth(1.75)
            func light(_ from: CGFloat, _ to: CGFloat, _ share: CGFloat) {
                guard share > 0.004 else { return }
                context.setStrokeColor(palette.body.withAlphaComponent(share).cgColor)
                context.addPath(arc(from: from, to: to, radius: ringRadius))
                context.strokePath()
            }
            ControlMotion.parts(places.map { .init(position: max($0.position, rest), weight: $0.weight) }, turn: turn, from: restAngle, to: knobSweep, draw: light)
            // On the other side of where it's lit from, it's lit once the pointer has gone by.
            ControlMotion.parts(places.map { .init(position: min($0.position, rest), weight: $0.weight) }, turn: turn, from: -knobSweep, to: restAngle) { light($0, $1, 1 - $2) }
            light(turn(min(places.last!.position, rest)), restAngle, 1)
        } else if abs(angle - restAngle) > 0.001 {
            context.setLineWidth(1.75)
            context.setShadow(offset: .zero, blur: isPressed ? 4 : 2.5, color: palette.glow.withAlphaComponent(isPressed ? 0.75 : 0.5).cgColor)
            context.setStrokeColor(palette.body.cgColor)
            context.addPath(arc(from: restAngle, to: angle, radius: ringRadius))
            context.strokePath()
        }
        context.restoreGState()

        // The cap, with its shadow on the panel.
        let capRect = CGRect(x: center.x - capRadius, y: center.y - capRadius, width: capRadius * 2, height: capRadius * 2)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: isPressed ? -1 : -2), blur: isPressed ? 2.5 : 4,
                          color: NSColor.black.withAlphaComponent(isDark ? 0.75 : 0.40).cgColor)
        context.setFillColor(NSColor(white: isDark ? 0.10 : 0.70, alpha: 1).cgColor)
        context.fillEllipse(in: capRect)
        context.restoreGState()

        context.saveGState()
        context.addEllipse(in: capRect)
        context.clip()
        let bodyWhites: [CGFloat] = isDark ? [0.40, 0.30, 0.20, 0.14, 0.11] : [1.00, 0.95, 0.88, 0.82, 0.74]
        drawGradient(in: context, colors: bodyWhites.map { NSColor(white: $0, alpha: 1).cgColor }, locations: [0, 0.2, 0.5, 0.8, 1],
                     start: CGPoint(x: capRect.midX, y: capRect.minY), end: CGPoint(x: capRect.midX, y: capRect.maxY))
        context.setFillColor(NSColor(white: 1, alpha: 0.30).cgColor)
        context.fill(CGRect(x: capRect.midX - capRadius * 0.45, y: capRect.minY + 1, width: capRadius * 0.9, height: 0.5))

        // The pointer: lit like the faders' line.
        context.setLineCap(.round)
        func point(at angle: CGFloat, width: CGFloat, _ color: NSColor) {
            context.setLineWidth(width)
            context.setStrokeColor(color.cgColor)
            context.addLines(between: [point(angle, capRadius * 0.2), point(angle, capRadius - 1.25)])
            context.strokePath()
        }
        let edge = NSColor(white: isDark ? 0.03 : 0.30, alpha: isDark ? 0.9 : 0.6)
        if places.count > 1 {
            blending(in: context) { for place in places { point(at: turn(place.position), width: 2.5, edge.withAlphaComponent(edge.alphaComponent * place.weight)) } }
            // Strong enough to be seen, as the faders.
            let gain = ControlMotion.gain(ControlMotion.bands(places, turn: turn), width: 1.5 / (capRadius * 0.6))
            blending(in: context) { for place in places { point(at: turn(place.position), width: 1.5, palette.body.withAlphaComponent(place.weight * gain)) } }
        } else {
            point(at: angle, width: 2.5, edge)
            context.setShadow(offset: .zero, blur: isPressed ? 4 : 2.5, color: palette.glow.withAlphaComponent(isPressed ? 0.75 : 0.5).cgColor)
            point(at: angle, width: 1.5, isPressed ? palette.hotCore : palette.body)
        }
        context.restoreGState()

        // Outline.
        context.setStrokeColor(NSColor(white: isDark ? 0.02 : 0.45, alpha: 0.95).cgColor)
        context.setLineWidth(1)
        context.strokeEllipse(in: capRect.insetBy(dx: 0.5, dy: 0.5))

        // Another value, across the groove.
        if let mark {
            let angle = (min(max(mark.normalized, 0), 1) * 2 - 1) * knobSweep, palette = glowPalette(from: mark.color)
            context.saveGState()
            context.setLineWidth(2)
            context.setShadow(offset: .zero, blur: 2.5, color: palette.glow.withAlphaComponent(0.5).cgColor)
            context.setStrokeColor(palette.body.cgColor)
            context.addLines(between: [point(angle, ringRadius - 2.25), point(angle, ringRadius + 1.25)])
            context.strokePath()
            context.restoreGState()
        }
    }

    // MARK: - Helpers

    private struct GlowPalette {
        let hotCore: NSColor
        let body: NSColor
        let glow: NSColor
        let deepEdge: NSColor
    }

    private static func glowPalette(from accent: NSColor) -> GlowPalette {
        let srgb = accent.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 0.62, blue: 0.16, alpha: 1)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 1
        srgb.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        let bodyBri = max(bri, 0.58)
        let body = NSColor(hue: hue, saturation: sat, brightness: bodyBri, alpha: 1).usingColorSpace(.sRGB) ?? srgb
        let glow = NSColor(hue: hue, saturation: min(1, sat * 1.15), brightness: max(bri, 0.78), alpha: 1).usingColorSpace(.sRGB) ?? body
        let deepEdge = NSColor(hue: hue, saturation: min(1, sat * 1.10), brightness: bodyBri * 0.48, alpha: 1).usingColorSpace(.sRGB) ?? body

        let mix: CGFloat = 0.58
        let hotCore = NSColor(
            srgbRed: body.redComponent + (1 - body.redComponent) * mix,
            green: body.greenComponent + (1 - body.greenComponent) * mix,
            blue: body.blueComponent + (1 - body.blueComponent) * mix,
            alpha: 1
        )
        return GlowPalette(hotCore: hotCore, body: body, glow: glow, deepEdge: deepEdge)
    }

    private static func drawGradient(
        in context: CGContext,
        colors: [CGColor],
        locations: [CGFloat],
        start: CGPoint,
        end: CGPoint,
        clippedTo rect: CGRect? = nil
    ) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else { return }
        context.saveGState()
        if let rect { context.clip(to: rect) }
        context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }
}
