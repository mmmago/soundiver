import SoundiverKit
import Testing
import WinSDK
@testable import Soundiver

/// The kit's own menus.
@MainActor @Suite(.serialized) struct MenuTests {
    /// Opened by a press right under the mouse, a menu stays there when the button is released: only another click chooses.
    @Test func staysOpenAfterTheClickThatOpensIt() {
        var before = POINT()
        GetCursorPos(&before)
        SetCursorPos(400, 300)
        defer { SetCursorPos(before.x, before.y) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100)), menu = NSMenu()
        window.contentView = view
        for title in ["Original", "Mono", "Stereo", "LCR"] { menu.addItem(NSMenuItem(title: title, action: Selector { (_: NSMenu) -> @MainActor () -> Void in {} }, keyEquivalent: "")) }
        // The mouse is over the second one.
        var place = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        place.x -= 30
        place.y -= view.isFlipped ? 41 : -41
        var opened = 0
        let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: menu, queue: nil) { _ in MainActor.assumeIsolated { opened += 1 } }
        defer { NotificationCenter.default.removeObserver(watch) }
        func post(_ types: NSEvent.EventType...) {
            for type in types {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
            }
        }
        post(.leftMouseUp)
        NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!, atStart: false)
        #expect(!menu.popUp(positioning: nil, at: place, in: view))
        post(.leftMouseUp, .leftMouseDown, .leftMouseUp)
        #expect(menu.popUp(positioning: nil, at: place, in: view))
        #expect(opened == 2)
    }
}
