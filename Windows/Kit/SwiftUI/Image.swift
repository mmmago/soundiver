import Foundation
import SDPlatform

public struct Image: Equatable, Sendable {
    public enum Scale: Hashable, Sendable { case small, medium, large; var factor: CGFloat { switch self { case .small: 0.8; case .medium: 1; case .large: 1.27 } } }
    public enum Orientation: Sendable { case up, down, left, right, upMirrored, downMirrored, leftMirrored, rightMirrored }
    public enum Interpolation: Hashable, Sendable { case none, low, medium, high }
    public enum TemplateRenderingMode: Hashable, Sendable { case template, original }
    public enum ResizingMode: Hashable, Sendable { case tile, stretch }
    let symbolName: String?, image: NSImage?
    var isFlipped = false, isResizable = false, quality = Interpolation.medium
    public init(systemName: String) { symbolName = systemName; image = nil }
    public init(nsImage: NSImage) { symbolName = nil; image = nsImage }
    public init(_ name: String) { symbolName = nil; image = NSImage(named: name) }
    public init(decorative name: String) { self.init(name) }
    public init(decorative image: CGImage, scale: CGFloat, orientation: Orientation = .up) { symbolName = nil; self.image = NSImage(cgImage: image, size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)); isFlipped = orientation == .downMirrored }
    public func resizable(capInsets: EdgeInsets = EdgeInsets(), resizingMode: ResizingMode = .stretch) -> Image { var new = self; new.isResizable = true; return new }
    public func interpolation(_ quality: Interpolation) -> Image { var new = self; new.quality = quality; return new }
    public func renderingMode(_ mode: TemplateRenderingMode?) -> Image { self }
    public static func == (a: Image, b: Image) -> Bool { a.symbolName == b.symbolName && a.image === b.image && a.isFlipped == b.isFlipped && a.isResizable == b.isResizable && a.quality == b.quality }
}
extension Image: LeafView {
    typealias Shown = ImageBox
    func makeBox(_ host: HostView) -> ImageBox { ImageBox(host) }
    func update(_ box: ImageBox, _ env: EnvironmentValues) { box.set(self, env) }
}
final class ImageBox: Box {
    private var image = Image(systemName: ""), shown: NSImage?, natural = CGSize.zero, line: CGFloat = 0, fill = Fill(.primary)
    private var former: (image: NSImage?, size: CGSize)?, change = Moving(1)
    var isReplacing = false
    override var picture: NSImage? { image.symbolName != nil ? NSImage(systemSymbolName: image.symbolName!, accessibilityDescription: nil) : image.image }

    func set(_ new: Image, _ env: EnvironmentValues) {
        fill = env.foreground ?? env.foregroundBase ?? Fill(.primary)
        let old = shown, oldSize = natural
        if let name = new.symbolName {
            let font = env.sdFont, size = CGFloat(font.size) * env.imageScale.factor
            if new != image || shown?.size.width != Symbol.side(size) || shown?.symbolWeight != font.weight { shown = Symbol.named(name).map { NSImage(symbol: $0, pointSize: size, weight: font.weight) } }
            natural = shown?.size ?? .zero
            line = CGFloat(font.size)
        } else { shown = new.image; natural = shown?.size ?? .zero; line = 0 }
        if new != image || natural != oldSize { image = new; invalidate() }
        if old !== shown, old != nil, isReplacing || env[Replaces.self], Transaction.current.animation != nil { former = (old, oldSize); change = Moving(0); change.set(1); host.move(self) }
        repaint()
    }
    override func measure(_ p: Proposal) -> CGSize { image.isResizable ? CGSize(width: p.width ?? natural.width, height: p.height ?? natural.height) : natural }
    /// A symbol stands on the line as a capital does, in its middle.
    override func baseline(last: Bool) -> CGFloat? { line > 0 ? size.height / 2 + line * 0.36 : nil }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { line > 0 ? fit(p).height / 2 + line * 0.36 : nil }
    override func paint(in context: CGContext) {
        guard size.width > 0, size.height > 0 else { return }
        if change.isMoving, let former { draw(former.image, former.size, 1 - change.now, context) }
        draw(shown, natural, change.isMoving ? change.now : 1, context)
    }
    private func draw(_ picture: NSImage?, _ own: CGSize, _ part: CGFloat, _ context: CGContext) {
        guard let picture, part > 0.01 else { return }
        let own = image.isResizable ? size : own
        context.saveGState()
        context.interpolationQuality = switch image.quality { case .none: .none; case .high: .high; default: .medium }
        context.translateBy(x: (size.width - own.width) / 2, y: (size.height - own.height) / 2)
        if part < 1 { context.translateBy(x: own.width / 2 * (1 - part), y: own.height / 2 * (1 - part)); context.scaleBy(x: part, y: part) }
        if image.isFlipped { context.translateBy(x: 0, y: own.height); context.scaleBy(x: 1, y: -1) }
        picture.draw(upright: context, size: own, color: picture.isTemplate || picture.symbol != nil ? fill.sd : nil, alpha: min(1, part))
        context.restoreGState()
    }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func menuItems() -> [NSMenuItem] { [] }
}
extension ImageBox: Animating { func tick() -> Bool { let moves = change.tick(); if !moves { former = nil }; repaint(); return moves } }
extension Symbol { static func side(_ pointSize: CGFloat) -> CGFloat { pointSize * 1.25 } }
struct Replaces: EnvironmentKey { static var defaultValue: Bool { false } }
extension EnvironmentValues { var replacesSymbols: Bool { get { self[Replaces.self] } set { self[Replaces.self] = newValue } } }

public struct SymbolEffectOptions: Sendable { public static let `default` = Self(); public static func speed(_ speed: Double) -> Self { Self() } }
public struct ReplaceSymbolEffect: Sendable {}
extension ReplaceSymbolEffect { public static var replace: Self { Self() } }
public struct ContentTransition: Equatable, Sendable { let replaces: Bool
    public static let identity = Self(replaces: false), opacity = Self(replaces: false), interpolate = Self(replaces: false)
    public static func numericText(countsDown: Bool = false) -> Self { identity }
    public static func symbolEffect(_ effect: ReplaceSymbolEffect, options: SymbolEffectOptions = .default) -> Self { Self(replaces: true) }
}
extension View {
    public func imageScale(_ scale: Image.Scale) -> some View { environment(\.imageScale, scale) }
    public func contentTransition(_ transition: ContentTransition) -> some View { environment(\.replacesSymbols, transition.replaces) }
}

/// What `Canvas` draws with, on its bitmap or its window.
@MainActor public struct GraphicsContext {
    public struct Shading { let fill: Fill; public nonisolated static func color(_ color: Color) -> Self { Self(fill: Fill(color)) } }
    let context: CGContext
    public var opacity = 1.0
    init(_ context: CGContext) { self.context = context }
    public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) { shading.fill.fill(path.elements, evenOdd: style.isEOFilled, in: path.boundingRect, context, alpha: opacity) }
    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) { context.stroke(path.elements, width: lineWidth, color: shading.fill.sd.faded(opacity)) }
    public func draw(_ image: Image, in rect: CGRect) {
        guard let picture = image.image else { return }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        if image.isFlipped { context.translateBy(x: 0, y: rect.height); context.scaleBy(x: 1, y: -1) }
        picture.draw(upright: context, size: rect.size, color: nil, alpha: opacity)
        context.restoreGState()
    }
}
final class CanvasBox: Box {
    var renderer: (inout GraphicsContext, CGSize) -> Void = { _, _ in }
    override func measure(_ p: Proposal) -> CGSize { CGSize(width: p.width ?? 10, height: p.height ?? 10) }
    override func paint(in context: CGContext) { var graphics = GraphicsContext(context); renderer(&graphics, size) }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
}
public struct Canvas: LeafView {
    let renderer: (inout GraphicsContext, CGSize) -> Void
    public init(opaque: Bool = false, renderer: @escaping (inout GraphicsContext, CGSize) -> Void) { self.renderer = renderer }
    func makeBox(_ host: HostView) -> CanvasBox { CanvasBox(host) }
    func update(_ box: CanvasBox, _ env: EnvironmentValues) { box.renderer = renderer; box.repaint() }
}
