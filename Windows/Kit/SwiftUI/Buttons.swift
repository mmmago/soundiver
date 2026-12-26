import Foundation
import SDPlatform

public struct ButtonRole: Equatable, Sendable { let id: Int; public static let destructive = Self(id: 1), cancel = Self(id: 2), confirm = Self(id: 3), close = Self(id: 4) }

@MainActor public struct ButtonStyleConfiguration {
    public struct Label: View { let content: AnyView; public var body: some View { content } }
    public let role: ButtonRole?, label: Label, isPressed: Bool
}
@MainActor @preconcurrency public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}
/// Any of them, for the environment.
struct AnyButtonStyle: Comparing, @unchecked Sendable {
    let style: Any, make: @MainActor (ButtonStyleConfiguration) -> AnyView, same: (AnyButtonStyle) -> Bool
    init<S: ButtonStyle>(_ style: S) { nonisolated(unsafe) let style = style; self.style = style; make = { AnyView(StyledButton(style: Held(style), configuration: $0)) }; same = { ($0.style as? S).map { Same.of(style, $0) } ?? false } }
    func isSame(as other: Self) -> Bool { same(other) }
}
struct StyledButton<S: ButtonStyle>: View { let style: Held<S>, configuration: ButtonStyleConfiguration; var body: some View { style.value.makeBody(configuration: configuration) } }

enum ControlKeys {
    struct Button: EnvironmentKey { static var defaultValue: AnyButtonStyle? { nil } }
    struct Shortcut: EnvironmentKey { static var defaultValue: KeyboardShortcut? { nil } }
    struct Submit: EnvironmentKey { static var defaultValue: (@MainActor () -> Void)? { nil } }
    struct Exit: EnvironmentKey { static var defaultValue: (@MainActor () -> Void)? { nil } }
    struct Form: EnvironmentKey { static var defaultValue: Bool { false } }
    struct Closing: EnvironmentKey { static var defaultValue: (@MainActor () -> Void)? { nil } }
}
extension EnvironmentValues {
    var buttonStyle: AnyButtonStyle? { get { self[ControlKeys.Button.self] } set { self[ControlKeys.Button.self] = newValue } }
    var shortcut: KeyboardShortcut? { get { self[ControlKeys.Shortcut.self] } set { self[ControlKeys.Shortcut.self] = newValue } }
    var submit: (@MainActor () -> Void)? { get { self[ControlKeys.Submit.self] } set { self[ControlKeys.Submit.self] = newValue } }
    var exitCommand: (@MainActor () -> Void)? { get { self[ControlKeys.Exit.self] } set { self[ControlKeys.Exit.self] = newValue } }
    /// In a form: labels at the left, controls at the right.
    var isForm: Bool { get { self[ControlKeys.Form.self] } set { self[ControlKeys.Form.self] = newValue } }
    /// Done before the action of any button: closes the alert it's in.
    var closing: (@MainActor () -> Void)? { get { self[ControlKeys.Closing.self] } set { self[ControlKeys.Closing.self] = newValue } }
}

public struct Button<Label: View>: View {
    let role: ButtonRole?, action: @MainActor () -> Void, label: Label
    @State private var isPressed = false
    @Environment(\.buttonStyle) private var style
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isMenu) private var isMenu
    @Environment(\.shortcut) private var shortcut
    @Environment(\.closing) private var closing
    public init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) { role = nil; self.action = action; self.label = label() }
    public init(role: ButtonRole?, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Label) { self.role = role; self.action = action; self.label = label() }
    private var perform: @MainActor () -> Void { let closing = closing, action = action; return { closing?(); action() } }
    private var usual: AnyButtonStyle { AnyButtonStyle(BorderedButtonStyle(isProminent: shortcut == .defaultAction)) }
    public var body: some View {
        if isMenu { MenuEntry(inside: label, kind: .action(perform), isEnabled: isEnabled, shortcut: shortcut) } else {
            (style ?? usual).make(ButtonStyleConfiguration(role: role, label: .init(content: AnyView(label)), isPressed: isPressed))
                .environment(\.shortcut, nil)
                .boxed(Pressing(isPressed: $isPressed, action: perform, isEnabled: isEnabled, shortcut: shortcut, role: role))
        }
    }
}
extension Button where Label == Text {
    public init(_ title: LocalizedStringKey, action: @escaping @MainActor () -> Void) { self.init(action: action) { Text(title) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, action: @escaping @MainActor () -> Void) { self.init(action: action) { Text(title) } }
    public init(_ title: LocalizedStringKey, role: ButtonRole?, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { Text(title) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, role: ButtonRole?, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { Text(title) } }
}
extension Button where Label == SoundiverKit.Label<Text, Image> {
    public init(_ title: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { SoundiverKit.Label(title, systemImage: systemImage) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) { self.init(role: role, action: action) { SoundiverKit.Label(title, systemImage: systemImage) } }
}
final class PressBox: ModifierBox {
    var isPressed: Binding<Bool>?, action: @MainActor () -> Void = {}, isEnabled = true, role: ButtonRole?
    override func recognizers(at p: CGPoint) -> [Recognizer] { isEnabled ? [PressRecognizer(self, changed: { [isPressed] in isPressed?.wrappedValue = $0 }, action: action)] : [] }
    override func removed() { host.shortcuts[ObjectIdentifier(self)] = nil }
}
struct Pressing: BoxModifier {
    let isPressed: Binding<Bool>, action: @MainActor () -> Void, isEnabled: Bool, shortcut: KeyboardShortcut?, role: ButtonRole?
    func make(_ host: HostView) -> PressBox { PressBox(host) }
    func apply(to box: PressBox, _ env: EnvironmentValues) {
        box.role = role; box.isPressed = isPressed; box.action = action; box.isEnabled = isEnabled
        box.host.shortcuts[ObjectIdentifier(box)] = isEnabled ? shortcut.map { ($0, action) } : nil
    }
}

public struct BorderedButtonStyle: ButtonStyle {
    var isProminent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var size
    @Environment(\.tint) private var tint
    nonisolated init(isProminent: Bool) { self.isProminent = isProminent }
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let height: CGFloat = switch size { case .mini: 16; case .small: 20; case .large, .extraLarge: 30; default: 24 }
        configuration.label
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .padding(.horizontal, height > 24 ? 16 : 10)
            .frame(minHeight: height)
            .background(isProminent ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 6))
            .overlay { if configuration.isPressed { RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.12)) } }
            .opacity(isEnabled ? 1 : 0.4)
    }
}
public struct BorderedProminentButtonStyle: ButtonStyle { public nonisolated init() {}; public func makeBody(configuration: Configuration) -> some View { StyledButton(style: Held(BorderedButtonStyle(isProminent: true)), configuration: configuration) } }
public struct PlainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1) }
}
public struct BorderlessButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label.foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary.opacity(0.85))).opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.6 : 1) }
}
public struct LinkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label.foregroundStyle(Color(nsColor: .linkColor)).opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.6 : 1).pointerStyle(.link) }
}
extension ButtonStyle where Self == BorderedButtonStyle { public static var bordered: Self { .init() }; public static var automatic: Self { .init() } }
extension ButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: Self { .init() } }
extension ButtonStyle where Self == PlainButtonStyle { public static var plain: Self { .init() } }
extension ButtonStyle where Self == BorderlessButtonStyle { public static var borderless: Self { .init() } }
extension ButtonStyle where Self == LinkButtonStyle { public static var link: Self { .init() } }
extension View {
    public func buttonStyle<S: ButtonStyle>(_ style: S) -> some View { environment(\.buttonStyle, AnyButtonStyle(style)) }
    public func onSubmit(_ action: @escaping @MainActor () -> Void) -> some View { environment(\.submit, action) }
    public func onExitCommand(perform action: (@MainActor () -> Void)?) -> some View { environment(\.exitCommand, action).boxed(Exiting(action: action)) }
}
/// Esc, where no field takes it.
final class ExitBox: ModifierBox { override func removed() { host.exits[ObjectIdentifier(self)] = nil } }
struct Exiting: BoxModifier { let action: (@MainActor () -> Void)?
    func make(_ host: HostView) -> ExitBox { ExitBox(host) }
    func apply(to box: ExitBox, _ env: EnvironmentValues) { box.host.exits[ObjectIdentifier(box)] = action.map { (box, $0) } }
}

// MARK: Shortcuts

public struct EventModifiers: OptionSet, Hashable, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let capsLock = Self(rawValue: 1), shift = Self(rawValue: 2), control = Self(rawValue: 4), option = Self(rawValue: 8), command = Self(rawValue: 16), numericPad = Self(rawValue: 32), all = Self(rawValue: 63)
    var flags: NSEvent.ModifierFlags { var f: NSEvent.ModifierFlags = []; if contains(.shift) { f.insert(.shift) }; if contains(.control) { f.insert(.control) }; if contains(.option) { f.insert(.option) }; if contains(.command) { f.insert(.command) }; return f }
}
public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character
    public init(_ character: Character) { self.character = character }
    public init(extendedGraphemeClusterLiteral c: Character) { character = c }
    public static let upArrow = Self("\u{F700}"), downArrow = Self("\u{F701}"), leftArrow = Self("\u{F702}"), rightArrow = Self("\u{F703}"), escape = Self("\u{1B}"), delete = Self("\u{8}"), deleteForward = Self("\u{F728}"), space = Self(" "), tab = Self("\t"), `return` = Self("\r")
}
public struct KeyboardShortcut: Hashable, Sendable {
    public struct Localization: Hashable, Sendable { public static let automatic = Self(), custom = Self(), withoutMirroring = Self() }
    public var key: KeyEquivalent, modifiers: EventModifiers
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command, localization: Localization = .automatic) { self.key = key; self.modifiers = modifiers }
    public static let defaultAction = Self(.return, modifiers: []), cancelAction = Self(.escape, modifiers: [])
    func matches(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if self == .cancelAction { return event.keyCode == 0x35 }
        if self == .defaultAction { return flags.isEmpty && (event.keyCode == 0x24 || event.keyCode == 0x4C) }
        return flags == modifiers.flags && event.charactersIgnoringModifiers?.lowercased() == String(key.character).lowercased()
    }
}
extension View {
    public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View { environment(\.shortcut, shortcut) }
    public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { environment(\.shortcut, KeyboardShortcut(key, modifiers: modifiers)) }
}

// MARK: Menus

/// One line of a menu.
struct MenuEntry<Inside: View>: ContainerView {
    enum Kind { case action(@MainActor () -> Void), toggle(Bool, @MainActor () -> Void), group, header }
    let inside: Inside, kind: Kind, isEnabled: Bool, shortcut: KeyboardShortcut?
    func inner(_ env: EnvironmentValues) -> EnvironmentValues { var env = env; env.shortcut = nil; if case .group = kind {} else { env.isMenu = false }; return env }
    func makeBox(_ host: HostView) -> EntryBox { EntryBox(host) }
    func update(_ box: EntryBox, _ env: EnvironmentValues) {
        box.make = { [weak box] in
            guard let box else { return [] }
            if case .group = kind { return box.children.flatMap { $0.menuItems() } }
            let item = NSMenuItem(title: box.children.map(\.words).filter { !$0.isEmpty }.joined(separator: " "), action: nil, keyEquivalent: shortcut.map { String($0.key.character) } ?? "")
            if let shortcut { item.keyEquivalentModifierMask = shortcut.modifiers.flags }
            item.image = box.children.lazy.compactMap(\.picture).first
            item.isEnabled = isEnabled
            switch kind {
            case .action(let action): item.handler = action
            case .toggle(let isOn, let action): item.state = isOn ? .on : .off; item.handler = action
            default: break
            }
            return [item]
        }
    }
}
final class EntryBox: Box { var make: () -> [NSMenuItem] = { [] }; override func menuItems() -> [NSMenuItem] { make() } }

/// What makes the items of a menu when it opens, from views that live as long as it's open.
@MainActor struct MenuMaker {
    let fill: (NSMenu) -> () -> Void
    init<V: View>(_ content: V, _ element: Element, env: EnvironmentValues) {
        fill = { [weak element] menu in
            guard let element else { return {} }
            var env = env
            env.isMenu = true; env.shortcut = nil; env.hidesLabels = false; env.isForm = false
            let made = V._make(content, in: ElementContext(parent: DetachedElement(element, env), env: env, host: element.host))
            for item in made.boxes.flatMap({ $0.menuItems() }) { menu.addItem(item) }
            return { made.unmount() }
        }
    }
    /// Shows it, `place` being in the host.
    func show(in host: HostView, at place: CGPoint) {
        let menu = NSMenu(), end = fill(menu)
        menu.popUp(positioning: nil, at: place, in: host)
        end()
    }
}
/// Over views whose boxes go nowhere.
final class DetachedElement: Element {
    init(_ element: Element, _ env: EnvironmentValues) { super.init(ElementContext(parent: element, env: env, host: element.host)) }
    override func boxesChanged() {}
}

public struct Menu<Label: View, Content: View>: View {
    let content: Content, label: Label
    @Environment(\.isMenu) private var isMenu
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.menuStyle) private var style
    @Environment(\.buttonStyle) private var buttonStyle
    @Environment(\.showsMenuIndicator) private var showsIndicator
    @State private var isPressed = false
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.content = content(); self.label = label() }
    public var body: some View {
        if isMenu { Submenu(label: label, content: content, isEnabled: isEnabled) } else {
            MenuButton(inside: shown, content: content, isEnabled: isEnabled)
        }
    }
    private var shown: AnyView {
        if style == .borderless { return AnyView(HStack(spacing: 4) { label; if showsIndicator { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary) } }.opacity(isEnabled ? 1 : 0.45)) }
        let usual = AnyButtonStyle(BorderedButtonStyle())
        // With a style of button, the label is all there is.
        if let buttonStyle { return buttonStyle.make(.init(role: nil, label: .init(content: AnyView(label)), isPressed: false)) }
        return usual.make(.init(role: nil, label: .init(content: AnyView(HStack(spacing: 6) { label; if showsIndicator { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) } })), isPressed: false))
    }
}
extension Menu where Label == Text {
    public init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(content: content) { Text(title) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { self.init(content: content) { Text(title) } }
}
extension Menu where Label == SoundiverKit.Label<Text, Image> {
    public init(_ title: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) { self.init(content: content) { SoundiverKit.Label(title, systemImage: systemImage) } }
}
/// Opens under its label.
struct MenuButton<Inside: View, Content: View>: PrimitiveView {
    let inside: Inside, content: Content, isEnabled: Bool
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { MenuButtonElement(self, context) }
}
final class MenuButtonElement<Inside: View, Content: View>: ViewElement<MenuButton<Inside, Content>> {
    private let box: MenuButtonBox
    private var child: ViewElement<Inside>!
    override init(_ view: MenuButton<Inside, Content>, _ context: ElementContext) {
        box = MenuButtonBox(context.host)
        super.init(view, context)
        child = Inside._make(view.inside, in: self.context())
        box.setChildren(child.boxes)
        box.open = { [unowned self] in
            guard self.view.isEnabled else { return }
            MenuMaker(self.view.content, self, env: env).show(in: host, at: box.toHost(CGPoint(x: 0, y: box.size.height + 3)))
        }
    }
    override var boxes: [Box] { [box] }
    override func boxesChanged() { if let child { box.setChildren(child.boxes) } }
    override func update(_ new: MenuButton<Inside, Content>, _ env: EnvironmentValues) { super.update(new, env); child.update(new.inside, env) }
    override func unmount() { super.unmount(); child.unmount(); box.removed() }
}
final class MenuButtonBox: Box {
    var open: () -> Void = {}
    override func measure(_ p: Proposal) -> CGSize { children.first?.fit(p) ?? .zero }
    override func shows(_ p: CGPoint) -> Bool { bounds.contains(p) }
    // Once the event is over: a menu has a loop of its own.
    override func recognizers(at p: CGPoint) -> [Recognizer] { [TrackRecognizer(self) { [open] _, phase in if phase == .began { Task { @MainActor in open() } } }] }
}
struct Submenu<Label: View, Content: View>: PrimitiveView {
    let label: Label, content: Content, isEnabled: Bool
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { SubmenuElement(self, context) }
}
final class SubmenuElement<Label: View, Content: View>: ViewElement<Submenu<Label, Content>> {
    private let box: EntryBox
    private var label: ViewElement<Label>!, content: ViewElement<Content>!
    override init(_ view: Submenu<Label, Content>, _ context: ElementContext) {
        box = EntryBox(context.host)
        super.init(view, context)
        var env = env; env.isMenu = false
        label = Label._make(view.label, in: self.context(env)); content = Content._make(view.content, in: self.context())
        box.make = { [unowned self] in
            let item = NSMenuItem(title: label.boxes.map(\.words).filter { !$0.isEmpty }.joined(separator: " "), action: nil, keyEquivalent: ""), menu = NSMenu()
            item.image = label.boxes.lazy.compactMap(\.picture).first
            item.isEnabled = self.view.isEnabled
            for one in content.boxes.flatMap({ $0.menuItems() }) { menu.addItem(one) }
            item.submenu = menu
            return [item]
        }
    }
    override var boxes: [Box] { [box] }
    override func boxesChanged() {}
    override func unmount() { super.unmount(); label.unmount(); content.unmount() }
}
public struct MenuStyle: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), button = Self(id: 0), borderlessButton = Self(id: 1); static let borderless = Self(id: 1) }
struct MenuStyleKey: EnvironmentKey { static var defaultValue: MenuStyle { .automatic } }
struct MenuIndicatorKey: EnvironmentKey { static var defaultValue: Bool { true } }
extension EnvironmentValues {
    var menuStyle: MenuStyle { get { self[MenuStyleKey.self] } set { self[MenuStyleKey.self] = newValue } }
    var showsMenuIndicator: Bool { get { self[MenuIndicatorKey.self] } set { self[MenuIndicatorKey.self] = newValue } }
}
extension View {
    public func menuStyle(_ style: MenuStyle) -> some View { environment(\.menuStyle, style) }
    public func menuIndicator(_ visibility: Visibility) -> some View { environment(\.showsMenuIndicator, visibility != .hidden) }
    public func contextMenu<M: View>(@ViewBuilder menuItems: () -> M) -> some View { ContextMenu(content: self, menu: menuItems()) }
}
struct ContextMenu<Content: View, M: View>: PrimitiveView {
    let content: Content, menu: M
    func makeElement(_ context: ElementContext) -> ViewElement<Self> { ContextMenuElement(self, context) }
}
final class ContextMenuBox: ModifierBox, MenuOwner {
    var make: ((NSMenu) -> () -> Void)?
    func contextMenu(at p: CGPoint) -> NSMenu? {
        guard let make else { return nil }
        let menu = NSMenu(), end = make(menu)
        guard menu.numberOfItems > 0 else { end(); return nil }
        // Its views stay until something was chosen.
        Task { @MainActor in end() }
        return menu
    }
}
final class ContextMenuElement<Content: View, M: View>: ViewElement<ContextMenu<Content, M>> {
    private var child: ViewElement<Content>!, wrappers: [(inner: Box, outer: ContextMenuBox)] = []
    override init(_ view: ContextMenu<Content, M>, _ context: ElementContext) { super.init(view, context); child = Content._make(view.content, in: self.context()); wrap() }
    override var boxes: [Box] { wrappers.map(\.outer) }
    private func wrap() {
        wrappers = child.boxes.map { box in
            if let known = wrappers.first(where: { $0.inner === box }) { return known }
            let outer = ContextMenuBox(host)
            outer.setChildren([box])
            outer.make = { [unowned self] in MenuMaker(self.view.menu, self, env: env).fill($0) }
            return (box, outer)
        }
    }
    override func boxesChanged() { wrap(); super.boxesChanged() }
    override func update(_ new: ContextMenu<Content, M>, _ env: EnvironmentValues) { super.update(new, env); child.update(new.content, env) }
    override func unmount() { super.unmount(); child.unmount() }
}
