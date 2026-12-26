import SwiftUI
import Testing
@testable import Soundiver

private final class ClickableMenuView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Takes a picture of the menu that opens, then closes it.
@MainActor private final class MenuWatcher: NSObject {
    private(set) var picture: NSBitmapImageRep?
    private(set) var isClosed = false
    private var menu: NSMenu?

    @objc func opened(_ note: Notification) {
        menu = note.object as? NSMenu
        perform(#selector(close), with: nil, afterDelay: 0.4, inModes: [.eventTracking, .common])
    }

    @objc private func close() {
        if let view = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Menu") })?.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: picture)
            self.picture = picture
        }
        menu?.cancelTracking()
        isClosed = true
    }
}

/// The pictures of a menu are seen in the dark, under the accent color that every window has.
@MainActor @Suite(.serialized) struct MenuTintTests {
    @Test(arguments: ["shape", "mode"]) func picturesAreSeenInTheDark(_ name: String) async throws {
        let scratch = try Scratch(), model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = ClickableMenuView(rootView: Group {
            if name == "shape" { SamplerLFOShapeMenu(sampler: model.sampler, index: 0) } else { SurroundModeMenu(sampler: model.sampler, mode: .loop) }
        }.frame(width: 200, height: 60).tint(.yellow))
        window.orderFrontRegardless()
        defer { window.close() }
        let watcher = MenuWatcher()
        NotificationCenter.default.addObserver(watcher, selector: #selector(MenuWatcher.opened(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(watcher) }
        try await Task.sleep(for: .milliseconds(200))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 100, y: 30), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)), atStart: false)
        }
        for _ in 0..<500 where !watcher.isClosed { try await Task.sleep(for: .milliseconds(10)) }
        let picture = try #require(watcher.picture)
        if let path = ProcessInfo.processInfo.environment["MENU_TINT_PICTURE"] { try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(path)-\(name).png")) }
        // Between the check mark and the titles, there are only the pictures.
        let scale = picture.pixelsWide / Int(picture.size.width)
        var brightest = 0.0, mostColored = 0.0
        for x in 30 * scale..<48 * scale { for y in 0..<picture.pixelsHigh {
            guard let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            brightest = max(brightest, color.brightnessComponent * color.alphaComponent)
            mostColored = max(mostColored, color.brightnessComponent * color.saturationComponent)
        } }
        #expect(brightest > 0.7 && mostColored < 0.2, "white, as the titles: \(brightest), \(mostColored)")
    }
}
