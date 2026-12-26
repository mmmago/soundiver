import CoreAudio

/// An audio interface, as far as routing is concerned.
struct OutputDevice: Equatable, Sendable {
    /// Stays the same when the interface is unplugged and plugged in again.
    let uid: String
    let name: String
    /// The name of each output, from the driver if it has one.
    let outputs: [String]
    /// The outputs chosen for stereo in Audio MIDI Setup, from 0.
    let stereoPair: [Int]
    /// The speaker of each output, as set up in Audio MIDI Setup ("Configure Speakers"). Empty when it isn't.
    let speakers: [Speaker?]

    init(uid: String, name: String, outputs: [String], stereoPair: [Int] = [0, 1], speakers: [Speaker?] = []) {
        self.uid = uid
        self.name = name
        self.outputs = outputs
        self.stereoPair = stereoPair
        self.speakers = speakers
    }

    /// The one sound is played on in macOS.
    static var current: OutputDevice? {
        currentID.flatMap(OutputDevice.init(id:))
    }

    /// The id of the one sound is played on in macOS (System Settings → Sound → Output).
    static var currentID: AudioDeviceID? {
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress.defaultOutput
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Every device with outputs, by name.
    static var all: [OutputDevice] {
        var address = AudioObjectPropertyAddress.devices, size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size)
            .filter { !isHidden($0) }
            .compactMap(OutputDevice.init(id:))
            .filter { !$0.uid.hasPrefix(engineAggregate) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The private device `AVAudioEngine` makes for the app.
    private static let engineAggregate = "CADefaultDeviceAggregate"

    /// The id of a device changes each time it's plugged in. nil when it isn't connected.
    static func id(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var uid = uid as CFString, id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    private static func isHidden(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIsHidden, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    init?(id: AudioDeviceID) {
        guard let uid = Self.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let count = Self.outputCount(id)
        guard count > 0 else { return nil }
        self.uid = uid
        name = Self.string(id, kAudioObjectPropertyName) ?? uid
        outputs = (1...count).map { number in
            let name = Self.string(id, kAudioObjectPropertyElementName, scope: kAudioObjectPropertyScopeOutput, element: UInt32(number)) ?? ""
            // Some drivers only give the number.
            return name.isEmpty || Int(name) != nil ? "Output \(number)" : name
        }
        var pair: [UInt32] = [1, 2], size = UInt32(8)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelsForStereo, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &pair)
        let isValid = status == noErr && pair.allSatisfy { $0 >= 1 && Int($0) <= count }
        stereoPair = isValid ? pair.map { Int($0) - 1 } : [0, min(1, count - 1)]
        speakers = Self.speakers(id, count: count)
    }

    private static func speakers(_ id: AudioDeviceID, count: Int) -> [Speaker?] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelLayout, mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, memory) == noErr else { return [] }
        let speakers = SourceLayout.speakers(of: memory.assumingMemoryBound(to: AudioChannelLayout.self))
        return speakers.count == count && speakers.contains { $0 != nil } ? speakers : []
    }

    private static func outputCount(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, memory) == noErr else { return 0 }
        let buffers = UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                               element: UInt32 = kAudioObjectPropertyElementMain) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

extension AudioObjectPropertyAddress {
    static let devices = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                    mElement: kAudioObjectPropertyElementMain)
    static let defaultOutput = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                          mElement: kAudioObjectPropertyElementMain)
}
