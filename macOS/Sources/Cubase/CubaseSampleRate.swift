import CoreAudio
import Foundation

/// The rate of the project open in Cubase, which its script can't tell: that of the interface Cubase plays on, which it sets to the project's.
enum CubaseSampleRate {
    /// Of the outputs of the process `pid`, or of macOS's own while it has none (Cubase can let go of the interface when it's behind).
    static func current(of pid: pid_t?) -> Double? {
        let process = pid.flatMap { pid in
            values(of: AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, as: AudioObjectID.self)
                .first { values(of: $0, kAudioProcessPropertyPID, as: pid_t.self).first == pid }
        }
        let devices = process.map { values(of: $0, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput, as: AudioObjectID.self) } ?? []
        let device = devices.first ?? values(of: AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, as: AudioObjectID.self).first
        return device.flatMap { values(of: $0, kAudioDevicePropertyNominalSampleRate, as: Float64.self).first }.flatMap { $0 > 0 ? $0 : nil }
    }

    private static func values<Value: BitwiseCopyable>(of object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, as type: Value.Type) -> [Value] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        return Array(unsafeUninitializedCapacity: Int(size) / MemoryLayout<Value>.stride) { buffer, count in
            let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!)
            count = status == noErr ? Int(size) / MemoryLayout<Value>.stride : 0
        }
    }
}
