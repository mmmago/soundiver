import Foundation
import SDPlatform

public class NSImageRep: NSObject {
    public enum HintKey: Hashable, Sendable { case ctm }
    public var size = CGSize.zero
    var image: CGImage? { nil }
}

public final class NSBitmapImageRep: NSImageRep {
    let context: CGContext?
    private let fixed: CGImage?
    public var pixelsWide: Int { context?.width ?? fixed?.width ?? 0 }
    public var pixelsHigh: Int { context?.height ?? fixed?.height ?? 0 }
    public var cgImage: CGImage? { fixed ?? context?.makeImage() }
    override var image: CGImage? { cgImage }

    public init(cgImage: CGImage) { fixed = cgImage; context = nil; super.init(); size = CGSize(width: cgImage.width, height: cgImage.height) }
    public init(size: CGSize, scale: CGFloat) {
        fixed = nil
        context = CGContext(data: nil, width: max(1, Int((size.width * scale).rounded(.up))), height: max(1, Int((size.height * scale).rounded(.up))), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        context?.scaleBy(x: scale, y: scale)
        super.init()
        self.size = size
    }
    public enum FileType: Sendable { case png, jpeg }
    public struct PropertyKey: Hashable, Sendable {}
    public func representation(using type: FileType, properties: [PropertyKey: Any]) -> Data? {
        guard let image = cgImage else { return nil }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        return file.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } }?.withWide { sd_image_write_png(image.sd, $0) } == true ? try? Data(contentsOf: file) : nil
    }
    public func colorAt(x: Int, y: Int) -> NSColor? {
        guard let image = cgImage, x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        var stride: Int32 = 0
        guard let pixels = sd_image_pixels(image.sd, &stride)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let p = pixels + y * Int(stride) + x * 4, a = Float(p[3]) / 255
        guard a > 0 else { return NSColor(sd: .clear) }
        return NSColor(sd: SDColor(r: Float(p[2]) / 255 / a, g: Float(p[1]) / 255 / a, b: Float(p[0]) / 255 / a, a: a))
    }
}

/// Pixels, a symbol, or what a closure draws.
public final class NSImage: NSObject, @unchecked Sendable {
    public struct SymbolConfiguration: Sendable {
        let pointSize: CGFloat?, weight: NSFont.Weight, color: NSColor?
        public init(pointSize: CGFloat, weight: NSFont.Weight) { self.pointSize = pointSize; self.weight = weight; color = nil }
        /// Only the first one: the symbols have a single one.
        public init(paletteColors: [NSColor]) { pointSize = nil; weight = .regular; color = paletteColors.first }
        private init(_ pointSize: CGFloat?, _ weight: NSFont.Weight, _ color: NSColor?) { self.pointSize = pointSize; self.weight = weight; self.color = color }
        public func applying(_ other: Self) -> Self { Self(other.pointSize ?? pointSize, other.pointSize == nil ? weight : other.weight, other.color ?? color) }
    }
    public enum ResizingMode: Sendable { case tile, stretch }
    public var size: CGSize
    public var isTemplate = false
    public var accessibilityDescription: String?
    public private(set) var representations: [NSImageRep] = []
    let symbol: Symbol?
    let symbolWeight: Int32
    private var symbolColor: NSColor?
    private let drawing: ((CGRect) -> Bool)?
    private let isDrawingFlipped: Bool

    public init(size: CGSize) { self.size = size; symbol = nil; symbolWeight = 400; drawing = nil; isDrawingFlipped = false }
    public init(cgImage: CGImage, size: CGSize) {
        self.size = size == .zero ? CGSize(width: cgImage.width, height: cgImage.height) : size
        symbol = nil; symbolWeight = 400; drawing = nil; isDrawingFlipped = false
        super.init()
        representations = [NSBitmapImageRep(cgImage: cgImage)]
    }
    public init(size: CGSize, flipped: Bool, drawingHandler: @escaping (CGRect) -> Bool) { self.size = size; symbol = nil; symbolWeight = 400; drawing = drawingHandler; isDrawingFlipped = flipped }
    init(symbol: Symbol, pointSize: CGFloat, weight: Int32) {
        self.symbol = symbol; symbolWeight = weight; drawing = nil; isDrawingFlipped = false
        size = symbol.size(for: pointSize)
        super.init()
        isTemplate = true
    }
    public convenience init?(systemSymbolName name: String, accessibilityDescription: String?) {
        guard let symbol = Symbol.named(name) else { return nil }
        self.init(symbol: symbol, pointSize: 13, weight: 400)
        self.accessibilityDescription = accessibilityDescription
    }
    public convenience init?(data: Data) {
        guard let made = data.withUnsafeBytes({ sd_image_decode($0.baseAddress, Int64($0.count)) }) else { return nil }
        self.init(cgImage: CGImage(sd: made), size: .zero)
    }
    public convenience init?(contentsOf url: URL) { guard let data = try? Data(contentsOf: url) else { return nil }; self.init(data: data) }
    /// A picture of the app, in "Pictures" beside it: "Name-template.png" takes the color of the text.
    public convenience init?(named name: String) {
        let folder = Bundle.resources.appending(path: "Pictures"), template = folder.appending(path: "\(name)-template.png")
        let isTemplate = FileManager.default.fileExists(atPath: template.path)
        self.init(contentsOf: isTemplate ? template : folder.appending(path: "\(name).png"))
        self.isTemplate = isTemplate
    }

    public func withSymbolConfiguration(_ configuration: SymbolConfiguration) -> NSImage? {
        guard let symbol else { return self }
        let new = NSImage(symbol: symbol, pointSize: configuration.pointSize ?? 13, weight: configuration.weight.css)
        new.symbolColor = configuration.color
        new.accessibilityDescription = accessibilityDescription
        return new
    }
    public func addRepresentation(_ rep: NSImageRep) { representations.append(rep) }
    public func cgImage(forProposedRect rect: UnsafeMutablePointer<NSRect>?, context: NSGraphicsContext?, hints: [NSImageRep.HintKey: Any]?) -> CGImage? {
        if let image = representations.last?.image { return image }
        // A symbol, or what a closure draws: as many pixels as the hint says for a point.
        let scale = (hints?[.ctm] as? NSAffineTransform).map { ($0 as AffineTransform).m11 } ?? 1
        return MainActor.assumeIsolated {
            let rep = NSBitmapImageRep(size: size, scale: scale)
            guard let context = rep.context else { return nil }
            context.saveGState()
            // Ours starts at the bottom.
            context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
            draw(upright: context, size: size, color: nil)
            context.restoreGState()
            return rep.cgImage
        }
    }
    public var tiffRepresentation: Data? { nil }

    @MainActor public func draw(in rect: NSRect) { draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1) }
    @MainActor public func draw(at point: NSPoint, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat) { draw(in: NSRect(origin: point, size: size), from: from, operation: operation, fraction: fraction) }
    @MainActor public func draw(in rect: NSRect, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat, respectFlipped: Bool = true, hints: [NSImageRep.HintKey: Any]? = nil) {
        guard let graphics = NSGraphicsContext.current else { return }
        let context = graphics.cgContext
        context.saveGState()
        // From here, its top left is at zero, with y down.
        if graphics.isFlipped { context.translateBy(x: rect.minX, y: rect.minY) } else {
            context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: rect.maxY))
        }
        draw(upright: context, size: rect.size, color: nil, alpha: fraction)
        context.restoreGState()
    }
    /// At zero, y down, in `color` for a template.
    @MainActor func draw(upright context: CGContext, size target: CGSize, color: SDColor?, alpha: CGFloat = 1) {
        if let symbol {
            symbol.draw(in: context, rect: CGRect(origin: .zero, size: target), weight: symbolWeight, color: (color ?? (symbolColor ?? .labelColor).resolved()).faded(Double(alpha)))
        } else if let drawing {
            context.saveGState()
            if isTemplate, let color { context.setInk(color.faded(Double(alpha))) }
            context.scaleBy(x: target.width / max(1, size.width), y: target.height / max(1, size.height))
            if !isDrawingFlipped { context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)) }
            NSGraphicsContext.with(context, flipped: isDrawingFlipped) { _ = drawing(CGRect(origin: .zero, size: size)) }
            context.restoreGState()
        } else if let image = representations.last?.image {
            context.saveGState()
            context.interpolationQuality = .high
            context.draw(upright: image, in: CGRect(origin: .zero, size: target), alpha: Double(alpha))
            context.restoreGState()
        }
    }
}

extension Bundle {
    /// Where the app is, or the plug-in and not its DAW.
    private static let folder = (String(taking: sd_module_path()).map { URL(filePath: $0) } ?? Bundle.main.executableURL ?? URL(filePath: ".")).deletingLastPathComponent()
    /// The folder with what comes with the app: where it is. A plug-in: Contents/<processor>/<name>.vst3, and Contents/Resources.
    public static let resources = sd_is_hosted() ? folder.deletingLastPathComponent().appending(path: "Resources") : folder
    /// A program that comes with it, for its processor.
    public static func tool(_ name: String) -> URL? {
        let file = folder.appending(path: name + ".exe")
        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? file : nil
    }
}
