import Foundation
import SDPlatform

// MARK: Label

public struct LabelStyle: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), iconOnly = Self(id: 1), titleOnly = Self(id: 2), titleAndIcon = Self(id: 3) }
struct LabelStyleKey: EnvironmentKey { static var defaultValue: LabelStyle { .automatic } }
extension EnvironmentValues { var labelStyle: LabelStyle { get { self[LabelStyleKey.self] } set { self[LabelStyleKey.self] = newValue } } }
public struct Label<Title: View, Icon: View>: View {
    let title: Title, icon: Icon
    @Environment(\.labelStyle) private var style
    public init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) { self.title = title(); self.icon = icon() }
    public var body: some View {
        switch style {
        case .iconOnly: icon
        case .titleOnly: title
        case .unavailable: VStack(spacing: 10) { icon.font(.system(size: 34)).foregroundStyle(.secondary); title }
        default: HStack(spacing: 6) { icon; title }
        }
    }
}
extension Label where Title == Text, Icon == Image {
    public init(_ title: LocalizedStringKey, systemImage name: String) { self.init { Text(title) } icon: { Image(systemName: name) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage name: String) { self.init { Text(title) } icon: { Image(systemName: name) } }
}
extension View { public func labelStyle(_ style: LabelStyle) -> some View { environment(\.labelStyle, style) } }

// MARK: A label and its control

/// The first one as it is, what follows explains it.
struct Explained: Arrangement {
    var axis: Axis? { .vertical }
    private let stack = Stack(direction: .vertical, horizontal: .leading, vertical: .center, spacing: 3)
    func size(_ boxes: [Box], _ p: Proposal) -> CGSize { stack.size(boxes, p) }
    func place(_ boxes: [Box], in size: CGSize, _ p: Proposal) { stack.place(boxes, in: size, p) }
}
final class ExplainedBox: Box {
    private let arrangement = Explained()
    override func setChildren(_ new: [Box]) { super.setChildren(new); for (i, box) in new.enumerated() { box.subtitle(i > 0) } }
    override func measure(_ p: Proposal) -> CGSize { arrangement.size(children, p) }
    override func arrange(_ p: Proposal) { arrangement.place(children, in: size, p) }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { children.first?.baseline(last: false, at: Proposal(width: p.width)) }
}
struct ExplainedLabel<Inside: View>: ContainerView {
    let inside: Inside
    func makeBox(_ host: HostView) -> ExplainedBox { ExplainedBox(host) }
    func update(_ box: ExplainedBox, _ env: EnvironmentValues) {}
}
public struct LabeledContent<Label: View, Content: View>: View {
    let label: Label, content: Content
    @Environment(\.isForm) private var isForm
    @Environment(\.hidesLabels) private var hidesLabels
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.content = content(); self.label = label() }
    public var body: some View {
        if hidesLabels { content } else if isForm {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                ExplainedLabel(inside: label).environment(\.isForm, false).frame(maxWidth: .infinity, alignment: .leading)
                HStack { content }.environment(\.isForm, false).layoutPriority(1)
            }
        } else { HStack { label; content } }
    }
}
extension LabeledContent where Label == Text {
    public init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(content: content) { Text(title) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { self.init(content: content) { Text(title) } }
}
extension LabeledContent where Label == Text, Content == Text {
    @_disfavoredOverload public init<A: StringProtocol, B: StringProtocol>(_ title: A, value: B) { self.init { Text(value) } label: { Text(title) } }
}

// MARK: Toggle

@MainActor public struct ToggleStyleConfiguration {
    public struct Label: View { let content: AnyView; public var body: some View { content } }
    public let label: Label
    @Binding public var isOn: Bool
}
@MainActor @preconcurrency public protocol ToggleStyle { associatedtype Body: View; typealias Configuration = ToggleStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
struct AnyToggleStyle: Comparing, @unchecked Sendable {
    let style: Any, make: @MainActor (ToggleStyleConfiguration) -> AnyView, same: (AnyToggleStyle) -> Bool
    init<S: ToggleStyle>(_ style: S) { nonisolated(unsafe) let style = style; self.style = style; make = { AnyView(StyledToggle(style: Held(style), configuration: $0)) }; same = { ($0.style as? S).map { Same.of(style, $0) } ?? false } }
    func isSame(as other: Self) -> Bool { same(other) }
}
struct StyledToggle<S: ToggleStyle>: View { let style: Held<S>, configuration: ToggleStyleConfiguration; var body: some View { style.value.makeBody(configuration: configuration) } }
struct ToggleStyleKey: EnvironmentKey { static var defaultValue: AnyToggleStyle? { nil } }
extension EnvironmentValues { var toggleStyle: AnyToggleStyle? { get { self[ToggleStyleKey.self] } set { self[ToggleStyleKey.self] = newValue } } }
public struct Toggle<Label: View>: View {
    @Binding var isOn: Bool
    let label: Label
    @Environment(\.isMenu) private var isMenu
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.toggleStyle) private var style
    @Environment(\.isForm) private var isForm
    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) { _isOn = isOn; self.label = label() }
    public var body: some View {
        if isMenu { MenuEntry(inside: label, kind: .toggle(isOn) { isOn.toggle() }, isEnabled: isEnabled, shortcut: nil) } else {
            (style ?? (isForm ? AnyToggleStyle(SwitchToggleStyle()) : AnyToggleStyle(CheckboxToggleStyle()))).make(ToggleStyleConfiguration(label: .init(content: AnyView(label)), isOn: $isOn))
        }
    }
}
extension Toggle where Label == Text {
    public init(_ title: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
}
public struct CheckboxToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.hidesLabels) private var hidesLabels
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                    .overlay { if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white) } }
                    .frame(width: 14, height: 14)
                if !hidesLabels { configuration.label }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
public struct SwitchToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            Button { withAnimation(.easeOut(duration: 0.15)) { configuration.isOn.toggle() } } label: {
                Capsule()
                    .fill(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .frame(width: 32, height: 18)
                    .overlay { Circle().fill(.white).frame(width: 14, height: 14).offset(x: configuration.isOn ? 7 : -7) }
            }
            .buttonStyle(.plain)
        } label: { configuration.label }
    }
}
extension ToggleStyle where Self == CheckboxToggleStyle { public static var checkbox: Self { .init() }; public static var automatic: Self { .init() } }
extension ToggleStyle where Self == SwitchToggleStyle { public static var `switch`: Self { .init() } }
extension View { public func toggleStyle<S: ToggleStyle>(_ style: S) -> some View { environment(\.toggleStyle, AnyToggleStyle(style)) } }

// MARK: Picker

public struct PickerStyle: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), menu = Self(id: 0), inline = Self(id: 1), segmented = Self(id: 2), radioGroup = Self(id: 3) }
struct PickerStyleKey: EnvironmentKey { static var defaultValue: PickerStyle { .automatic } }
extension EnvironmentValues { var pickerStyle: PickerStyle { get { self[PickerStyleKey.self] } set { self[PickerStyleKey.self] = newValue } } }
extension View { public func pickerStyle(_ style: PickerStyle) -> some View { environment(\.pickerStyle, style) } }
public struct Picker<Label: View, Value: Hashable, Content: View>: View {
    @Binding var selection: Value
    let label: Label, content: Content
    @Environment(\.pickerStyle) private var style
    @Environment(\.isMenu) private var isMenu
    @Environment(\.isEnabled) private var isEnabled
    public init(selection: Binding<Value>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { _selection = selection; self.content = content(); self.label = label() }
    private var options: PickerOptions<Content> {
        let now = selection
        return PickerOptions(inside: content, style: style, isMenu: isMenu, isEnabled: isEnabled, now: AnyHashable(now), isChosen: { ($0.base as? Value) == now }, choose: { if let new = $0.base as? Value { selection = new } })
    }
    public var body: some View {
        if isMenu { if style == .inline { options } else { Submenu(label: label, content: options, isEnabled: isEnabled) } } else { LabeledContent { options } label: { label } }
    }
}
extension Picker where Label == Text {
    public init(_ title: LocalizedStringKey, selection: Binding<Value>, @ViewBuilder content: () -> Content) { self.init(selection: selection, content: content) { Text(title) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, selection: Binding<Value>, @ViewBuilder content: () -> Content) { self.init(selection: selection, content: content) { Text(title) } }
}
struct PickerOptions<Inside: View>: ContainerView {
    let inside: Inside, style: PickerStyle, isMenu: Bool, isEnabled: Bool, now: AnyHashable, isChosen: (AnyHashable) -> Bool, choose: (AnyHashable) -> Void
    func inner(_ env: EnvironmentValues) -> EnvironmentValues { var env = env; env.isMenu = false; env.isForm = false; return env }
    func makeBox(_ host: HostView) -> PickerBox { PickerBox(host) }
    func update(_ box: PickerBox, _ env: EnvironmentValues) {
        let changes = box.style != style
        box.style = style; box.isEnabled = isEnabled; box.isChosen = isChosen; box.choose = choose; box.tint = env.tint
        if changes || box.now != now { box.now = now; box.invalidate() }
        box.repaint()
    }
}
final class PickerBox: Box {
    var style = PickerStyle.menu, isEnabled = true, now: AnyHashable?, isChosen: (AnyHashable) -> Bool = { _ in false }, choose: (AnyHashable) -> Void = { _ in }, tint: Fill?
    private var options: [Box] { children.flatMap { ($0.core as? SectionBox)?.content ?? [$0] }.filter { Self.tag($0) != nil } }
    /// In a `ForEach`, the id of what it shows is its tag when it has none.
    private static func tag(_ box: Box) -> AnyHashable? { box.trait(\.tag) ?? box.identity }
    private func isOn(_ box: Box) -> Bool { Self.tag(box).map(isChosen) ?? false }
    private let font = NSFont.systemFont(ofSize: 13)
    private var title: String { options.first(where: isOn)?.words ?? "" }
    override func measure(_ p: Proposal) -> CGSize {
        switch style {
        case .segmented: return CGSize(width: options.map { $0.words.size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 24 }.reduce(0, +).rounded(.up), height: 24)
        case .radioGroup, .inline: let sizes = options.map { $0.fit(Proposal(width: p.width.map { max(0, $0 - 20) })) }; return CGSize(width: 20 + (sizes.map(\.width).max() ?? 0), height: sizes.reduce(0) { $0 + $1.height } + 6 * CGFloat(max(0, sizes.count - 1)))
        default: return CGSize(width: ((options.map { $0.words.size(withAttributes: [.font: font]).width }.max() ?? 40) + 38).rounded(.up), height: 24)
        }
    }
    override func arrange(_ p: Proposal) {
        guard style == .radioGroup || style == .inline else { return }
        var y: CGFloat = 0
        for box in options { let q = Proposal(width: max(0, size.width - 20)); box.place(CGPoint(x: 20, y: y), q); y += box.size.height + 6 }
    }
    override func hides(_ child: Box) -> Bool { style != .radioGroup && style != .inline }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { style == .radioGroup || style == .inline ? options.first?.baseline(last: false, at: Proposal(width: p.width)) : 17 }
    override func baseline(last: Bool) -> CGFloat? { style == .radioGroup || style == .inline ? options.first?.baseline(last: false) : 17 }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func hit(_ p: CGPoint) -> Box? { bounds.contains(p) ? self : nil }
    override func paint(in context: CGContext) {
        let color = NSColor(sd: (tint ?? Fill(.accentColor)).sd)
        NSGraphicsContext.with(context, flipped: true) {
            switch style {
            case .segmented: let all = options; Segments.draw(all.map(\.words), selected: all.firstIndex(where: isOn) ?? -1, in: bounds, color: color, isEnabled: isEnabled)
            case .radioGroup, .inline:
                for box in options {
                    let dot = CGRect(x: 0, y: box.origin.y + min(box.size.height, 16) / 2 - 7, width: 14, height: 14), on = isOn(box)
                    (on ? color.withAlphaComponent(isEnabled ? 1 : 0.4) : NSColor.labelColor.withAlphaComponent(0.13)).setFill(); NSBezierPath(ovalIn: dot).fill()
                    if on { NSColor.white.setFill(); NSBezierPath(ovalIn: dot.insetBy(dx: 4.5, dy: 4.5)).fill() }
                    box.paintPlaced(in: context)
                }
            default:
                NSColor.labelColor.withAlphaComponent(0.1).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
                let ink = isEnabled ? NSColor.labelColor : .tertiaryLabelColor
                title.draw(at: CGPoint(x: 10, y: bounds.midY - font.lineHeight / 2), withAttributes: [.font: font, .foregroundColor: ink])
                NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?.show(in: CGRect(x: bounds.maxX - 21, y: bounds.midY - 6.5, width: 13, height: 13), color: ink)
            }
        }
    }
    override func recognizers(at p: CGPoint) -> [Recognizer] {
        guard isEnabled else { return [] }
        let all = options
        func pick(_ i: Int) { if all.indices.contains(i), let tag = Self.tag(all[i]), !isChosen(tag) { choose(tag) } }
        switch style {
        case .segmented: return [TrackRecognizer(self) { [bounds] p, phase in if phase == .began { pick(Int(p.x / max(1, bounds.width) * CGFloat(all.count))) } }]
        case .radioGroup, .inline: return [TapRecognizer(self, count: 1) { p in pick(all.lastIndex { p.y >= $0.origin.y - 3 } ?? 0) }]
        default: return [TrackRecognizer(self) { [weak self] _, phase in if phase == .began { Task { @MainActor in self?.open() } } }]
        }
    }
    private func open() {
        let menu = NSMenu()
        menu.minimumWidth = size.width
        for item in menuItems() { menu.addItem(item) }
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: toHost(CGPoint(x: -6, y: 0)), in: host)
    }
    override func menuItems() -> [NSMenuItem] {
        children.flatMap { child -> [NSMenuItem] in
            if let section = child.core as? SectionBox { return section.menuItems { items(for: $0) } }
            return items(for: child)
        }
    }
    private func items(for box: Box) -> [NSMenuItem] {
        guard let tag = Self.tag(box) else { return box.menuItems() }
        let item = NSMenuItem(title: box.words, action: nil, keyEquivalent: "")
        item.image = box.picture
        item.state = isChosen(tag) ? .on : .off
        item.isEnabled = isEnabled
        item.handler = { [choose] in choose(tag) }
        return [item]
    }
}

// MARK: Slider, stepper

final class SliderBox: Box {
    var part: CGFloat = 0, set: (CGFloat) -> Void = { _ in }, tint: Fill?, isEnabled = true
    override func measure(_ p: Proposal) -> CGSize { CGSize(width: p.width.map { $0.isFinite ? $0 : 200 } ?? 120, height: 20) }
    override func paint(in context: CGContext) {
        NSGraphicsContext.with(context, flipped: true) {
            let groove = CGRect(x: 2, y: bounds.midY - 2, width: bounds.width - 4, height: 4), x = 8 + (bounds.width - 16) * part
            NSColor.labelColor.withAlphaComponent(0.15).setFill(); NSBezierPath(roundedRect: groove, xRadius: 2, yRadius: 2).fill()
            NSColor(sd: (tint ?? Fill(.accentColor)).sd.faded(isEnabled ? 1 : 0.4)).setFill(); NSBezierPath(roundedRect: CGRect(x: 2, y: groove.minY, width: x - 2, height: 4), xRadius: 2, yRadius: 2).fill()
            NSColor(white: isEnabled ? 0.92 : 0.6, alpha: 1).setFill(); NSBezierPath(ovalIn: CGRect(x: x - 7, y: bounds.midY - 7, width: 14, height: 14)).fill()
        }
    }
    override func baseline(last: Bool) -> CGFloat? { 14.5 }
    override func baseline(last: Bool, at p: Proposal) -> CGFloat? { 14.5 }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    override func recognizers(at p: CGPoint) -> [Recognizer] { isEnabled ? [TrackRecognizer(self) { [weak self] p, phase in if phase != .ended, let self { set(min(1, max(0, (p.x - 8) / max(1, size.width - 16)))) } }] : [] }
}
struct SliderBar: LeafView {
    let part: CGFloat, set: (CGFloat) -> Void
    func makeBox(_ host: HostView) -> SliderBox { SliderBox(host) }
    func update(_ box: SliderBox, _ env: EnvironmentValues) { box.part = part; box.set = set; box.tint = env.tint; box.isEnabled = env.isEnabled; box.repaint() }
}
public struct Slider<Label: View>: View {
    let value: Binding<Double>, range: ClosedRange<Double>, step: Double?, label: Label
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in range: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label) { self.value = Binding { Double(value.wrappedValue) } set: { value.wrappedValue = V($0) }; self.range = Double(range.lowerBound)...Double(range.upperBound); step = nil; self.label = label() }
    public init<V: BinaryFloatingPoint>(value: Binding<V>, in range: ClosedRange<V> = 0...1, step: V, @ViewBuilder label: () -> Label) { self.value = Binding { Double(value.wrappedValue) } set: { value.wrappedValue = V($0) }; self.range = Double(range.lowerBound)...Double(range.upperBound); self.step = Double(step); self.label = label() }
    public var body: some View {
        let span = range.upperBound - range.lowerBound
        LabeledContent {
            SliderBar(part: CGFloat((value.wrappedValue - range.lowerBound) / span)) { part in
                var new = range.lowerBound + Double(part) * span
                if let step { new = range.lowerBound + ((new - range.lowerBound) / step).rounded() * step }
                value.wrappedValue = min(range.upperBound, new)
            }
        } label: { label }
    }
}
public struct Stepper<Label: View>: View {
    let up: () -> Void, down: () -> Void, canUp: Bool, canDown: Bool, label: Label
    public init<V: Strideable>(value: Binding<V>, in range: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label) {
        up = { value.wrappedValue = min(range.upperBound, value.wrappedValue.advanced(by: step)) }; down = { value.wrappedValue = max(range.lowerBound, value.wrappedValue.advanced(by: -step)) }
        canUp = value.wrappedValue < range.upperBound; canDown = value.wrappedValue > range.lowerBound; self.label = label()
    }
    public var body: some View {
        LabeledContent {
            VStack(spacing: 0) { arrow("chevron.up", canUp, up); Rectangle().fill(.separator).frame(height: 1); arrow("chevron.down", canDown, down) }
                .frame(width: 16, height: 23).background(.quaternary, in: .rect(cornerRadius: 5))
        } label: { label }
    }
    private func arrow(_ name: String, _ isOn: Bool, _ act: @escaping () -> Void) -> some View {
        Image(systemName: name).font(.system(size: 7.5, weight: .bold)).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect).opacity(isOn ? 1 : 0.35).boxed(Repeating(action: act, isOn: isOn))
    }
}
extension Stepper where Label == Text {
    public init<V: Strideable>(_ title: LocalizedStringKey, value: Binding<V>, in range: ClosedRange<V>, step: V.Stride = 1) { self.init(value: value, in: range, step: step) { Text(title) } }
}
/// Goes on while it's held.
final class RepeatBox: ModifierBox {
    var action: () -> Void = {}, isOn = true
    private var running: Task<Void, Never>?
    override func recognizers(at p: CGPoint) -> [Recognizer] {
        isOn ? [TrackRecognizer(self) { [weak self] _, phase in
            guard let self else { return }
            if phase == .ended { running?.cancel(); running = nil }
            guard phase == .began else { return }
            action()
            running = Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(400)); while !Task.isCancelled, let self, isOn { action(); try? await Task.sleep(for: .milliseconds(70)) } }
        }] : []
    }
}
struct Repeating: BoxModifier { let action: () -> Void, isOn: Bool
    func make(_ host: HostView) -> RepeatBox { RepeatBox(host) }
    func apply(to box: RepeatBox, _ env: EnvironmentValues) { box.action = action; box.isOn = isOn && env.isEnabled }
}

// MARK: Text fields

public struct TextFieldStyle: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), roundedBorder = Self(id: 0), squareBorder = Self(id: 0), plain = Self(id: 1) }
struct TextFieldStyleKey: EnvironmentKey { static var defaultValue: TextFieldStyle { .automatic } }
extension EnvironmentValues { var textFieldStyle: TextFieldStyle { get { self[TextFieldStyleKey.self] } set { self[TextFieldStyleKey.self] = newValue } } }
extension View {
    public func textFieldStyle(_ style: TextFieldStyle) -> some View { environment(\.textFieldStyle, style) }
    public func autocorrectionDisabled(_ isOff: Bool = true) -> some View { self }
}
struct FieldView: NSViewRepresentable {
    let prompt: String, text: String, changed: @MainActor (String) -> Void, ended: @MainActor () -> Void
    func makeNSView(context: Context) -> NSTextField { NSTextField(frame: .zero) }
    func updateNSView(_ field: NSTextField, context: Context) {
        let env = context.environment
        field.isRounded = env.textFieldStyle != .plain
        field.isBezeled = false
        field.inset = field.isRounded ? CGSize(width: 6, height: 3) : .zero
        if field.font?.sd != env.sdFont { field.font = NSFont(sd: env.sdFont) }
        field.placeholderString = prompt
        field.alignment = switch env.multilineTextAlignment { case .center: .center; case .trailing: .right; case .leading: .left }
        if let color = env.foreground ?? env.foregroundBase { field.textColor = color.color.ns } else { field.textColor = .labelColor }
        field.changed = changed
        field.submitted = { ended(); env.submit?() }
        field.focused = { if !$0 { ended() } }
        field.cancelled = env.exitCommand.map { exit in { exit(); return true } }
        if field.stringValue != text { field.stringValue = text }
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? { CGSize(width: p.width.map { $0.isFinite ? $0 : 400 } ?? 120, height: nsView.intrinsicContentSize.height) }
}
public struct TextField<Label: View>: View {
    let label: Label, prompt: String, text: String, set: @MainActor (String) -> Void, isLate: Bool
    /// What is typed, until it's read as a value.
    @State private var typed: String?
    @Environment(\.isForm) private var isForm
    public var body: some View {
        let field = FieldView(prompt: prompt, text: typed ?? text, changed: { if isLate { typed = $0 } else { set($0) } }, ended: { if let new = typed { set(new); typed = nil } })
        if isForm { LabeledContent { field } label: { label } } else { field }
    }
}
extension TextField where Label == Text {
    public init(_ title: LocalizedStringKey, text: Binding<String>) { self.init(Text(title), text) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, text: Binding<String>) { self.init(Text(title), text) }
    private init(_ title: Text, _ text: Binding<String>) { label = title; prompt = title.plain; self.text = text.wrappedValue; set = { text.wrappedValue = $0 }; isLate = false }
    public init<F: ParseableFormatStyle>(_ title: LocalizedStringKey, value: Binding<F.FormatInput>, format: F) where F.FormatOutput == String {
        label = Text(title); prompt = Text(title).plain; text = format.format(value.wrappedValue); isLate = true
        set = { if let new = try? format.parseStrategy.parse($0) { value.wrappedValue = new } }
    }
}

// MARK: Progress

@MainActor public struct ProgressViewStyleConfiguration { public let fractionCompleted: Double?; let title: AnyView?; public var label: AnyView? { title } }
@MainActor @preconcurrency public protocol ProgressViewStyle { associatedtype Body: View; typealias Configuration = ProgressViewStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> Body }
struct AnyProgressStyle: Comparing, @unchecked Sendable {
    let style: Any, make: @MainActor (ProgressViewStyleConfiguration) -> AnyView, same: (AnyProgressStyle) -> Bool
    init<S: ProgressViewStyle>(_ style: S) { nonisolated(unsafe) let style = style; self.style = style; make = { AnyView(StyledProgress(style: Held(style), configuration: $0)) }; same = { ($0.style as? S).map { Same.of(style, $0) } ?? false } }
    func isSame(as other: Self) -> Bool { same(other) }
}
struct StyledProgress<S: ProgressViewStyle>: View { let style: Held<S>, configuration: ProgressViewStyleConfiguration; var body: some View { style.value.makeBody(configuration: configuration) } }
struct ProgressStyleKey: EnvironmentKey { static var defaultValue: AnyProgressStyle? { nil } }
extension EnvironmentValues { var progressStyle: AnyProgressStyle? { get { self[ProgressStyleKey.self] } set { self[ProgressStyleKey.self] = newValue } } }
extension View { public func progressViewStyle<S: ProgressViewStyle>(_ style: S) -> some View { environment(\.progressStyle, AnyProgressStyle(style)) } }
public struct ProgressView: View {
    let fraction: Double?, title: Text?
    @Environment(\.progressStyle) private var style
    public init() { fraction = nil; title = nil }
    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1) { fraction = value.map { Double($0 / total) }; title = nil; isBar = true }
    public init(_ title: LocalizedStringKey) { fraction = nil; self.title = Text(title) }
    private var isBar = false
    public var body: some View {
        if let style { style.make(.init(fractionCompleted: fraction, title: title.map { AnyView($0) })) } else if isBar {
            GeometryReader { g in Capsule().fill(.tint).frame(width: max(4, g.size.width * min(1, max(0, fraction ?? 0)))) }.frame(height: 4).background(.quaternary, in: .capsule).padding(.vertical, 4)
        } else if let title { VStack(spacing: 8) { Spinner(); title } } else { Spinner() }
    }
}
final class SpinnerBox: Box {
    var side: CGFloat = 32 { didSet { if side != oldValue { invalidate() } } }
    override init(_ host: HostView) { super.init(host); host.everyFrame[ObjectIdentifier(self)] = { [weak self] in guard let self else { return false }; if isShown { repaint() }; return isShown } }
    override func removed() { host.everyFrame[ObjectIdentifier(self)] = nil }
    override func measure(_ p: Proposal) -> CGSize { CGSize(width: side, height: side) }
    override func paint(in context: CGContext) {
        let turn = Int(sd_time() * 10), color = NSColor.labelColor.resolved()
        for i in 0..<8 {
            let a = CGFloat(i) * .pi / 4, c = CGPoint(x: side / 2, y: side / 2), r = side / 2
            var line = PathElements(); line.move(CGPoint(x: c.x + cos(a) * r * 0.45, y: c.y + sin(a) * r * 0.45)); line.line(CGPoint(x: c.x + cos(a) * r * 0.85, y: c.y + sin(a) * r * 0.85))
            context.setLineCap(.round)
            context.stroke(line, width: side * 0.09, color: color.faded(0.15 + 0.6 * Double(7 - (turn - i + 800) % 8) / 7))
        }
    }
}
struct Spinner: LeafView {
    func makeBox(_ host: HostView) -> SpinnerBox { SpinnerBox(host) }
    func update(_ box: SpinnerBox, _ env: EnvironmentValues) { box.side = switch env.controlSize { case .mini: 10; case .small: 16; default: 28 } }
}

// MARK: The rest

public struct Link<Label: View>: View {
    let url: URL, label: Label
    public init(destination: URL, @ViewBuilder label: () -> Label) { url = destination; self.label = label() }
    public var body: some View { Button { NSWorkspace.shared.open(url) } label: { label } }
}
extension Link where Label == Text { public init(_ title: LocalizedStringKey, destination: URL) { self.init(destination: destination) { Text(title) } } }
/// Windows has its own way to share: the file is shown in its folder, from which it goes anywhere.
public struct ShareLink<Label: View>: View {
    let url: URL, label: Label
    public init(item: URL, @ViewBuilder label: () -> Label) { url = item; self.label = label() }
    public var body: some View { Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { label } }
}
extension ShareLink where Label == Text { public init(_ title: LocalizedStringKey, item: URL) { self.init(item: item) { Text(title) } } }

public struct ColorPicker: View {
    let title: Text
    @Binding var selection: Color
    public init(_ title: LocalizedStringKey, selection: Binding<Color>, supportsOpacity: Bool = true) { self.title = Text(title); _selection = selection }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, selection: Binding<Color>, supportsOpacity: Bool = true) { self.title = Text(title); _selection = selection }
    public var body: some View {
        LabeledContent {
            Button {
                Task { @MainActor in
                    var color = selection.resolved(dark: NSApp.effectiveAppearance.isDark)
                    if sd_choose_color(NSApp.keyWindow?.sd, &color) { selection = Color(nsColor: NSColor(sd: color)) }
                }
            } label: { RoundedRectangle(cornerRadius: 5).fill(selection).frame(width: 40, height: 20).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.25), lineWidth: 1) } }.buttonStyle(.plain)
        } label: { title }
    }
}

public struct DisclosureGroup<Label: View, Content: View>: View {
    @Binding var isExpanded: Bool
    let content: () -> Content, label: Label
    @Environment(\.rowIndent) private var indent
    public init(isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) { _isExpanded = isExpanded; self.content = content; self.label = label() }
    public var body: some View {
        HStack(spacing: 2) {
            Button { isExpanded.toggle() } label: { Image(systemName: isExpanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 12, height: 16).contentShape(.rect) }.buttonStyle(.plain)
            label
        }
        .padding(.leading, -8)
        if isExpanded { content().padding(.leading, 14).environment(\.rowIndent, indent + 1) }
    }
}
struct RowIndentKey: EnvironmentKey { static var defaultValue: Int { 0 } }
extension EnvironmentValues { var rowIndent: Int { get { self[RowIndentKey.self] } set { self[RowIndentKey.self] = newValue } } }

public struct ContentUnavailableView<Label: View, Description: View, Actions: View>: View {
    let label: Label, description: Description, actions: Actions
    public init(@ViewBuilder label: () -> Label, @ViewBuilder description: () -> Description = { EmptyView() }, @ViewBuilder actions: () -> Actions = { EmptyView() }) { self.label = label(); self.description = description(); self.actions = actions() }
    public var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 6) { label.environment(\.labelStyle, .unavailable).font(.title2.bold()); description.font(.callout).foregroundStyle(.secondary) }
            HStack { actions }
        }
        .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension LabelStyle { static let unavailable = Self(id: 4) }
extension ContentUnavailableView where Label == UnavailableLabel, Description == Text?, Actions == EmptyView {
    public init(_ title: LocalizedStringKey, systemImage: String, description: Text? = nil) { self.init { UnavailableLabel(title: Text(title), symbol: systemImage) } description: { description } actions: { EmptyView() } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, description: Text? = nil) { self.init { UnavailableLabel(title: Text(title), symbol: systemImage) } description: { description } actions: { EmptyView() } }
    public static func search(text: String) -> Self { Self(text.isEmpty ? "No Results" : "No Results for “\(text)”", systemImage: "magnifyingglass", description: Text("Check the spelling or try a new search.")) }
}
public struct UnavailableLabel: View { let title: Text, symbol: String
    public var body: some View { VStack(spacing: 10) { Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.secondary); title } }
}
