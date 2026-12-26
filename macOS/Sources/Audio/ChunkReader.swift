import Foundation

/// Walks the chunks of a WAV (RIFF, RF64, BW64) or AIFF file without reading its audio.
final class ChunkReader {
    private let handle: FileHandle
    private let size: UInt64
    private let header: Data

    init?(url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return nil }
        self.handle = handle
        self.size = size
        header = Self.read(handle, at: 0, count: 12)
        guard header.count == 12 else { return nil }
    }

    deinit { try? handle.close() }

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) -> Data {
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: count) else { return Data() }
        return data
    }

    /// `body` gets each chunk's name, the offset of its content and its size, and returns the size to skip, or nil to stop.
    private func walk(bigEndian: Bool, _ body: (String, UInt64, UInt64) -> UInt64?) {
        var offset: UInt64 = 12
        while offset + 8 <= size {
            let head = Self.read(handle, at: offset, count: 8)
            guard head.count == 8 else { return }
            let length = UInt64(head.uint32(4, bigEndian: bigEndian))
            guard let skip = body(head.ascii(0, 4), offset + 8, length) else { return }
            offset += 8 + skip + (skip & 1)
        }
    }

    private func content(_ offset: UInt64, _ length: UInt64, limit: Int = 1 << 20) -> Data {
        Self.read(handle, at: offset, count: min(Int(length), limit))
    }

    private var isRIFF: Bool { ["RIFF", "RF64", "BW64"].contains(header.ascii(0, 4)) && header.ascii(8, 4) == "WAVE" }
    private var isAIFF: Bool { header.ascii(0, 4) == "FORM" && ["AIFF", "AIFC"].contains(header.ascii(8, 4)) }

    func riff() -> AudioMetadata? {
        guard isRIFF else { return nil }
        var metadata = AudioMetadata()
        var blockSize = 0
        var dataSize: UInt64?
        var largeDataSize: UInt64?
        var isPCM = false
        var broadcast = "", ixml = ""
        var info: [String: String] = [:]
        walk(bigEndian: false) { name, offset, length in
            switch name {
            case "ds64":
                let ds64 = content(offset, length)
                if ds64.count >= 16 { largeDataSize = ds64.uint64(8) }
            case "fmt ":
                let fmt = content(offset, length)
                guard fmt.count >= 16 else { return nil }
                isPCM = [1, 3, 0xFFFE].contains(fmt.uint16(0))
                metadata.channels = Int(fmt.uint16(2))
                metadata.sampleRate = Double(fmt.uint32(4))
                blockSize = Int(fmt.uint16(12))
                metadata.bitDepth = Int(fmt.uint16(14))
            case "data":
                // A recorder that lost power leaves a size of 0 or -1: the audio then goes to the end of the file.
                var bytes = length == 0xFFFF_FFFF ? largeDataSize ?? .max : length
                if bytes == 0 || offset + min(bytes, size) > size { bytes = size - offset }
                dataSize = bytes
                return bytes
            case "bext": broadcast = content(offset, min(length, 256)).text
            case "iXML": ixml = content(offset, length).text
            case "LIST":
                let list = content(offset, length)
                if list.ascii(0, 4) == "INFO" { info = Self.info(list) }
            default: break
            }
            return length
        }
        // Compressed WAVs need Core Audio to know their length.
        guard isPCM, blockSize > 0, let dataSize else { return nil }
        metadata.duration = Double(dataSize / UInt64(blockSize)) / metadata.sampleRate
        // iXML's note comes first when the recorder wrote both: its copy in "bext" may be cut.
        let recorder = RecorderFields(broadcast)
        let comment = ["ICMT", "ISBJ", "INAM"].compactMap { info[$0] }.first { !$0.isEmpty } ?? ""
        let candidates = [recorder == nil ? broadcast.oneLine : "", Self.tag("DESCRIPTION", in: ixml), Self.tag("NOTE", in: ixml), recorder?.note ?? "", comment]
        metadata.description = candidates.first { !$0.isEmpty } ?? ""
        metadata.library = Self.library(ixml: ixml, info: info)
        return metadata
    }

    /// The names of the channels of a WAV, in its iXML's track list or else in the recorder's fields of "bext".
    func channelNames() -> [Int: String] {
        guard isRIFF else { return [:] }
        var broadcast = "", ixml = ""
        walk(bigEndian: false) { name, offset, length in
            switch name {
            case "bext": broadcast = content(offset, min(length, 256)).text
            case "iXML": ixml = content(offset, length).text
            default: break
            }
            return length
        }
        let names = Self.trackNames(ixml: ixml)
        return names.isEmpty ? RecorderFields(broadcast)?.tracks ?? [:] : names
    }

    /// `<TRACK>`s with a `<NAME>`, at their `<INTERLEAVE_INDEX>` (their place in the file), or else their `<CHANNEL_INDEX>`.
    static func trackNames(ixml: String) -> [Int: String] {
        var names: [Int: String] = [:]
        for track in ixml.matches(of: /<TRACK>(.*?)<\/TRACK>/.dotMatchesNewlines()) {
            let body = String(track.output.1)
            let name = tag("NAME", in: body)
            guard !name.isEmpty, let index = Int(tag("INTERLEAVE_INDEX", in: body)) ?? Int(tag("CHANNEL_INDEX", in: body)), index >= 1 else { continue }
            names[index - 1] = name
        }
        return names
    }

    func aiff() -> AudioMetadata? {
        guard isAIFF else { return nil }
        var metadata = AudioMetadata()
        var frames: UInt32 = 0
        var annotation = "", name = ""
        walk(bigEndian: true) { chunk, offset, length in
            switch chunk {
            case "COMM":
                let comm = content(offset, length)
                guard comm.count >= 18 else { return nil }
                metadata.channels = Int(comm.uint16(0, bigEndian: true))
                frames = comm.uint32(2, bigEndian: true)
                metadata.bitDepth = Int(comm.uint16(6, bigEndian: true))
                // The sample rate is an 80-bit float.
                let exponent = Int(comm.uint16(8, bigEndian: true) & 0x7FFF) - 16383 - 31
                metadata.sampleRate = Double(comm.uint32(10, bigEndian: true)) * pow(2, Double(exponent))
            case "ANNO" where annotation.isEmpty: annotation = content(offset, length).text.oneLine
            case "NAME": name = content(offset, length).text.oneLine
            default: break
            }
            return length
        }
        guard metadata.sampleRate > 0 else { return nil }
        metadata.duration = Double(frames) / metadata.sampleRate
        metadata.description = annotation.isEmpty ? name : annotation
        return metadata
    }

    /// The tags of a RIFF INFO list ("ICMT", "IPRD"…), each on one line.
    private static func info(_ list: Data) -> [String: String] {
        var tags: [String: String] = [:]
        var offset = 4
        while offset + 8 <= list.count {
            let length = Int(list.uint32(offset + 4))
            guard offset + 8 + length <= list.count else { break }
            let start = list.startIndex + offset + 8
            tags[list.ascii(offset, 4)] = Data(list[start..<start + length]).text.oneLine
            offset += 8 + length + (length & 1)
        }
        return tags.filter { !$0.value.isEmpty }
    }

    private static func tag(_ name: String, in xml: String) -> String { XMLTag.value(name, in: xml) }

    /// The library named in iXML by UCS (Soundminer, BaseHead…) or ASWG, or else RIFF INFO's product.
    static func library(ixml: String, info: [String: String]) -> String {
        let candidates = [XMLTag.value("LIBRARY", in: XMLTag.block("USER", in: ixml)),
                          XMLTag.value("library", in: XMLTag.block("ASWG", in: ixml), ignoringCase: true), info["IPRD"] ?? ""]
        return candidates.first { !$0.isEmpty } ?? ""
    }

    // MARK: Tags

    /// What the panel shows of a WAV or an AIFF: its chunks as they are. nil for other formats.
    func tags() -> FileTags? {
        if isRIFF { return riffTags() }
        if isAIFF { return aiffTags() }
        return nil
    }

    private func riffTags() -> FileTags {
        var tags = FileTags(container: header.ascii(0, 4))
        var largeDataSize: UInt64?
        walk(bigEndian: false) { name, offset, length in
            tags.chunks.append(name.trimmingCharacters(in: .whitespaces))
            switch name {
            case "ds64":
                let ds64 = content(offset, length)
                if ds64.count >= 16 { largeDataSize = ds64.uint64(8) }
            case "fmt ":
                let fmt = content(offset, length)
                guard fmt.count >= 16 else { return length }
                tags.formatTag = fmt.uint16(0)
                if tags.formatTag == 0xFFFE, fmt.count >= 40 {
                    tags.validBits = Int(fmt.uint16(18))
                    tags.channelMask = fmt.uint32(20)
                    tags.subFormat = fmt.uint16(24)
                }
            case "data":
                var bytes = length == 0xFFFF_FFFF ? largeDataSize ?? .max : length
                if bytes == 0 || offset + min(bytes, size) > size { bytes = size - offset }
                return bytes
            case "bext": tags.broadcast = Self.broadcast(content(offset, length, limit: 1 << 16))
            case "iXML": tags.ixml = content(offset, length).text
            case "LIST":
                let list = content(offset, length)
                if list.ascii(0, 4) == "INFO" { tags.info = Self.info(list) }
            default: break
            }
            return length
        }
        return tags
    }

    private func aiffTags() -> FileTags {
        var tags = FileTags(container: header.ascii(8, 4))
        walk(bigEndian: true) { chunk, offset, length in
            tags.chunks.append(chunk.trimmingCharacters(in: .whitespaces))
            switch chunk {
            case "COMM":
                let comm = content(offset, length)
                if comm.count >= 22 { tags.compression = comm.ascii(18, 4) }
            case "NAME", "AUTH", "(c) ", "ANNO":
                let text = content(offset, length).text.oneLine
                if !text.isEmpty, tags.text[chunk] == nil { tags.text[chunk] = text }
            default: break
            }
            return length
        }
        return tags
    }

    /// EBU Tech 3285: the fields of a "bext" chunk, its loudness from version 2.
    private static func broadcast(_ data: Data) -> BroadcastExtension? {
        guard data.count >= 348 else { return nil }
        func text(_ offset: Int, _ length: Int) -> String {
            guard data.count >= offset + length else { return "" }
            return Data(data[data.startIndex + offset..<data.startIndex + offset + length]).text.oneLine
        }
        let version = Int(data.uint16(346))
        func loudness(_ offset: Int) -> Double? {
            guard version >= 2, data.count >= offset + 2 else { return nil }
            let value = Int16(bitPattern: data.uint16(offset))
            return value == 0x7FFF ? nil : Double(value) / 100
        }
        var history = ""
        if data.count > 602 { history = Data(data[(data.startIndex + 602)...]).text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let timeReference = UInt64(data.uint32(338)) | UInt64(data.uint32(342)) << 32
        // Version 2 says 0 for "not measured" as often as 0x7FFF.
        let measured = loudness(412).flatMap { $0 == 0 ? nil : $0 }
        return BroadcastExtension(rawDescription: Data(data.prefix(256)).text, originator: text(256, 32), originatorReference: text(288, 32),
                                  originationDate: text(320, 10), originationTime: text(330, 8), timeReference: timeReference,
                                  version: version, loudness: measured, loudnessRange: measured == nil ? nil : loudness(414),
                                  truePeak: measured == nil ? nil : loudness(416), codingHistory: history)
    }
}

private extension Data {
    func integer<T: FixedWidthInteger>(_ offset: Int, bigEndian: Bool) -> T {
        guard offset + MemoryLayout<T>.size <= count else { return 0 }
        let value = withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
        return bigEndian ? T(bigEndian: value) : T(littleEndian: value)
    }
    func uint16(_ offset: Int, bigEndian: Bool = false) -> UInt16 { integer(offset, bigEndian: bigEndian) }
    func uint32(_ offset: Int, bigEndian: Bool = false) -> UInt32 { integer(offset, bigEndian: bigEndian) }
    func uint64(_ offset: Int) -> UInt64 { integer(offset, bigEndian: false) }
    func ascii(_ offset: Int, _ length: Int) -> String {
        guard offset + length <= count else { return "" }
        return String(decoding: self[startIndex + offset..<startIndex + offset + length], as: UTF8.self)
    }
    /// Up to the first zero byte. Older files aren't in UTF-8.
    var text: String {
        let bytes = prefix { $0 != 0 }
        return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1) ?? ""
    }
}
