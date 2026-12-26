import Foundation
import SDPlatform
import Synchronization

extension Notification.Name { public static let AVAudioEngineConfigurationChange = Notification.Name("AVAudioEngineConfigurationChangeNotification") }
public enum AVAudioEngineManualRenderingMode: Int, Sendable { case offline, realtime }
public enum AVAudioEngineManualRenderingStatus: Int, Sendable { case error = -1, success, insufficientDataFromInputNode, cannotDoInCurrentContext }

/// Nodes one after the other, down to an output of Windows or, rendered by hand, to whoever asks. Only what the app needs of the Mac's.
public final class AVAudioEngine: NSObject, @unchecked Sendable {
    public let outputNode = AVAudioOutputNode()
    public private(set) lazy var mainMixerNode: AVAudioMixerNode = { let mixer = AVAudioMixerNode(); attach(mixer); return mixer }()
    private var nodes: [ObjectIdentifier: AVAudioNode] = [:]
    /// nil: Windows' own.
    private var chosenDevice: AudioDeviceID?
    private var output: OpaquePointer?
    private var manual: (format: AVAudioFormat, frames: Int)?
    private let running = Atomic<Bool>(false)
    private var time = AudioTimeStamp()
    private static let most = 1024

    public override init() { super.init(); outputNode.engine = self }
    deinit { stop() }

    public var isRunning: Bool { running.load(ordering: .acquiring) }
    var latency: Double { output.map(sd_output_latency) ?? 0 }

    // MARK: Device

    public var outputDeviceID: AudioDeviceID? { chosenDevice ?? { let id = sd_device_default(); return id == 0 ? nil : id }() }
    /// While it's stopped.
    public func setOutputDeviceID(_ id: AudioDeviceID) -> Bool {
        var device = SDDevice()
        guard sd_device(id, &device) else { return false }
        chosenDevice = id
        return true
    }
    var deviceFormat: AVAudioFormat {
        if let manual { return manual.format }
        var device = SDDevice()
        guard let id = outputDeviceID, sd_device(id, &device), device.channels > 0 else { return .buffers(0, 0) }
        return .buffers(device.rate, Int(device.channels))
    }

    // MARK: Graph

    public func attach(_ node: AVAudioNode) { nodes[ObjectIdentifier(node)] = node; node.engine = self }
    public func detach(_ node: AVAudioNode) {
        disconnectNodeOutput(node)
        node.source?.target = nil
        node.source = nil
        nodes[ObjectIdentifier(node)] = nil
        node.engine = nil
    }
    public func connect(_ from: AVAudioNode, to: AVAudioNode, format: AVAudioFormat?) {
        if from.target !== to { disconnectNodeOutput(from) }
        if let old = to.source, old !== from { old.target = nil }
        let format = format ?? from.outputFormat ?? .buffers(48000, 2)
        from.outputFormat = format
        from.target = to
        to.source = from
        to.inputFormat = format
    }
    public func disconnectNodeOutput(_ node: AVAudioNode) {
        guard let target = node.target else { return }
        if target.source === node { target.source = nil }
        node.target = nil
    }

    // MARK: Running

    public func prepare() {}
    public func start() throws {
        guard !isRunning else { return }
        // A device of its own ended by itself is still to be let go of.
        letGo()
        let format = deviceFormat
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "There is no sound output."]) }
        outputNode.outputFormat = format
        // As Apple's: the main mixer goes to the output by itself.
        if outputNode.source == nil { connect(mainMixerNode, to: outputNode, format: format) }
        let frames = manual?.frames ?? Self.most
        var node: AVAudioNode? = outputNode
        while let next = node { next.prepare(frames: frames); node = next.source }
        bridge = Scratch(channels: max(outputNode.inputCount, Int(format.channelCount)), frames: frames)
        time = AudioTimeStamp()
        time.mFlags = .sampleTimeValid
        running.store(true, ordering: .releasing)
        guard manual == nil else { return }
        let user = Unmanaged.passUnretained(self).toOpaque()
        output = sd_output_start(outputDeviceID ?? 0, user, { user, channels, count, frames in
            Unmanaged<AVAudioEngine>.fromOpaque(user!).takeUnretainedValue().render(channels!, Int(count), Int(frames))
        }, { user in Unmanaged<AVAudioEngine>.fromOpaque(user!).takeUnretainedValue().lost() })
        guard output != nil else {
            running.store(false, ordering: .releasing)
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "The sound output can't be used."])
        }
    }
    public func pause() { stop() }
    public func stop() {
        running.store(false, ordering: .releasing)
        letGo()
    }
    private func letGo() { if let output { self.output = nil; sd_output_stop(output) } }
    public func reset() {}

    /// The device is gone, or changed: on its own thread, which can't stop itself.
    private func lost() {
        running.store(false, ordering: .releasing)
        DispatchQueue.main.async { [weak self] in if let self { NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: self) } }
    }

    private var bridge: Scratch?
    private func render(_ channels: UnsafePointer<UnsafeMutablePointer<Float>?>, _ count: Int, _ frames: Int) {
        guard let bridge else { return }
        var done = 0
        while done < frames {
            let part = min(frames - done, bridge.frames)
            outputNode.render(bridge.channels, part, &time)
            for channel in 0..<count {
                guard let to = channels[channel] else { continue }
                if channel < outputNode.inputCount { (to + done).update(from: bridge.channels[channel], count: part) } else { memset(to + done, 0, part * 4) }
            }
            time.mSampleTime += Double(part)
            done += part
        }
    }

    // MARK: By hand

    public var manualRenderingFormat: AVAudioFormat { manual?.format ?? .buffers(0, 0) }
    public func enableManualRenderingMode(_ mode: AVAudioEngineManualRenderingMode, format: AVAudioFormat, maximumFrameCount: AVAudioFrameCount) throws {
        guard !isRunning else { throw CocoaError(.featureUnsupported) }
        manual = (format, Int(maximumFrameCount))
    }
    public func renderOffline(_ frames: AVAudioFrameCount, to buffer: AVAudioPCMBuffer) throws -> AVAudioEngineManualRenderingStatus {
        guard let manual, isRunning, Int(frames) <= manual.frames, frames <= buffer.frameCapacity, let channels = buffer.floatChannelData else { return .error }
        buffer.frameLength = frames
        UnsafeRawPointer(channels).withMemoryRebound(to: UnsafeMutablePointer<Float>?.self, capacity: Int(buffer.format.channelCount)) { render($0, Int(buffer.format.channelCount), Int(frames)) }
        return .success
    }
}
