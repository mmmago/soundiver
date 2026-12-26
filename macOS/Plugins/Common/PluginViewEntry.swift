import AppKit

// The view, for the wrappers of each format. Windows has its own: there, it's a window inside the DAW's.

@_cdecl("SDPluginMakeView") func pluginMakeView(_ plugin: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
    let core = core(plugin)
    nonisolated(unsafe) var view: UnsafeMutableRawPointer!
    MainActor.assumeIsolated { view = Unmanaged.passRetained(core.makeView()).toOpaque() }
    return view
}
