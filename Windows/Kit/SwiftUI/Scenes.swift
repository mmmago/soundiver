import Foundation
import SDPlatform
import WinSDK

// The app: its windows and its menus.

/// A window of the app, as it was declared.
@MainActor public struct SceneItem {
    let id: String, title: String, isSettings: Bool, content: AnyView
    var size: CGSize?, hidesTitle = false, resizability = WindowResizability.automatic, opensAtLaunch = false, keepsPlace = true, commands: [any Commands] = []
}
@MainActor @preconcurrency public protocol Scene { var _items: [SceneItem] { get } }
public struct SceneGroup: Scene { public let _items: [SceneItem] }
@MainActor @resultBuilder public struct SceneBuilder {
    public static func buildExpression<S: Scene>(_ scene: S) -> [SceneItem] { scene._items }
    public static func buildBlock(_ parts: [SceneItem]...) -> [SceneItem] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [SceneItem]?) -> [SceneItem] { part ?? [] }
    public static func buildEither(first: [SceneItem]) -> [SceneItem] { first }
    public static func buildEither(second: [SceneItem]) -> [SceneItem] { second }
    public static func buildFinalResult(_ parts: [SceneItem]) -> SceneGroup { SceneGroup(_items: parts) }
}
public struct Window<Content: View>: Scene {
    public let _items: [SceneItem]
    public init(_ title: LocalizedStringKey, id: String, @ViewBuilder content: @escaping () -> Content) { _items = [SceneItem(id: id, title: Text(title).plain, isSettings: false, content: AnyView(Later(make: content)))] }
}
public struct Settings<Content: View>: Scene {
    public let _items: [SceneItem]
    public init(@ViewBuilder content: @escaping () -> Content) { _items = [SceneItem(id: "settings", title: "Settings", isSettings: true, content: AnyView(Later(make: content)), resizability: .contentSize)] }
}
public struct WindowStyle: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), hiddenTitleBar = Self(id: 1), titleBar = Self(id: 0) }
public struct WindowResizability: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), contentMinSize = Self(id: 0), contentSize = Self(id: 1) }
public struct SceneRestorationBehavior: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), disabled = Self(id: 1) }
public struct SceneLaunchBehavior: Equatable, Sendable { let id: Int; public static let automatic = Self(id: 0), presented = Self(id: 1), suppressed = Self(id: 2) }
extension Scene {
    private func changed(_ change: (inout SceneItem) -> Void) -> SceneGroup { SceneGroup(_items: _items.map { var item = $0; change(&item); return item }) }
    public func defaultSize(width: CGFloat, height: CGFloat) -> some Scene { changed { $0.size = CGSize(width: width, height: height) } }
    public func windowStyle(_ style: WindowStyle) -> some Scene { changed { $0.hidesTitle = style == .hiddenTitleBar } }
    public func windowResizability(_ resizability: WindowResizability) -> some Scene { changed { $0.resizability = resizability } }
    public func restorationBehavior(_ behavior: SceneRestorationBehavior) -> some Scene { changed { $0.keepsPlace = behavior != .disabled } }
    public func defaultLaunchBehavior(_ behavior: SceneLaunchBehavior) -> some Scene { changed { $0.opensAtLaunch = behavior == .presented } }
    public func commands<C: Commands>(@CommandsBuilder content: () -> C) -> some Scene { let all = content(); return changed { $0.commands.append(all) } }
}

@MainActor @preconcurrency public protocol App {
    associatedtype Body: Scene
    @SceneBuilder var body: Body { get }
    init()
}
extension App {
    public static func main() {
        var given = CommandLine.arguments.dropFirst()
        // Opened by the one that is closing (`AppReopener`), whose number comes next: once it's gone, as any other.
        if given.first == "-reopen" {
            if let process = given.dropFirst().first.flatMap({ DWORD($0) }), let handle = OpenProcess(DWORD(SYNCHRONIZE), false, process) {
                WaitForSingleObject(handle, INFINITE)
                CloseHandle(handle)
            }
            given = given.dropFirst(2)
        }
        // Open only once, but with options: the tests open another one aside.
        if !given.contains(where: { $0.hasPrefix("-") }) {
            // As full paths: the other one isn't in the same folder.
            let files = given.map { URL(filePath: $0).standardizedFileURL.path }.filter { FileManager.default.fileExists(atPath: $0) }
            let isOpen = ((Bundle.main.bundleIdentifier ?? "Soundiver") + ".open").withWide { name in
                files.joined(separator: "\n").withWide { files in
                    sd_app_hand_over(name, files) { given in
                        let files = given.map { String(decodingCString: $0, as: UTF16.self) } ?? ""
                        MainActor.assumeIsolated { SceneHost.shared.reopen(files.split(separator: "\n").map { URL(filePath: String($0)) }) }
                    }
                }
            }
            if isOpen { return }
        }
        SceneHost.shared.run(Self())
    }
}
/// Reads the scenes of the app again when what they read changes.
private final class AppElement<A: App>: Element {
    private var app: A
    private let links = Links(A.self)
    init(_ app: A, _ host: HostView) { self.app = app; super.init(ElementContext(parent: nil, env: EnvironmentValues(), host: host)); links.connect(&self.app, self) }
    func read() -> [SceneItem] { tracked { app.body._items } }
    override func rebuild() { isDirty = false; links.connect(&app, self); SceneHost.shared.show(read()) }
}

// MARK: Commands

public struct CommandGroupPlacement: Hashable, Sendable { let id: String
    public static let appInfo = Self(id: "appInfo"), appSettings = Self(id: "appSettings"), newItem = Self(id: "newItem"), saveItem = Self(id: "saveItem"), undoRedo = Self(id: "undoRedo"), pasteboard = Self(id: "pasteboard"), textEditing = Self(id: "textEditing"), toolbar = Self(id: "toolbar"), sidebar = Self(id: "sidebar"), windowList = Self(id: "windowList"), help = Self(id: "help"), appTermination = Self(id: "appTermination")
}
/// What the commands add to the menus.
@MainActor public final class CommandList {
    enum Place { case replacing, before, after }
    var groups: [(placement: CommandGroupPlacement, place: Place, content: AnyView)] = [], menus: [(title: String, content: AnyView)] = []
    let element: Element
    init(_ element: Element) { self.element = element }
}
@MainActor @preconcurrency public protocol Commands { associatedtype Body: Commands; @CommandsBuilder var body: Body { get }; func _gather(_ list: CommandList) }
extension Commands { public func _gather(_ list: CommandList) { var own = self; Links(Self.self).connect(&own, list.element); own.body._gather(list) } }
extension Never: Commands { public func _gather(_ list: CommandList) {} }
public struct CommandParts: Commands { let parts: [any Commands]; public var body: Never { return fatalError() }; public func _gather(_ list: CommandList) { for part in parts { part._gather(list) } } }
@MainActor @resultBuilder public struct CommandsBuilder {
    public static func buildExpression<C: Commands>(_ commands: C) -> CommandParts { CommandParts(parts: [commands]) }
    public static func buildBlock(_ parts: CommandParts...) -> CommandParts { CommandParts(parts: parts.flatMap(\.parts)) }
    public static func buildOptional(_ part: CommandParts?) -> CommandParts { part ?? CommandParts(parts: []) }
    public static func buildEither(first: CommandParts) -> CommandParts { first }
    public static func buildEither(second: CommandParts) -> CommandParts { second }
}
public struct CommandGroup<Content: View>: Commands {
    let placement: CommandGroupPlacement, place: CommandList.Place, content: Content
    public init(replacing group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { placement = group; place = .replacing; content = addition() }
    public init(before group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { placement = group; place = .before; content = addition() }
    public init(after group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { placement = group; place = .after; content = addition() }
    public var body: Never { return fatalError() }
    public func _gather(_ list: CommandList) { list.groups.append((placement, place, AnyView(content))) }
}
public struct CommandMenu<Content: View>: Commands {
    let title: String, content: Content
    public init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.title = Text(title).plain; self.content = content() }
    public var body: Never { return fatalError() }
    public func _gather(_ list: CommandList) { list.menus.append((title, AnyView(content))) }
}

/// Fills one of the menus of the app each time it opens.
private final class MenuFiller: NSObject, NSMenuDelegate {
    let fill: (NSMenu) -> Void
    init(_ fill: @escaping (NSMenu) -> Void) { self.fill = fill }
    func menuNeedsUpdate(_ menu: NSMenu) { menu.removeAllItems(); fill(menu) }
}

// MARK: Windows

@MainActor final class SceneHost {
    static let shared = SceneHost()
    private var element: Element?
    private let root = HostView(frame: .zero)
    private var items: [SceneItem] = []
    private var windows: [String: (window: NSWindow, host: HostView)] = [:]
    private var fillers: [MenuFiller] = []
    var openers: [ObjectIdentifier: (URL) -> Void] = [:]

    func run<A: App>(_ app: A) {
        _ = NSApplication.shared
        let element = AppElement(app, root)
        self.element = element
        items = element.read()
        makeMenus()
        NSApp.willTerminate = { [weak self] in self?.keepPlaces() }
        for (index, item) in items.enumerated() where index == 0 || item.opensAtLaunch { open(item.id) }
        if let first = items.first { NSApp.mainAppWindow = windows[first.id]?.window }
        openFiles(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }.map { URL(filePath: $0) })
        NSApp.run()
    }
    private func openFiles(_ files: [URL]) {
        guard !files.isEmpty else { return }
        Updates.after { [weak self] in for file in files { self?.openers.values.first?(file) } }
    }
    /// The app was opened again, maybe with files.
    func reopen(_ files: [URL]) {
        guard let first = items.first else { return }
        if files.isEmpty { open(first.id) } else { openFiles(files) }
    }
    func show(_ new: [SceneItem]) {
        items = new
        for item in new { if let open = windows[item.id] { open.host.show(item.content, env: EnvironmentValues()) } }
    }
    private func placeKey(_ id: String) -> String { "windowFrame.\(id)" }
    private func keepPlaces() { for (id, open) in windows { keepPlace(id, open.window) } }
    private func keepPlace(_ id: String, _ window: NSWindow) {
        guard items.first(where: { $0.id == id })?.keepsPlace == true, window.sd != nil, !sd_window_is_minimized(window.sd), !sd_window_is_maximized(window.sd) else { return }
        let f = sd_window_frame(window.sd)
        UserDefaults.standard.set([f.x, f.y, f.width, f.height].map { String(Int($0)) }.joined(separator: " "), forKey: placeKey(id))
    }

    func openSettings() { if let settings = items.first(where: \.isSettings) { open(settings.id) } }
    func open(_ id: String) {
        if let known = windows[id] { known.window.makeKeyAndOrderFront(nil); return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: item.size ?? CGSize(width: 900, height: 600)), styleMask: item.isSettings ? [.titled, .closable] : [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = item.title
        window.strip?.showsMenus = id == items.first?.id
        window.identifier = NSUserInterfaceItemIdentifier(id)
        let host = HostView(frame: .zero)
        window.contentView = host
        windows[id] = (window, host)
        host.show(item.content, env: EnvironmentValues())
        if item.hidesTitle, let strip = window.strip, !strip.showsMenus {
            strip.showsTitle = false
            _ = host.fit(.ideal)
            strip.isOver = host.ignoresTop
        }
        // The settings are as large as what is in them; another window goes from its least size to its largest one, and is first as large as it says.
        let isFixed = item.isSettings, hasMost = !isFixed && item.resizability == .contentSize
        func limit() {
            guard window.sd != nil else { return }
            let least = host.fit(isFixed ? .ideal : .least), size = CGSize(width: least.width.rounded(.up), height: least.height.rounded(.up))
            if hasMost { let most = host.fit(.most); if window.contentMaxSize != most { window.contentMaxSize = most } }
            if isFixed, window.contentMaxSize != size { window.contentMaxSize = CGSize(width: CGFloat.infinity, height: .infinity); window.contentMinSize = size; window.contentMaxSize = size; window.setContentSize(size) } else if !isFixed, window.contentMinSize != size { window.contentMinSize = size }
        }
        limit()
        host.laidOut = { Updates.after(limit) }
        if item.size == nil, !isFixed { window.setContentSize(host.fit(.ideal)) }
        let saved = (item.keepsPlace ? UserDefaults.standard.string(forKey: placeKey(id)) : nil)?.split(separator: " ").compactMap { Double($0) } ?? []
        let screen = CGRect(sd_screen_frame(window.sd))
        if saved.count == 4, !isFixed, screen.intersection(CGRect(x: saved[0], y: saved[1], width: saved[2], height: 32)).width > 100 { sd_window_set_frame(window.sd, SDRect(x: saved[0], y: saved[1], width: saved[2], height: saved[3])) } else {
            let f = sd_window_frame(window.sd)
            if f.width > screen.width || f.height > screen.height { window.setContentSize(CGSize(width: min(f.width, screen.width), height: min(f.height, screen.height) - window.stripHeight)) }
            window.center()
        }
        window.closed = { [weak self, weak window] in
            guard let self, let window else { return }
            keepPlace(id, window)
            windows[id] = nil
            // It's still in the event that closed it.
            Task { @MainActor in host.laidOut = {}; host.clear(); window.destroy() }
        }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Menus

    private func makeMenus() {
        let main = NSMenu(title: "Main")
        func add(_ title: String, _ fill: @escaping (NSMenu) -> Void) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title), filler = MenuFiller(fill)
            fillers.append(filler)
            menu.delegate = filler
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, isOn: Bool = true, _ action: @escaping () -> Void) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags; item.handler = action; item.isEnabled = isOn
            return item
        }
        add("Soundiver") { [unowned self] menu in
            fill(menu, .appInfo)
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(item("Settings…", ",") { [unowned self] in openSettings() })
            menu.addItem(.separator())
            menu.addItem(item("Quit Soundiver", "q") { NSApp.terminate(nil) })
        }
        add("File") { [unowned self] menu in
            fill(menu, .newItem)
            menu.addItem(.separator())
            menu.addItem(item("Close", "w") { NSApp.keyWindow?.performClose(nil) })
        }
        add("Edit") { [unowned self] menu in
            let text = NSApp.keyWindow?.firstResponder as? NSTextView, table = NSApp.keyWindow?.firstResponder as? NSTableView
            menu.addItem(item("Cut", "x", isOn: text != nil) { text?.cut(nil) })
            menu.addItem(item("Copy", "c", isOn: text != nil) { text?.copy(nil) })
            menu.addItem(item("Paste", "v", isOn: text != nil) { text?.paste(nil) })
            menu.addItem(item("Select All", "a", isOn: text != nil || table?.allowsMultipleSelection == true) { if let text { text.selectAll(nil) } else { table?.selectAll(nil) } })
            menu.addItem(.separator())
            fill(menu, .textEditing)
        }
        add("View") { [unowned self] menu in fill(menu, .toolbar) }
        for menu in commands().menus.map(\.title) { add(menu) { [unowned self] shown in commands().menus.first { $0.title == menu }.map { put($0.content, in: shown) } } }
        add("Window") { [unowned self] menu in
            menu.addItem(item("Minimize", "m") { NSApp.keyWindow?.miniaturize(nil) })
            menu.addItem(item("Zoom") { NSApp.keyWindow?.zoom(nil) })
            menu.addItem(.separator())
            for scene in items where !scene.isSettings { menu.addItem(item(scene.title) { [unowned self] in open(scene.id) }) }
        }
        NSApp.mainMenu = main
    }
    private func commands() -> CommandList {
        let list = CommandList(element!)
        for item in items { for commands in item.commands { commands._gather(list) } }
        return list
    }
    private func fill(_ menu: NSMenu, _ placement: CommandGroupPlacement) { for group in commands().groups where group.placement == placement { put(group.content, in: menu) } }
    private func put(_ content: AnyView, in menu: NSMenu) {
        guard let element else { return }
        // What its items do doesn't need the views they come from.
        MenuMaker(content, element, env: element.env).fill(menu)()
    }
}

struct IgnoredTop: Observing {
    let isTop: Bool
    func start(_ element: Element) { if isTop { element.host.ignoresTop = true } }
    func changed(from old: Self, _ memory: inout Void, _ element: Element) {}
    func ended(_ memory: Void) {}
}
struct Opening: Observing {
    let action: (URL) -> Void
    func start(_ element: Element) -> ObjectIdentifier { let id = ObjectIdentifier(element); SceneHost.shared.openers[id] = action; return id }
    func changed(from old: Self, _ memory: inout ObjectIdentifier, _ element: Element) { SceneHost.shared.openers[memory] = action }
    func ended(_ memory: ObjectIdentifier) { SceneHost.shared.openers[memory] = nil }
}
extension View { public func onOpenURL(perform action: @escaping (URL) -> Void) -> some View { observed(Opening(action: action)) } }
