import AppKit

// PluginCore.h, for the wrappers of each format.

/// What the wrappers hold.
final class PluginBox { let core: any PluginCore; init(_ core: any PluginCore) { self.core = core } }

func core(_ plugin: UnsafeMutableRawPointer) -> any PluginCore { Unmanaged<PluginBox>.fromOpaque(plugin).takeUnretainedValue().core }

/// Now, whichever thread the DAW calls from.
func onMain<Value: Sendable>(_ body: @MainActor @Sendable () -> Value) -> Value {
    Thread.isMainThread ? MainActor.assumeIsolated(body) : DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
}

/// The same, but the main thread may be waiting for this one: not for ever.
func onMainInTime(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread { return MainActor.assumeIsolated(body) }
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.main.async {
        MainActor.assumeIsolated(body)
        done.signal()
    }
    _ = done.wait(timeout: .now() + 2)
}

/// Those that have no name here are one that the sampler never has.
private func speakers(_ list: UnsafePointer<Int32>?, _ count: Int32) -> [Speaker] {
    (0..<Int(count)).map { channel in list.flatMap { Speaker(rawValue: Int($0[channel])) } ?? .bottomFrontCenter }
}

@_cdecl("SDPluginCreate") func pluginCreate(_ isOffline: Bool) -> UnsafeMutableRawPointer {
    let core = onMain { makePlugin(isOffline: isOffline) }
    return Unmanaged.passRetained(PluginBox(core)).toOpaque()
}

@_cdecl("SDPluginDestroy") func pluginDestroy(_ plugin: UnsafeMutableRawPointer) {
    let box = Unmanaged<PluginBox>.fromOpaque(plugin).takeRetainedValue(), core = box.core
    onMain {
        core.callbacks = SDCallbacks()
        core.close()
    }
}

@_cdecl("SDPluginSetCallbacks") func pluginSetCallbacks(_ plugin: UnsafeMutableRawPointer, _ callbacks: SDCallbacks) {
    let core = core(plugin)
    nonisolated(unsafe) let callbacks = callbacks
    onMain { core.callbacks = callbacks }
}

@_cdecl("SDPluginPrepare") func pluginPrepare(_ plugin: UnsafeMutableRawPointer, _ sampleRate: Double, _ list: UnsafePointer<Int32>?, _ count: Int32) {
    core(plugin).prepare(sampleRate: sampleRate, speakers: speakers(list, count))
}

@_cdecl("SDPluginSetOffline") func pluginSetOffline(_ plugin: UnsafeMutableRawPointer, _ isOffline: Bool) { core(plugin).setOffline(isOffline) }
@_cdecl("SDPluginReset") func pluginReset(_ plugin: UnsafeMutableRawPointer) { core(plugin).reset() }

@_cdecl("SDPluginRender") func pluginRender(_ plugin: UnsafeMutableRawPointer, _ channels: UnsafePointer<UnsafeMutablePointer<Float>>, _ count: Int32, _ frames: Int32,
                                            _ messages: UnsafePointer<SDMessage>?, _ messageCount: Int32) {
    core(plugin).render(channels, count: Int(count), frames: Int(frames), messages: UnsafeBufferPointer(start: messages, count: messages == nil ? 0 : Int(messageCount)))
}

@_cdecl("SDPluginLatency") func pluginLatency(_ plugin: UnsafeMutableRawPointer) -> Int32 {
    let core = core(plugin)
    return Int32(onMain { core.latency })
}

@_cdecl("SDPluginGetState") func pluginGetState(_ plugin: UnsafeMutableRawPointer, _ context: UnsafeMutableRawPointer?,
                                                _ take: @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int64) -> Void) -> Bool {
    guard let state = core(plugin).state() else { return false }
    state.withUnsafeBytes { take(context, $0.baseAddress, Int64($0.count)) }
    return true
}
@_cdecl("SDPluginSetState") func pluginSetState(_ plugin: UnsafeMutableRawPointer, _ bytes: UnsafeRawPointer?, _ count: Int64) -> Bool {
    core(plugin).restore(bytes.map { Data(bytes: $0, count: Int(count)) } ?? Data())
}

@_cdecl("SDPluginViewSize") func pluginViewSize(_ plugin: UnsafeMutableRawPointer) -> SDSize {
    let core = core(plugin), size = onMain { core.viewSize }
    return SDSize(width: size.width, height: size.height)
}

@_cdecl("SDPluginLeastViewSize") func pluginLeastViewSize(_ plugin: UnsafeMutableRawPointer) -> SDSize {
    let core = core(plugin), size = onMain { core.leastViewSize }
    return SDSize(width: size.width, height: size.height)
}

@_cdecl("SDPluginImportFile") func pluginImportFile(_ plugin: UnsafeMutableRawPointer, _ path: UnsafePointer<CChar>, _ start: Double, _ length: Double, _ name: UnsafePointer<CChar>?) {
    let core = core(plugin), file = URL(filePath: String(cString: path)), name = name.map { String(cString: $0) }
    onMain { core.importFile(file, start: start, length: length, name: name) }
}

@_cdecl("SDPluginImportAudio") func pluginImportAudio(_ plugin: UnsafeMutableRawPointer, _ channels: UnsafePointer<UnsafePointer<Float>>, _ count: Int32, _ frames: Int64, _ sampleRate: Double,
                                                      _ list: UnsafePointer<Int32>?, _ name: UnsafePointer<CChar>) -> Bool {
    let core = core(plugin), known = list.map { speakers($0, count) }, name = String(cString: name)
    // Read here, it's only put on its track later: Pro Tools may have its main thread wait for this one.
    return core.importAudio(channels, count: Int(count), frames: Int(frames), sampleRate: sampleRate, speakers: known, name: name)
}

@_cdecl("SDPluginBeginBounce") func pluginBeginBounce(_ plugin: UnsafeMutableRawPointer, _ sampleRate: Double, _ list: UnsafePointer<Int32>?, _ count: Int32) {
    let core = core(plugin), speakers = speakers(list, count)
    onMainInTime { core.beginBounce(sampleRate: sampleRate, speakers: speakers) }
}

@_cdecl("SDPluginEndBounce") func pluginEndBounce(_ plugin: UnsafeMutableRawPointer) {
    let core = core(plugin)
    onMainInTime { core.endBounce() }
}
