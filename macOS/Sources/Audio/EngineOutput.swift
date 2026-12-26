import AVFoundation

extension AVAudioEngine {
    /// The device the engine plays on.
    var outputDeviceID: AudioDeviceID? {
        guard let unit = outputNode.audioUnit else { return nil }
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size)
        return status == noErr ? id : nil
    }

    /// While it's stopped.
    func setOutputDeviceID(_ id: AudioDeviceID) -> Bool {
        guard let unit = outputNode.audioUnit else { return false }
        var id = id
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }
}
