import AVFoundation

/// Writes a Broadcast WAV. The description goes in its "bext" chunk, where Pro Tools and sound libraries look for it.
final class WAVWriter {
    enum Encoding: Sendable {
        case int16, int24, float32
        var bytes: Int { switch self { case .int16: 2; case .int24: 3; case .float32: 4 } }
    }

    private let handle: FileHandle
    private let encoding: Encoding
    private let channels: Int
    private var dataBytes = 0
    private let headerSize: Int
    private var random = SystemRandomNumberGenerator()

    /// `speakers` is the WAV channel mask: which speaker each channel is for. 0 when unknown.
    init(url: URL, sampleRate: Int, channels: Int, encoding: Encoding, description: String, speakers: UInt32 = 0) throws {
        self.encoding = encoding
        self.channels = channels
        let frameSize = channels * encoding.bytes
        let isFloat = encoding == .float32

        var header = Data("RIFF".utf8) + Data(count: 4) + Data("WAVE".utf8)
        var bext = Data(count: 602)
        func put(_ text: String, at offset: Int, limit: Int) {
            let bytes = Data(text.utf8.prefix(limit))
            bext.replaceSubrange(offset..<offset + bytes.count, with: bytes)
        }
        let timestamp = Date.ISO8601FormatStyle(timeZone: .current)
        put(description, at: 0, limit: 256)
        put("Soundiver", at: 256, limit: 32)
        put(Date.now.formatted(timestamp.year().month().day()), at: 320, limit: 10)
        put(Date.now.formatted(timestamp.time(includingFractionalSeconds: false)), at: 330, limit: 8)
        bext[346] = 1
        header.append(chunk: "bext", bext)

        let isExtensible = channels > 2
        var fmt = Data()
        fmt.append(UInt16(isExtensible ? 0xFFFE : isFloat ? 3 : 1))
        fmt.append(UInt16(channels))
        fmt.append(UInt32(sampleRate))
        fmt.append(UInt32(sampleRate * frameSize))
        fmt.append(UInt16(frameSize))
        fmt.append(UInt16(encoding.bytes * 8))
        if isExtensible {
            fmt.append(UInt16(22))
            fmt.append(UInt16(encoding.bytes * 8))
            fmt.append(speakers)
            fmt.append(UInt16(isFloat ? 3 : 1))
            fmt.append(contentsOf: [0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
        }
        header.append(chunk: "fmt ", fmt)
        header.append(contentsOf: Data("data".utf8) + Data(count: 4))
        headerSize = header.count

        try header.write(to: url)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    /// Takes as many channels of the buffer as the file has, from `first` on.
    func write(_ buffer: AVAudioPCMBuffer, from first: Int = 0) throws {
        let frames = Int(buffer.frameLength)
        let samples = buffer.floatChannelData!
        let stride = encoding.bytes
        var bytes = Data(count: frames * channels * stride)
        bytes.withUnsafeMutableBytes { raw in
            var offset = 0
            for frame in 0..<frames {
                for channel in 0..<channels {
                    let sample = samples[first + channel][frame]
                    switch encoding {
                    case .float32:
                        raw.storeBytes(of: sample.bitPattern.littleEndian, toByteOffset: offset, as: UInt32.self)
                    case .int24:
                        let value = Int32((Double(sample) * 8_388_608).rounded().clamped(-8_388_608, 8_388_607))
                        raw[offset] = UInt8(truncatingIfNeeded: value)
                        raw[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
                        raw[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
                    case .int16:
                        // Triangular dither: going down to 16 bits otherwise distorts quiet sounds.
                        let dither = sample == 0 ? 0 : Double.random(in: -0.5...0.5, using: &random) + Double.random(in: -0.5...0.5, using: &random)
                        let value = Int16((Double(sample) * 32768 + dither).rounded().clamped(-32768, 32767))
                        raw.storeBytes(of: value.littleEndian, toByteOffset: offset, as: Int16.self)
                    }
                    offset += stride
                }
            }
        }
        dataBytes += bytes.count
        guard headerSize + dataBytes < Int(UInt32.max) - 16 else { throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSLocalizedDescriptionKey: "This is over 4 GB. Select a portion of the file."]) }
        try handle.write(contentsOf: bytes)
    }

    func close() throws {
        if dataBytes & 1 == 1 { try handle.write(contentsOf: Data([0])) }
        var size = Data()
        size.append(UInt32(headerSize + dataBytes + (dataBytes & 1) - 8))
        try handle.seek(toOffset: 4)
        try handle.write(contentsOf: size)
        size = Data()
        size.append(UInt32(dataBytes))
        try handle.seek(toOffset: UInt64(headerSize - 4))
        try handle.write(contentsOf: size)
        try handle.close()
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
    mutating func append(chunk name: String, _ content: Data) {
        append(contentsOf: Data(name.utf8))
        append(UInt32(content.count))
        append(content)
    }
}

extension Comparable {
    func clamped(_ low: Self, _ high: Self) -> Self { min(max(self, low), high) }
}
