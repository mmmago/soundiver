import AppKit
import SDPlatform
import SoundiverKit

/// A VST3 effect hosted in the app: its processor, its controller and its window.
final class SDVST3Plugin: NSObject, @unchecked Sendable {
    private let host: OpaquePointer
    private var view: NativeView?
    private var isClosed = false
    let name: String, classID: String

    init(bundleAtPath path: String, classID: String?) throws {
        var problem: UnsafeMutablePointer<CChar>?
        guard let host = path.withWide({ path in
            classID.map { id in id.withCString { sd_vst3_open(path, $0, &problem) } } ?? sd_vst3_open(path, nil, &problem)
        }) else { throw Self.error(problem) }
        self.host = host
        name = String(cString: sd_vst3_name(host))
        self.classID = String(cString: sd_vst3_class(host))
    }
    deinit {
        // As the main thread does everything else with it.
        nonisolated(unsafe) let host = host
        if Thread.isMainThread { sd_vst3_release(host) } else { DispatchQueue.main.async { sd_vst3_release(host) } }
    }

    private static func error(_ problem: UnsafeMutablePointer<CChar>?) -> NSError {
        let message = problem.map { String(cString: $0) } ?? "The plugin failed."
        sd_free(problem)
        return NSError(domain: "Soundiver.VST3", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    func prepare(withSampleRate sampleRate: Double, channels: Int, arrangement: UInt64, maximumFrames: Int, offline: Bool) throws {
        var problem: UnsafeMutablePointer<CChar>?
        guard sd_vst3_prepare(host, sampleRate, Int32(channels), arrangement, Int32(maximumFrames), offline, &problem) else { throw Self.error(problem) }
    }
    func process(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        channels.withMemoryRebound(to: UnsafeMutablePointer<Float>?.self, capacity: count) { sd_vst3_process(host, $0, Int32(count), Int32(frames)) }
    }
    func reset() { sd_vst3_reset(host) }
    var latency: Int { Int(sd_vst3_latency(host)) }
    var tail: Int { Int(sd_vst3_tail(host)) }

    // MARK: Parameters

    func enumerateParameters(_ body: (UInt32, String) -> Void) {
        withoutActuallyEscaping(body) { body in
            var each: (UInt32, String) -> Void = body
            withUnsafeMutablePointer(to: &each) { pointer in
                sd_vst3_parameters(host, pointer) { user, parameter, name in
                    user!.assumingMemoryBound(to: ((UInt32, String) -> Void).self).pointee(parameter, name.map { String(cString: $0) } ?? "")
                }
            }
        }
    }
    func value(ofParameter parameter: UInt32) -> Double { sd_vst3_value(host, parameter) }
    func setValue(_ value: Double, ofParameter parameter: UInt32) { sd_vst3_set_value(host, parameter, value) }
    func showValue(_ value: Double, ofParameter parameter: UInt32) { sd_vst3_show_value(host, parameter, value) }
    func moveParameter(_ parameter: UInt32, to value: Double) { sd_vst3_move(host, parameter, value) }
    var parameterTouched: ((UInt32) -> Void)? { didSet {
        guard parameterTouched != nil else { sd_vst3_watch(host, nil, nil); return }
        sd_vst3_watch(host, Unmanaged.passUnretained(self).toOpaque()) { user, parameter in
            Unmanaged<SDVST3Plugin>.fromOpaque(user!).takeUnretainedValue().parameterTouched?(parameter)
        }
    } }

    // MARK: State

    func state() -> Data? {
        var length: Int64 = 0
        guard let bytes = sd_vst3_state(host, &length) else { return nil }
        defer { sd_free(bytes) }
        return Data(bytes: bytes, count: Int(length))
    }
    func restoreState(_ state: Data) throws {
        var problem: UnsafeMutablePointer<CChar>?
        guard state.withUnsafeBytes({ sd_vst3_restore(host, $0.baseAddress, Int64($0.count), &problem) }) else { throw Self.error(problem) }
    }

    // MARK: Its window

    private var resized: (NSSize) -> Void = { _ in }

    /// Plugins count in pixels: its view has their size in points. It gets there once the view is in a window.
    @MainActor func openEditor(resizeHandler: @escaping (NSSize) -> Void) -> NSView? {
        if let view { return view }
        var width: Int32 = 0, height: Int32 = 0
        let scale = NSApp.mainWindow?.backingScaleFactor ?? 1
        guard sd_vst3_make_view(host, scale, &width, &height) else { return nil }
        let view = NativeView(frame: NSRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale))
        resized = { [weak view] size in
            view?.setFrameSize(size)
            resizeHandler(size)
        }
        view.opened = { [unowned self] parent in
            if let scale = self.view?.window?.backingScaleFactor { sd_vst3_set_view_scale(host, scale) }
            _ = sd_vst3_attach_view(host, parent, Unmanaged.passUnretained(self).toOpaque()) { user, width, height in
                let plugin = Unmanaged<SDVST3Plugin>.fromOpaque(user!).takeUnretainedValue()
                MainActor.assumeIsolated {
                    let scale = plugin.scale
                    plugin.resized(NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
                }
            }
        }
        view.scaleSet = { [unowned self] in sd_vst3_set_view_scale(host, $0) }
        self.view = view
        return view
    }
    @MainActor private var scale: CGFloat { view?.window?.backingScaleFactor ?? 1 }
    var editorCanResize: Bool { sd_vst3_view_can_resize(host) }

    @MainActor func resizeEditor(to size: NSSize) -> NSSize {
        guard let view else { return size }
        let scale = scale
        var width = Int32((size.width * scale).rounded()), height = Int32((size.height * scale).rounded())
        let asked = (width, height)
        sd_vst3_accepted_size(host, &width, &height)
        // The same size, or the window would be resized for less than a pixel.
        let accepted = (width, height) == asked ? size : NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        view.setFrameSize(accepted)
        sd_vst3_set_view_size(host, width, height)
        return accepted
    }
    @MainActor func closeEditor() {
        sd_vst3_close_view(host)
        view?.removeFromSuperview()
        view = nil
        resized = { _ in }
    }
    func close() {
        guard !isClosed else { return }
        isClosed = true
        MainActor.assumeIsolated { closeEditor() }
        sd_vst3_close(host)
    }
}
