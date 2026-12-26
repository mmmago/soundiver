import CoreAudio
import Observation

/// Where each channel is heard, on the interface in use. Each interface keeps its own routing.
@MainActor @Observable
final class OutputRouting {
    /// The interface sound is played on: the one chosen here while it's connected, or else macOS's.
    private(set) var device: OutputDevice?
    /// Those that can be chosen.
    private(set) var devices: [OutputDevice] = []
    /// The output chosen in the settings, whatever macOS's is. nil follows macOS.
    private(set) var chosenUID: String?
    /// Its name, also when it isn't connected.
    private(set) var chosenName: String?
    /// The output chosen in macOS.
    private(set) var systemDevice: OutputDevice?
    /// By interface, then by format. Only what the user changed.
    private var saved: [String: [ChannelFormat: RoutingMatrix]]
    /// Told when something sounds different.
    @ObservationIgnored var changed: () -> Void = {}
    /// Told when sound goes to another interface.
    @ObservationIgnored var deviceChanged: () -> Void = {}
    @ObservationIgnored private let currentDevice: () -> OutputDevice?
    @ObservationIgnored private let allDevices: () -> [OutputDevice]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, currentDevice: @escaping () -> OutputDevice? = { .current },
         allDevices: @escaping () -> [OutputDevice] = { OutputDevice.all }) {
        self.defaults = defaults
        self.currentDevice = currentDevice
        self.allDevices = allDevices
        chosenUID = defaults.string(forKey: "routingOutputUID")
        chosenName = defaults.string(forKey: "routingOutputName")
        saved = defaults.data(forKey: "routing").map(Self.decode) ?? [:]
        refresh()
        // Another output chosen in macOS.
        listen(to: .defaultOutput) { routing in
            let old = routing.device?.uid
            routing.refresh()
            if !routing.usesChosenDevice || routing.device?.uid != old { routing.deviceChanged() }
        }
        // A device plugged in or unplugged: maybe the one chosen here.
        listen(to: .devices) { routing in
            let old = routing.device?.uid
            routing.refresh()
            if routing.device?.uid != old { routing.deviceChanged() }
        }
    }

    private func listen(to property: AudioObjectPropertyAddress, _ action: @escaping @MainActor (OutputRouting) -> Void) {
        var address = property
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
    }

    /// Looks at the interfaces again: others, or with other outputs.
    func refresh() {
        let devices = allDevices(), system = currentDevice()
        if devices != self.devices { self.devices = devices }
        if system != systemDevice { systemDevice = system }
        let device = chosenUID.flatMap { uid in devices.first { $0.uid == uid } } ?? system
        if device != self.device { self.device = device }
    }

    /// Sound goes to the output chosen in the settings: it's connected.
    var usesChosenDevice: Bool { chosenUID != nil && device?.uid == chosenUID }

    /// Plays on that device from now on, whatever the output of macOS is. nil: on macOS's.
    func choose(_ uid: String?) {
        guard uid != chosenUID else { return }
        let old = device?.uid
        chosenUID = uid
        chosenName = uid.flatMap { uid in devices.first { $0.uid == uid }?.name }
        defaults.set(chosenUID, forKey: "routingOutputUID")
        defaults.set(chosenName, forKey: "routingOutputName")
        refresh()
        if device?.uid != old { deviceChanged() }
    }

    /// The device in use, for Core Audio.
    var deviceID: AudioDeviceID? {
        if let id = device.flatMap({ OutputDevice.id(forUID: $0.uid) }) { return id }
        // Just unplugged.
        refresh()
        return device.flatMap { OutputDevice.id(forUID: $0.uid) }
    }

    func matrix(for format: ChannelFormat) -> RoutingMatrix {
        guard let device else { return RoutingMatrix() }
        return saved[device.uid]?[format] ?? standard(format, on: device)
    }

    /// Until the user changes it: each speaker on its own output when the interface has them all (Audio MIDI Setup), or else mixed to stereo.
    private func standard(_ format: ChannelFormat, on device: OutputDevice) -> RoutingMatrix {
        RoutingMatrix(matching: format, to: device.speakers) ?? folded(format, on: device)
    }

    func isFoldedDown(_ format: ChannelFormat) -> Bool {
        device.map { matrix(for: format) == folded(format, on: $0) } ?? true
    }

    /// Whether the interface has an output for each speaker of `format`.
    func matchedSpeakers(_ format: ChannelFormat) -> RoutingMatrix? {
        device.flatMap { RoutingMatrix(matching: format, to: $0.speakers) }
    }

    private func folded(_ format: ChannelFormat, on device: OutputDevice) -> RoutingMatrix {
        RoutingMatrix(foldingDown: format, to: (device.stereoPair[0], device.stereoPair[1]))
    }

    func set(_ matrix: RoutingMatrix, for format: ChannelFormat) {
        guard let device, matrix != self.matrix(for: format) else { return }
        saved[device.uid, default: [:]][format] = matrix == standard(format, on: device) ? nil : matrix
        save()
    }

    func foldDown(_ format: ChannelFormat) {
        guard let device else { return }
        set(folded(format, on: device), for: format)
    }

    private func save() {
        let byName = saved.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
        defaults.set(try? JSONEncoder().encode(byName), forKey: "routing")
        changed()
    }

    /// By the name of the format. Before there were more formats than widths, they were saved by their number of channels.
    private static func decode(_ data: Data) -> [String: [ChannelFormat: RoutingMatrix]] {
        if let byName = try? JSONDecoder().decode([String: [String: RoutingMatrix]].self, from: data) {
            return byName.mapValues { Dictionary(uniqueKeysWithValues: $0.compactMap { name, matrix in ChannelFormat(rawValue: name).map { ($0, matrix) } }) }
        }
        guard let byWidth = try? JSONDecoder().decode([String: LegacyRouting].self, from: data) else { return [:] }
        return byWidth.mapValues(\.matrices)
    }

    /// From the channels of a sound to the outputs. `format` is what they are, when it's known; otherwise they are judged by their number.
    func channelMap(format: ChannelFormat? = nil, channels: Int, outputs: Int) -> ChannelMap {
        if device?.outputs.count != outputs { refresh() }
        if let format = format ?? ChannelFormat.guess(channels: channels), format.channelCount == channels {
            return matrix(for: format).channelMap(channels: channels, outputs: outputs)
        }
        return ChannelMap(from: channels, to: 2).followed(by: matrix(for: .stereo).channelMap(channels: 2, outputs: outputs))
    }
}
