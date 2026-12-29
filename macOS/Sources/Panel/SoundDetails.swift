import AVFoundation
import AudioToolbox

/// What the "Metadata" pane shows of a local sound beyond what the library has, read from its file when it's shown. Only what the columns of the list need is stored (`FileDetails`).
struct SoundDetails: Sendable {
    var values: [MetadataField: String] = [:]
    var artwork: Data?

    /// `name` tells Ambisonics ("AmbiX") apart; `sampleRate` and `duration` are the library's.
    @concurrent static func read(_ url: URL, name: String, sampleRate: Double, duration: Double) async -> SoundDetails {
        SoundDetails(values: values(of: url, name: name, sampleRate: sampleRate, duration: duration), artwork: await artwork(of: url))
    }

    /// All but the artwork: also for the columns of the file list (`FileDetails`).
    static func values(of url: URL, name: String, sampleRate: Double, duration: Double) -> [MetadataField: String] {
        var values: [MetadataField: String] = [:]
        /// The first value that isn't empty, unless the field already has one.
        func set(_ field: MetadataField, _ candidates: String?...) {
            guard values[field] == nil else { return }
            if let found = candidates.lazy.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) {
                values[field] = found
            }
        }

        let path = url.path(percentEncoded: false)
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        if size > 0 {
            set(.fileSize, ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            if duration > 0 { set(.bitRate, "\(Int((Double(size) * 8 / duration / 1000).rounded()).formatted()) kbps") }
        }
        set(.created, (attributes?[.creationDate] as? Date)?.formatted(date: .abbreviated, time: .shortened))
        set(.modified, (attributes?[.modificationDate] as? Date)?.formatted(date: .abbreviated, time: .shortened))

        let tags = ChunkReader(url: url)?.tags()
        let audioFile = try? AVAudioFile(forReading: url)
        set(.fileType, fileType(url, tags))
        set(.encoding, tags.flatMap(encoding) ?? audioFile.map { encoding(of: $0.fileFormat) })
        if let audioFile {
            let count = Int(audioFile.fileFormat.channelCount)
            let layout = count == 1 ? "Mono" : count == 2 ? "Stereo" : SourceLayout.detect(url, name: name)?.title
            set(.channels, layout.map { "\(count) · \($0)" } ?? String(count))
        }
        let tracks = AudioMetadata.channelNames(of: url)
        if !tracks.isEmpty { set(.trackNames, tracks.sorted { $0.key < $1.key }.map { "\($0.key + 1) \($0.value)" }.joined(separator: ", ")) }

        if let tags {
            let ixml = tags.ixml, user = XMLTag.block("USER", in: ixml), aswg = XMLTag.block("ASWG", in: ixml)
            func aswgValue(_ name: String) -> String { XMLTag.value(name, in: aswg, ignoringCase: true) }
            let recorder = tags.recorder?.values ?? [:]
            let info = tags.info, text = tags.text
            if let broadcast = tags.broadcast {
                set(.originator, broadcast.originator)
                set(.originatorReference, broadcast.originatorReference)
                set(.originationDate, [broadcast.originationDate, broadcast.originationTime].filter { !$0.isEmpty }.joined(separator: " "))
                if let loudness = broadcast.loudness {
                    var parts = [String(format: "%.1f LUFS", loudness)]
                    if let range = broadcast.loudnessRange { parts.append(String(format: "LRA %.1f LU", range)) }
                    if let peak = broadcast.truePeak { parts.append(String(format: "%.1f dBTP", peak)) }
                    set(.loudness, parts.joined(separator: " · "))
                }
            }
            let rate = frameRate(ixml: ixml, recorderSpeed: recorder["SPEED"])
            if let rate { set(.frameRate, rate.title) }
            if let samples = tags.broadcast?.timeReference, sampleRate > 0, samples > 0 || rate != nil {
                set(.timecode, timecode(samples: samples, sampleRate: sampleRate, rate: rate))
            }
            set(.scene, XMLTag.value("SCENE", in: ixml), recorder["SCENE"])
            set(.take, XMLTag.value("TAKE", in: ixml), recorder["TAKE"])
            set(.tape, XMLTag.value("TAPE", in: ixml), recorder["TAPE"])
            set(.project, XMLTag.value("PROJECT", in: ixml), aswgValue("project"), XMLTag.value("SHOW", in: user))
            let circled = XMLTag.value("CIRCLED", in: ixml).uppercased()
            set(.circled, circled == "TRUE" ? "Yes" : circled == "FALSE" ? "No" : nil)
            set(.notes, XMLTag.value("NOTE", in: ixml), XMLTag.value("NOTES", in: user), aswgValue("notes"), tags.recorder?.note)
            set(.title, XMLTag.value("FXNAME", in: user), XMLTag.value("TRACKTITLE", in: user), aswgValue("fxName"), info["INAM"], text["NAME"])
            set(.keywords, XMLTag.value("KEYWORDS", in: user), info["IKEY"])
            let ucs = [XMLTag.value("CATEGORY", in: user), XMLTag.value("SUBCATEGORY", in: user)].filter { !$0.isEmpty }.joined(separator: "-")
            let aswgCategory = [aswgValue("category"), aswgValue("subCategory")].filter { !$0.isEmpty }.joined(separator: "-")
            set(.ucsCategory, XMLTag.value("CATEGORYFULL", in: user), ucs, aswgCategory)
            set(.catID, XMLTag.value("CATID", in: user), aswgValue("catId"))
            set(.designer, XMLTag.value("DESIGNER", in: user), aswgValue("creatorId"), info["IENG"])
            set(.publisher, XMLTag.value("MANUFACTURER", in: user), XMLTag.value("PUBLISHER", in: user), aswgValue("musicPublisher"))
            set(.microphone, XMLTag.value("MICROPHONE", in: user), XMLTag.value("MICPERSPECTIVE", in: user))
            set(.location, XMLTag.value("LOCATION", in: user), aswgValue("recStudio"))
            set(.artist, XMLTag.value("ARTIST", in: user), info["IART"], text["AUTH"], aswgValue("artist"))
            set(.genre, info["IGNR"], aswgValue("genre"))
            set(.year, XMLTag.value("TRACKYEAR", in: user), info["ICRD"])
            set(.copyright, info["ICOP"], text["(c) "], aswgValue("usageRights"))
            set(.software, info["ISFT"], XMLTag.value("EMBEDDER", in: user))
            set(.comment, info["ICMT"], text["ANNO"])
            set(.library, ChunkReader.library(ixml: ixml, info: info))
            set(.chunks, tags.chunks.joined(separator: ", "))
        }

        // The tags of other formats, and what WAVs and AIFFs didn't have.
        let common = AudioMetadata.infoDictionary(of: url)
        set(.title, common[kAFInfoDictionary_Title])
        set(.artist, common[kAFInfoDictionary_Artist], common[kAFInfoDictionary_Composer])
        set(.library, common[kAFInfoDictionary_Album])
        set(.genre, common[kAFInfoDictionary_Genre])
        set(.year, common[kAFInfoDictionary_Year], common[kAFInfoDictionary_RecordedDate])
        set(.copyright, common[kAFInfoDictionary_Copyright])
        set(.software, common[kAFInfoDictionary_EncodingApplication])
        set(.comment, common[kAFInfoDictionary_Comments])
        return values
    }

    // MARK: Format

    private static func fileType(_ url: URL, _ tags: FileTags?) -> String {
        switch tags?.container {
        case "RIFF": return tags?.broadcast == nil ? "WAV" : "Broadcast WAV (BWF)"
        case "RF64": return "RF64 (WAV)"
        case "BW64": return "BW64 (WAV)"
        case "AIFF": return "AIFF"
        case "AIFC": return "AIFF-C"
        default: break
        }
        switch url.pathExtension.lowercased() {
        case "caf": return "Core Audio Format (CAF)"
        case "flac": return "FLAC"
        case "mp3": return "MP3"
        case "m4a": return "MPEG-4 Audio (M4A)"
        case "aac": return "AAC"
        case "w64": return "Wave64"
        case let other: return other.uppercased()
        }
    }

    private static func encoding(_ tags: FileTags) -> String? {
        if !tags.compression.isEmpty || tags.container == "AIFF" {
            switch tags.compression {
            case "", "NONE", "twos", "sowt", "in24", "in32": return "PCM, integer"
            case "fl32", "FL32", "fl64", "FL64": return "PCM, floating point"
            case "ulaw", "ULAW": return "µ-law"
            case "alaw", "ALAW": return "A-law"
            case "ima4": return "IMA ADPCM"
            default: return tags.compression
            }
        }
        guard !tags.container.isEmpty, tags.formatTag != 0 else { return nil }
        let format = tags.formatTag == 0xFFFE ? tags.subFormat : tags.formatTag
        switch format {
        case 1: return tags.validBits > 0 && tags.formatTag == 0xFFFE ? "PCM, integer (\(tags.validBits) bits used)" : "PCM, integer"
        case 3: return "PCM, floating point"
        case 2, 0x11: return "ADPCM"
        case 6: return "A-law"
        case 7: return "µ-law"
        case 0x55: return "MP3"
        default: return String(format: "Format 0x%04X", format)
        }
    }

    private static func encoding(of format: AVAudioFormat) -> String {
        let description = format.streamDescription.pointee
        switch description.mFormatID {
        case kAudioFormatLinearPCM: return description.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? "PCM, floating point" : "PCM, integer"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD: return "AAC"
        case kAudioFormatAppleLossless: return "Apple Lossless (ALAC)"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatOpus: return "Opus"
        default:
            let code = withUnsafeBytes(of: description.mFormatID.bigEndian) { String(decoding: $0, as: UTF8.self) }
            return code.trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: Timecode

    struct FrameRate: Equatable {
        let fps: Double
        let dropFrame: Bool

        var title: String {
            // "29.97" as on every recorder, whatever the language.
            var number = String(format: "%.3f", fps)
            while number.hasSuffix("0") { number.removeLast() }
            if number.hasSuffix(".") { number.removeLast() }
            return dropFrame ? "\(number) fps drop frame" : "\(number) fps"
        }
    }

    /// iXML's `<SPEED>` ("30000/1001", "DF"), or else a recorder's "sSPEED=029.970-DF".
    static func frameRate(ixml: String, recorderSpeed: String?) -> FrameRate? {
        let speed = XMLTag.block("SPEED", in: ixml)
        let rate = XMLTag.value("TIMECODE_RATE", in: speed)
        if !rate.isEmpty {
            let parts = rate.split(separator: "/").compactMap { Double($0) }
            let fps = parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : parts.first
            if let fps, fps > 0 { return FrameRate(fps: fps, dropFrame: XMLTag.value("TIMECODE_FLAG", in: speed).uppercased() == "DF") }
        }
        guard let recorderSpeed, let match = recorderSpeed.firstMatch(of: /([0-9]+(?:\.[0-9]+)?)(?:-(ND|DF))?/),
              let fps = Double(match.output.1), fps > 0 else { return nil }
        return FrameRate(fps: fps, dropFrame: match.output.2 == "DF")
    }

    /// "01:02:03:04" with a frame rate ("01:02:03;04" drop frame), or else "01:02:03.042".
    static func timecode(samples: UInt64, sampleRate: Double, rate: FrameRate?) -> String {
        let seconds = Double(samples) / sampleRate
        guard let rate else {
            let total = Int(seconds), milliseconds = Int(((seconds - Double(total)) * 1000).rounded(.down))
            return String(format: "%02d:%02d:%02d.%03d", total / 3600 % 24, total / 60 % 60, total % 60, milliseconds)
        }
        let nominal = max(1, Int(rate.fps.rounded()))
        var frames = Int((seconds * rate.fps + 1e-6).rounded(.down))
        if rate.dropFrame, nominal % 30 == 0 {
            // Two frame numbers (four at 60) are skipped each minute, but every tenth.
            let dropped = nominal / 15
            let perTenMinutes = Int((rate.fps * 600).rounded()), perMinute = nominal * 60 - dropped
            let tens = frames / perTenMinutes, rest = frames % perTenMinutes
            frames += dropped * 9 * tens + (rest > dropped ? dropped * ((rest - dropped) / perMinute) : 0)
        }
        let separator = rate.dropFrame && nominal % 30 == 0 ? ";" : ":"
        return String(format: "%02d:%02d:%02d%@%02d", frames / (nominal * 3600) % 24, frames / (nominal * 60) % 60, frames / nominal % 60,
                      separator, frames % nominal)
    }
}
