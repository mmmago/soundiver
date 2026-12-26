import AVFoundation

extension AVAudioPCMBuffer {
    /// The buffer is `frames` of the file, in `portion`: its gain rises over the first `length` frames of the portion, and falls over the
    /// last, so that the portion doesn't click where it starts and ends.
    func fadeEdges(of portion: Range<Int>, over length: Int, frames: Range<Int>) {
        guard frames.lowerBound < portion.lowerBound + length || frames.upperBound > portion.upperBound - length,
              let channels = floatChannelData else { return }
        for (index, frame) in frames.enumerated() {
            let distance = min(frame - portion.lowerBound, portion.upperBound - 1 - frame)
            guard distance < length else { continue }
            // Raised cosine: smooth at both ends.
            let level = Float(0.5 - 0.5 * cos(.pi * Double(max(0, distance)) / Double(length)))
            for channel in 0..<Int(format.channelCount) { channels[channel][index] *= level }
        }
    }
}
