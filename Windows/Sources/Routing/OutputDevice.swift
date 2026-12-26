import CoreAudio
import SDPlatform
import SoundiverKit

/// An audio interface, as far as routing is concerned.
struct OutputDevice: Equatable, Sendable {
    /// Stays the same when the interface is unplugged and plugged in again.
    let uid: String
    let name: String
    /// The name of each output.
    let outputs: [String]
    /// The outputs for stereo, from 0: Windows always has them first.
    let stereoPair: [Int]
    /// The speaker of each output, as set up in Windows ("Configure Speakers"). Empty when it isn't.
    let speakers: [Speaker?]

    init(uid: String, name: String, outputs: [String], stereoPair: [Int] = [0, 1], speakers: [Speaker?] = []) {
        self.uid = uid
        self.name = name
        self.outputs = outputs
        self.stereoPair = stereoPair
        self.speakers = speakers
    }

    /// The one sound is played on in Windows.
    static var current: OutputDevice? { currentID.flatMap(OutputDevice.init(id:)) }

    static var currentID: AudioDeviceID? {
        let id = sd_device_default()
        return id == kAudioObjectUnknown ? nil : id
    }

    /// Every device with outputs, by name.
    static var all: [OutputDevice] {
        var devices = [SDDevice](repeating: SDDevice(), count: 64)
        let count = Int(sd_devices(&devices, 64))
        return devices.prefix(count).map(OutputDevice.init).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// nil when it isn't connected.
    static func id(forUID uid: String) -> AudioDeviceID? {
        let id = uid.withWide { sd_device_with_uid($0) }
        return id == kAudioObjectUnknown ? nil : id
    }

    init?(id: AudioDeviceID) {
        var device = SDDevice()
        guard sd_device(id, &device) else { return nil }
        self.init(device)
    }

    private init(_ device: SDDevice) {
        let count = max(1, Int(device.channels))
        uid = Self.text(device.uid)
        name = Self.text(device.name)
        outputs = (1...count).map { "Output \($0)" }
        stereoPair = [0, min(1, count - 1)]
        speakers = Self.speakers(device.mask, count: count)
    }

    private static func text<T>(_ letters: T) -> String { withUnsafeBytes(of: letters) { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) } }

    /// Windows' speakers are those of a WAV mask, in their order.
    private static func speakers(_ mask: UInt32, count: Int) -> [Speaker?] {
        guard mask.nonzeroBitCount == count, count > 2 else { return [] }
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelBitmap
        layout.mChannelBitmap = AudioChannelBitmap(rawValue: mask)
        let speakers = withUnsafePointer(to: layout) { SourceLayout.speakers(of: $0) }
        return speakers.count == count && speakers.contains { $0 != nil } ? speakers : []
    }
}

// What `OutputRouting` listens to.

let kAudioObjectSystemObject: Int32 = 1

enum AudioObjectPropertyAddress { case devices, defaultOutput }

private final class DeviceListener: Sendable {
    let changed: @Sendable () -> Void
    init(_ changed: @escaping @Sendable () -> Void) { self.changed = changed }
}

/// Windows doesn't tell a change of the default output from a device that comes or goes: both are listened to in the same way.
func AudioObjectAddPropertyListenerBlock(_ object: AudioObjectID, _ address: inout AudioObjectPropertyAddress, _ queue: DispatchQueue, _ changed: @escaping @Sendable (UInt32, UnsafeRawPointer?) -> Void) {
    let listener = DeviceListener { queue.async { changed(0, nil) } }
    sd_devices_watch(Unmanaged.passRetained(listener).toOpaque()) { Unmanaged<DeviceListener>.fromOpaque($0!).takeUnretainedValue().changed() }
}
