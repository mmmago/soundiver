import Foundation
import SDPlatform

extension URL {
    /// As Windows writes it.
    var windowsPath: String { withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } }?.replacing("/", with: "\\") ?? path }
}

public final class NSRunningApplication: Sendable {
    public let executableName: String
    init(_ name: String) { executableName = name }
    /// The app's file, in place of an identifier: "Pro Tools.exe". Apps are found by how it begins, since some have their version in it.
    public var bundleIdentifier: String? { executableName }
    public var localizedName: String? { (executableName as NSString).deletingPathExtension }
    public var executableURL: URL? { String(taking: executableName.withWide { sd_running_app_path($0) }).map { URL(filePath: $0) } }
    @discardableResult public func activate(options: Any? = nil) -> Bool { executableName.withWide { sd_activate_app($0) } }
    public static func runningApplications(withBundleIdentifier identifier: String) -> [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter { $0.executableName.isProgram(identifier) } }
}
extension String {
    /// Whether it's the name of that program's file, given by its beginning, whatever the case.
    public func isProgram(_ beginning: String) -> Bool { lowercased().hasPrefix(beginning.lowercased()) }
}

public final class NSWorkspace: @unchecked Sendable {
    public static let shared = NSWorkspace()
    public static let didMountNotification = Notification.Name("NSWorkspaceDidMount"), didUnmountNotification = Notification.Name("NSWorkspaceDidUnmount"), didRenameVolumeNotification = Notification.Name("NSWorkspaceDidRenameVolume")
    /// Once the last one of that name is closed. Windows doesn't say it: they're looked at every few seconds, from when somebody first asks for this name.
    public static let didTerminateApplicationNotification = { watchApps(); return Notification.Name("NSWorkspaceDidTerminateApplication") }()
    public static let applicationUserInfoKey = "NSWorkspaceApplicationKey"
    public let notificationCenter = NotificationCenter()
    private static func watchApps() {
        Task.detached(priority: .utility) {
            func names() -> Set<String> { Set(shared.runningApplications.map(\.executableName)) }
            var known = names()
            while true {
                try? await Task.sleep(for: .seconds(3))
                let now = names()
                for name in known.subtracting(now) { shared.notificationCenter.post(name: didTerminateApplicationNotification, object: nil, userInfo: [applicationUserInfoKey: NSRunningApplication(name)]) }
                known = now
            }
        }
    }
    public var runningApplications: [NSRunningApplication] { (String(taking: sd_running_apps()) ?? "").split(separator: "\n").map { NSRunningApplication(String($0)) } }
    @discardableResult public func open(_ url: URL) -> Bool { (url.isFileURL ? url.windowsPath : url.absoluteString).withWide { sd_open($0) }; return true }
    public func activateFileViewerSelecting(_ urls: [URL]) {
        let paths = urls.map { Array($0.windowsPath.utf16) + [0] }
        withPointers(paths) { sd_reveal($0, Int32(paths.count)) }
    }
    public struct OpenConfiguration: Sendable { public init() {} }
    /// By its file's name too: where its installer said it is.
    public func urlForApplication(withBundleIdentifier name: String) -> URL? { String(taking: name.withWide { sd_app_path($0) }).map { URL(filePath: $0) } }
    public func openApplication(at url: URL, configuration: OpenConfiguration) { open(url) }
    func drivesChanged() {
        // Once it can be read.
        Task { try? await Task.sleep(for: .milliseconds(400)); notificationCenter.post(name: Self.didMountNotification, object: nil) }
    }
}

func withPointers<R>(_ texts: [[UInt16]], _ body: (UnsafePointer<UnsafePointer<UInt16>?>) -> R) -> R {
    let copies = texts.map { text in let p = UnsafeMutablePointer<UInt16>.allocate(capacity: text.count); p.initialize(from: text, count: text.count); return p }
    defer { copies.forEach { $0.deallocate() } }
    return copies.map { UnsafePointer<UInt16>?($0) }.withUnsafeBufferPointer { body($0.baseAddress!) }
}

public enum NSSound { public static func beep() { sd_beep() } }

public struct NSDragOperation: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let copy = Self(rawValue: 1), link = Self(rawValue: 2), generic = Self(rawValue: 4), move = Self(rawValue: 16), every = Self(rawValue: .max)
}

public protocol NSPasteboardWriting {}
extension NSURL: NSPasteboardWriting {}
extension NSString: NSPasteboardWriting {}
public final class NSPasteboardItem: NSObject, NSPasteboardWriting {}

@MainActor public final class NSPasteboard {
    public struct PasteboardType: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }; public init(_ value: String) { rawValue = value }
        public static let string = Self("string"), fileURL = Self("fileURL"), png = Self("png")
    }
    public struct ReadingOptionKey: Hashable, Sendable { let name: String; public static let urlReadingFileURLsOnly = Self(name: "files"), urlReadingContentsConformToTypes = Self(name: "types") }
    public static let general = NSPasteboard()
    var urls: [URL] = []
    @discardableResult public func clearContents() -> Int { 0 }
    @discardableResult public func setString(_ text: String, forType: PasteboardType) -> Bool { text.withWide { sd_clipboard_set($0) } }
    public func string(forType: PasteboardType) -> String? { String(taking: sd_clipboard_text()) }
    public func canReadObject(forClasses classes: [AnyClass], options: [ReadingOptionKey: Any]? = nil) -> Bool { readObjects(forClasses: classes, options: options)?.isEmpty == false }
    public func readObjects(forClasses classes: [AnyClass], options: [ReadingOptionKey: Any]? = nil) -> [Any]? {
        guard classes.contains(where: { $0 == NSURL.self }) else { return [] }
        guard let types = options?[.urlReadingContentsConformToTypes] as? [String] else { return urls.map { $0 as NSURL } }
        let extensions = UTType.known.filter { types.contains($0.identifier) }.flatMap(\.extensions)
        return urls.filter { extensions.contains($0.pathExtension.lowercased()) }.map { $0 as NSURL }
    }
}

/// macOS apps promise files that don't exist yet; Windows' don't, for us.
public final class NSFilePromiseReceiver: NSObject {
    public static var readableDraggedTypes: [String] { [] }
    public func receivePromisedFiles(atDestination: URL, options: [AnyHashable: Any], operationQueue: OperationQueue, reader: @escaping @Sendable (URL, (any Error)?) -> Void) {}
}

@MainActor public protocol NSDraggingInfo: AnyObject {
    var draggingLocation: NSPoint { get }
    var draggingPasteboard: NSPasteboard { get }
    var draggingSource: Any? { get }
}
final class DroppedFiles: NSDraggingInfo {
    let draggingLocation: NSPoint
    let draggingPasteboard = NSPasteboard()
    let draggingSource: Any? = nil
    init(location: NSPoint, files: [URL]) { draggingLocation = location; draggingPasteboard.urls = files }
}

@MainActor public final class NSDraggingItem {
    var frame = NSRect.zero, image: NSImage?
    public func setDraggingFrame(_ frame: NSRect, contents: Any?) { self.frame = frame; image = contents as? NSImage }
}
public struct NSDraggingItemEnumerationOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue } }
@MainActor public final class NSDraggingSession {
    let items: [NSDraggingItem]
    init(count: Int) { items = (0..<count).map { _ in NSDraggingItem() } }
    public func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                       using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (index, item) in items.enumerated() where !stop.boolValue { block(item, index, &stop) }
    }
}

public struct UTType: Hashable, Sendable {
    public let identifier: String, extensions: [String]
    init(_ identifier: String, _ extensions: [String]) { self.identifier = identifier; self.extensions = extensions }
    public init(exportedAs identifier: String, conformingTo: UTType? = nil) { self.init(identifier, [identifier.contains("sampler-preset") ? "soundiverpreset" : ""]) }
    public init?(filenameExtension ext: String, conformingTo: UTType? = nil) { self.init(ext, [ext]) }
    public init?(_ identifier: String) { self.init(identifier, []) }
    public var preferredFilenameExtension: String? { extensions.first }
    public static let json = UTType("json", ["json"]), audio = UTType("audio", ["wav", "aif", "aiff", "caf", "mp3", "m4a", "flac", "ogg", "opus", "w64", "rf64"]), plainText = UTType("text", ["txt"]), fileURL = UTType("fileURL", []), data = UTType("data", []), folder = UTType("folder", [])
    static let known = [json, audio, plainText, wav, png]
    public static let wav = UTType("wav", ["wav"]), png = UTType("png", ["png"]), text = UTType("text", ["txt"])
}

@MainActor public class NSSavePanel {
    public var title: String?, message: String?, prompt: String?, nameFieldStringValue = ""
    public var directoryURL: URL?, allowedContentTypes: [UTType] = [], canCreateDirectories = true, isExtensionHidden = false, treatsFilePackagesAsDirectories = false, allowsOtherFileTypes = false
    public fileprivate(set) var urls: [URL] = []
    public var url: URL? { urls.first }
    fileprivate var kind: (Int32, Bool) { (2, false) }
    public init() {}
    public func runModal() -> NSApplication.ModalResponse {
        func pass<R>(_ text: String?, _ body: (UnsafePointer<UInt16>?) -> R) -> R { if let text, !text.isEmpty { text.withWide { body($0) } } else { body(nil) } }
        let types = allowedContentTypes.flatMap(\.extensions).joined(separator: ";")
        let chosen = pass(message ?? title) { title in pass(prompt) { prompt in pass(nameFieldStringValue) { name in pass(directoryURL?.windowsPath) { folder in pass(types) { types in
            String(taking: sd_choose_file((NSApp.keyWindow ?? NSApp.mainWindow)?.sd, kind.0, kind.1, title, prompt, name, folder, types))
        } } } } }
        urls = (chosen ?? "").split(separator: "\n").map { URL(filePath: String($0)) }
        return urls.isEmpty ? .cancel : .OK
    }
    /// Once what asked for it is done: the click that opens it, for instance.
    public func begin(completionHandler: @escaping @MainActor (NSApplication.ModalResponse) -> Void) { DispatchQueue.main.async { completionHandler(self.runModal()) } }
}
@MainActor public final class NSOpenPanel: NSSavePanel {
    public var canChooseFiles = true, canChooseDirectories = false, allowsMultipleSelection = false, resolvesAliases = true
    override var kind: (Int32, Bool) { (canChooseDirectories && !canChooseFiles ? 1 : 0, allowsMultipleSelection) }
}

public final class NSItemProvider: NSObject, @unchecked Sendable {
    let object: AnyObject?
    public init(object: NSObject) { self.object = object }
    override init() { object = nil }
    public func canLoadObject(ofClass: AnyClass) -> Bool { object is NSString }
    @discardableResult public func loadObject<T>(ofClass: T.Type, completionHandler: @escaping @Sendable (T?, (any Error)?) -> Void) -> Progress { completionHandler((object as? NSString) as? T ?? object as? T, nil); return Progress(totalUnitCount: 1) }
    @discardableResult public func loadObject(ofClass: NSString.Type, completionHandler: @escaping @Sendable (NSString?, (any Error)?) -> Void) -> Progress { completionHandler(object as? NSString, nil); return Progress(totalUnitCount: 1) }
}
