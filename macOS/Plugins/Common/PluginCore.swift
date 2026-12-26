import AppKit

/// A plug-in, whatever its format: the Sampler or the Host. `makePlugin` says which one the bundle is.
protocol PluginCore: AnyObject, Sendable {
    @MainActor var callbacks: SDCallbacks { get set }

    // MARK: On any thread

    func prepare(sampleRate: Double, speakers: [Speaker])
    func setOffline(_ isOffline: Bool)
    func reset()
    func state() -> Data?
    func restore(_ data: Data) -> Bool
    func importAudio(_ channels: UnsafePointer<UnsafePointer<Float>>, count: Int, frames: Int, sampleRate: Double, speakers: [Speaker]?, name: String) -> Bool

    /// On the audio thread.
    func render(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int, messages: UnsafeBufferPointer<SDMessage>)

    // MARK: On the main thread

    @MainActor var latency: Int { get }
    @MainActor func makeView() -> NSView
    @MainActor var viewSize: CGSize { get }
    @MainActor var leastViewSize: CGSize { get }
    @MainActor func importFile(_ file: URL, start: Double, length: Double, name: String?)
    @MainActor func beginBounce(sampleRate: Double, speakers: [Speaker])
    @MainActor func endBounce()
    /// The DAW takes it out.
    @MainActor func close()
}

extension PluginCore {
    func reset() {}
    @MainActor var latency: Int { 0 }
    @MainActor func importFile(_ file: URL, start: Double, length: Double, name: String?) {}
    func importAudio(_ channels: UnsafePointer<UnsafePointer<Float>>, count: Int, frames: Int, sampleRate: Double, speakers: [Speaker]?, name: String) -> Bool { false }
    @MainActor func beginBounce(sampleRate: Double, speakers: [Speaker]) {}
    @MainActor func endBounce() {}
    @MainActor func close() {}
}
