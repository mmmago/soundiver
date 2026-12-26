import Foundation
import SDPluginCore
import SoundiverKit

// The view, in a window of its own inside that of the DAW.

@_cdecl("SDPluginStart") func pluginStart() { onMain { NSApp.startHosted() } }
@_cdecl("SDPluginStop") func pluginStop() { onMain { NSApp.stopHosted() } }

/// The one that loaded this plug-in, for Swift.
@_cdecl("SDPluginIsMainThread") func pluginIsMainThread() -> Bool { Thread.isMainThread }

@_cdecl("SDPluginOpenView") func pluginOpenView(_ plugin: UnsafeMutableRawPointer, _ parent: UnsafeMutableRawPointer, _ scale: Double) -> UnsafeMutableRawPointer {
    let core = core(plugin)
    nonisolated(unsafe) let parent = parent
    nonisolated(unsafe) var window: UnsafeMutableRawPointer!
    MainActor.assumeIsolated {
        let view = core.makeView(), size = view.frame.size, inside = NSWindow(inside: parent, scale: scale)
        inside.appearance = view.appearance
        inside.setSizeInside(size, scale: scale)
        inside.contentView = view
        inside.orderFront(nil)
        window = Unmanaged.passRetained(inside).toOpaque()
    }
    return window
}

@_cdecl("SDPluginSetViewSize") func pluginSetViewSize(_ window: UnsafeMutableRawPointer, _ size: SDSize, _ scale: Double) {
    nonisolated(unsafe) let window = window
    MainActor.assumeIsolated { Unmanaged<NSWindow>.fromOpaque(window).takeUnretainedValue().setSizeInside(CGSize(width: size.width, height: size.height), scale: scale) }
}

@_cdecl("SDPluginCloseView") func pluginCloseView(_ window: UnsafeMutableRawPointer) {
    nonisolated(unsafe) let window = window
    MainActor.assumeIsolated { Unmanaged<NSWindow>.fromOpaque(window).takeRetainedValue().removeFromHost() }
}
