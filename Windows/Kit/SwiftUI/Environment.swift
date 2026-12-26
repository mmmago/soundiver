import Foundation

public protocol EnvironmentKey { associatedtype Value; static var defaultValue: Value { get } }

public struct EnvironmentValues: @unchecked Sendable {
    private final class Storage { var values: [ObjectIdentifier: Any]; init(_ values: [ObjectIdentifier: Any]) { self.values = values } }
    private var storage = Storage([:])
    public init() {}
    /// The very same ones: nothing was set since.
    func isSame(as other: EnvironmentValues) -> Bool { storage === other.storage }
    public subscript<K: EnvironmentKey>(key: K.Type) -> K.Value {
        get { storage.values[ObjectIdentifier(key)] as? K.Value ?? K.defaultValue }
        set { if !isKnownUniquelyReferenced(&storage) { storage = Storage(storage.values) }; storage.values[ObjectIdentifier(key)] = newValue }
    }
}

@propertyWrapper public struct Environment<Value>: LinkedProperty {
    final class Storage: EnvironmentReading {
        let path: KeyPath<EnvironmentValues, Value>
        nonisolated(unsafe) var value: Value
        init(_ path: KeyPath<EnvironmentValues, Value>, _ env: EnvironmentValues) { self.path = path; value = env[keyPath: path] }
        func read(_ env: EnvironmentValues) -> Bool {
            let new = env[keyPath: path]
            if Same.of(value, new) { return false }
            value = new
            return true
        }
    }
    private let path: KeyPath<EnvironmentValues, Value>
    private var storage: Storage?
    public init(_ path: KeyPath<EnvironmentValues, Value>) { self.path = path }
    public var wrappedValue: Value { storage?.value ?? EnvironmentValues()[keyPath: path] }
    static func link(_ place: UnsafeMutableRawPointer, storage: AnyObject?, element: Element) -> AnyObject {
        let p = place.assumingMemoryBound(to: Self.self), known = storage as? Storage, storage = known ?? Storage(p.pointee.path, element.env)
        if known != nil { _ = storage.read(element.env) }
        p.pointee.storage = storage
        return storage
    }
}
extension Environment: @unchecked Sendable {}

public enum ColorScheme: Hashable, Sendable, CaseIterable { case light, dark }
public enum ControlSize: Hashable, Sendable, CaseIterable { case mini, small, regular, large, extraLarge }
public enum LayoutDirection: Hashable, Sendable { case leftToRight, rightToLeft }
public struct BackgroundProminence: Hashable, Sendable { let isIncreased: Bool; public static let standard = Self(isIncreased: false), increased = Self(isIncreased: true) }
public enum ScenePhase: Sendable { case background, inactive, active }

enum EnvironmentKeys {
    struct Enabled: EnvironmentKey { static var defaultValue: Bool { true } }
    struct Scheme: EnvironmentKey { static var defaultValue: ColorScheme { .dark } }
    struct Scale: EnvironmentKey { static var defaultValue: CGFloat { 1 } }
    struct Tint: EnvironmentKey { static var defaultValue: Fill? { nil } }
    struct Foreground: EnvironmentKey { static var defaultValue: Fill? { nil } }
    struct Fonts: EnvironmentKey { static var defaultValue: Font? { nil } }
    struct Size: EnvironmentKey { static var defaultValue: ControlSize { .regular } }
    struct Lines: EnvironmentKey { static var defaultValue: Int? { nil } }
    struct Truncation: EnvironmentKey { static var defaultValue: Text.TruncationMode { .tail } }
    struct Alignment: EnvironmentKey { static var defaultValue: TextAlignment { .leading } }
    struct Prominence: EnvironmentKey { static var defaultValue: BackgroundProminence { .standard } }
    struct ReduceMotion: EnvironmentKey { static var defaultValue: Bool { false } }
    struct Menu: EnvironmentKey { static var defaultValue: Bool { false } }
    struct ImageScale: EnvironmentKey { static var defaultValue: Image.Scale { .medium } }
    struct OpenWindow: EnvironmentKey { static var defaultValue: OpenWindowAction { OpenWindowAction() } }
    struct OpenSettings: EnvironmentKey { static var defaultValue: OpenSettingsAction { OpenSettingsAction() } }
    struct OpenURL: EnvironmentKey { static var defaultValue: OpenURLAction { OpenURLAction() } }
    struct Dismiss: EnvironmentKey { static var defaultValue: DismissAction { DismissAction(body: nil) } }
    struct Labels: EnvironmentKey { static var defaultValue: Bool { false } }
    struct FontChanges: EnvironmentKey { static var defaultValue: Font.Changes { .init() } }
    struct ScaleFactor: EnvironmentKey { static var defaultValue: CGFloat { 1 } }
    struct Spacing: EnvironmentKey { static var defaultValue: CGFloat { 0 } }
}

extension EnvironmentValues {
    public var isEnabled: Bool { get { self[EnvironmentKeys.Enabled.self] } set { self[EnvironmentKeys.Enabled.self] = newValue } }
    public var colorScheme: ColorScheme { get { self[EnvironmentKeys.Scheme.self] } set { self[EnvironmentKeys.Scheme.self] = newValue } }
    public var displayScale: CGFloat { get { self[EnvironmentKeys.Scale.self] } set { self[EnvironmentKeys.Scale.self] = newValue } }
    public var controlSize: ControlSize { get { self[EnvironmentKeys.Size.self] } set { self[EnvironmentKeys.Size.self] = newValue } }
    public var font: Font? { get { self[EnvironmentKeys.Fonts.self] } set { self[EnvironmentKeys.Fonts.self] = newValue } }
    public var lineLimit: Int? { get { self[EnvironmentKeys.Lines.self] } set { self[EnvironmentKeys.Lines.self] = newValue } }
    public var truncationMode: Text.TruncationMode { get { self[EnvironmentKeys.Truncation.self] } set { self[EnvironmentKeys.Truncation.self] = newValue } }
    public var multilineTextAlignment: TextAlignment { get { self[EnvironmentKeys.Alignment.self] } set { self[EnvironmentKeys.Alignment.self] = newValue } }
    public var backgroundProminence: BackgroundProminence { get { self[EnvironmentKeys.Prominence.self] } set { self[EnvironmentKeys.Prominence.self] = newValue } }
    public var accessibilityReduceMotion: Bool { get { self[EnvironmentKeys.ReduceMotion.self] } set { self[EnvironmentKeys.ReduceMotion.self] = newValue } }
    public var imageScale: Image.Scale { get { self[EnvironmentKeys.ImageScale.self] } set { self[EnvironmentKeys.ImageScale.self] = newValue } }
    public var openWindow: OpenWindowAction { get { self[EnvironmentKeys.OpenWindow.self] } set { self[EnvironmentKeys.OpenWindow.self] = newValue } }
    public var openSettings: OpenSettingsAction { get { self[EnvironmentKeys.OpenSettings.self] } set { self[EnvironmentKeys.OpenSettings.self] = newValue } }
    public var openURL: OpenURLAction { get { self[EnvironmentKeys.OpenURL.self] } set { self[EnvironmentKeys.OpenURL.self] = newValue } }
    public var dismiss: DismissAction { get { self[EnvironmentKeys.Dismiss.self] } set { self[EnvironmentKeys.Dismiss.self] = newValue } }
    public var minimumScaleFactor: CGFloat { get { self[EnvironmentKeys.ScaleFactor.self] } set { self[EnvironmentKeys.ScaleFactor.self] = newValue } }
    public var lineSpacing: CGFloat { get { self[EnvironmentKeys.Spacing.self] } set { self[EnvironmentKeys.Spacing.self] = newValue } }
    var tint: Fill? { get { self[EnvironmentKeys.Tint.self] } set { self[EnvironmentKeys.Tint.self] = newValue } }
    var foreground: Fill? { get { self[EnvironmentKeys.Foreground.self] } set { self[EnvironmentKeys.Foreground.self] = newValue } }
    /// Its content makes a menu, not a picture.
    var isMenu: Bool { get { self[EnvironmentKeys.Menu.self] } set { self[EnvironmentKeys.Menu.self] = newValue } }
    var hidesLabels: Bool { get { self[EnvironmentKeys.Labels.self] } set { self[EnvironmentKeys.Labels.self] = newValue } }
    var fontChanges: Font.Changes { get { self[EnvironmentKeys.FontChanges.self] } set { self[EnvironmentKeys.FontChanges.self] = newValue } }
}

@MainActor public struct OpenWindowAction: Sendable { nonisolated init() {}; public func callAsFunction(id: String) { SceneHost.shared.open(id) } }
@MainActor public struct OpenSettingsAction: Sendable { nonisolated init() {}; public func callAsFunction() { SceneHost.shared.openSettings() } }
@MainActor public struct OpenURLAction: Sendable { nonisolated init() {}; public func callAsFunction(_ url: URL) { NSWorkspace.shared.open(url) } }
@MainActor public struct DismissAction: Sendable { let body: (@MainActor @Sendable () -> Void)?; nonisolated init(body: (@MainActor @Sendable () -> Void)?) { self.body = body }; public func callAsFunction() { body?() } }
