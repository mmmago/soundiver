import AppKit
import Carbon

/// Talks to Logic Pro using its built-in Advanced Spot Region Apple Event (`'aUeV'` / `'Spt2'`).
/// Requires macOS Automation permission (`com.apple.security.automation.apple-events`).
enum LogicClient {
    static let bundleIdentifier = "com.apple.logic10"

    static let eventClass = fourCC("aUeV")
    static let eventID = fourCC("Spt2")

    private static let modeKey = fourCC("sPmo")
    private static let fileKey = fourCC("sPfi")
    private static let regionKey = fourCC("sPrg")
    private static let versionKey = fourCC("sPve")
    private static let startSampleKey = fourCC("sPss")
    private static let endSampleKey = fourCC("sPst")
    private static let sampleRateKey = fourCC("sPsr")
    private static let frameRateKey = fourCC("sPfr")
    private static let smpteOffsetKey = fourCC("sPso")
    private static let fsRefType = fourCC("fsrf")

    private static let modeSpotAtPlayheadOrMarquee: Int32 = 2
    private static let modeQuerySong: Int32 = 4

    struct SongInfo: Equatable, Sendable {
        let sampleRate: Double
        let frameRate: Int
        let smpteOffset: String
    }

    static func fourCC(_ text: String) -> OSType {
        text.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }

    /// Queries the open Logic Pro project's sample rate, frame rate and SMPTE start offset.
    static func querySong() throws -> SongInfo {
        let reply = try send(mode: modeQuerySong)
        defer { var copy = reply; AEDisposeDesc(&copy) }

        var copy = reply
        var rate: Int32 = 0
        var frameRate: Int32 = 0
        var actualType: DescType = 0
        var actualSize = 0

        let rateStatus = AEGetParamPtr(&copy, sampleRateKey, DescType(typeSInt32), &actualType, &rate, MemoryLayout<Int32>.size, &actualSize)
        guard rateStatus == noErr, rate > 0 else {
            throw LogicError.refused("couldn't read the project's sample rate")
        }
        _ = AEGetParamPtr(&copy, frameRateKey, DescType(typeSInt32), &actualType, &frameRate, MemoryLayout<Int32>.size, &actualSize)

        var offsetBuffer = [UInt8](repeating: 0, count: 64)
        let offsetStatus = AEGetParamPtr(&copy, smpteOffsetKey, DescType(typeUTF8Text), &actualType, &offsetBuffer, offsetBuffer.count, &actualSize)
        let offset = offsetStatus == noErr ? (String(bytes: offsetBuffer[..<min(actualSize, offsetBuffer.count)], encoding: .utf8) ?? "") : ""
        return SongInfo(sampleRate: Double(rate), frameRate: Int(frameRate), smpteOffset: offset)
    }

    /// Places `file` on the selected track in Logic Pro at the playhead (or at the Marquee selection if active),
    /// naming the new region `name`.
    static func spotFile(_ file: URL, name: String) throws {
        guard let fsRefData = SDLogicFSRefData(file) else {
            throw LogicError.refused("couldn't locate \(file.lastPathComponent)")
        }
        let nameBytes = Array(name.utf8)

        let reply = try send(mode: modeSpotAtPlayheadOrMarquee) { event in
            let fileErr = fsRefData.withUnsafeBytes { bytes in
                AEPutParamPtr(&event, fileKey, fsRefType, bytes.baseAddress, bytes.count)
            }
            guard fileErr == noErr else { throw error(forStatus: fileErr) }

            var version: Int32 = 1
            let verErr = AEPutParamPtr(&event, versionKey, DescType(typeSInt32), &version, MemoryLayout<Int32>.size)
            guard verErr == noErr else { throw error(forStatus: verErr) }

            var zero: Int32 = 0
            _ = AEPutParamPtr(&event, startSampleKey, DescType(typeSInt32), &zero, MemoryLayout<Int32>.size)
            _ = AEPutParamPtr(&event, endSampleKey, DescType(typeSInt32), &zero, MemoryLayout<Int32>.size)

            let nameErr = nameBytes.withUnsafeBytes { bytes in
                AEPutParamPtr(&event, regionKey, DescType(typeUTF8Text), bytes.baseAddress, bytes.count)
            }
            guard nameErr == noErr else { throw error(forStatus: nameErr) }
        }
        var copy = reply
        AEDisposeDesc(&copy)
    }

    static func error<Status: BinaryInteger>(forStatus status: Status) -> LogicError {
        switch Int(status) {
        case Int(procNotFound): .notRunning
        case Int(errAEEventNotPermitted), -1744: .notPermitted
        case Int(fnOpnErr): .noProject
        case Int(errAETimeout): .refused("Logic Pro didn't answer in time")
        default: .refused("Apple Event error \(status)")
        }
    }

    private static func send(mode: Int32, configure: (inout AppleEvent) throws -> Void = { _ in }) throws -> AppleEvent {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty else {
            throw LogicError.notRunning
        }

        let bundleBytes = Array(bundleIdentifier.utf8)
        var target = AEAddressDesc()
        let descStatus = bundleBytes.withUnsafeBytes { bytes in
            AECreateDesc(DescType(typeApplicationBundleID), bytes.baseAddress, bytes.count, &target)
        }
        guard descStatus == noErr else { throw error(forStatus: descStatus) }
        defer { AEDisposeDesc(&target) }

        let permission = AEDeterminePermissionToAutomateTarget(&target, eventClass, eventID, true)
        guard permission == noErr else { throw error(forStatus: permission) }

        var event = AppleEvent()
        let createStatus = AECreateAppleEvent(eventClass, eventID, &target, AEReturnID(kAutoGenerateReturnID), AETransactionID(kAnyTransactionID), &event)
        guard createStatus == noErr else { throw error(forStatus: createStatus) }
        defer { AEDisposeDesc(&event) }

        var modeValue = mode
        let modeStatus = AEPutParamPtr(&event, modeKey, DescType(typeSInt32), &modeValue, MemoryLayout<Int32>.size)
        guard modeStatus == noErr else { throw error(forStatus: modeStatus) }

        try configure(&event)

        var reply = AppleEvent()
        // 60 ticks/s -> 1800 ticks = 30 seconds.
        let sendStatus = AESendMessage(&event, &reply, AESendMode(kAEWaitReply | kAECanInteract), 1800)
        guard sendStatus == noErr else {
            AEDisposeDesc(&reply)
            throw error(forStatus: sendStatus)
        }

        var errorNumber: Int32 = 0
        var actualType: DescType = 0
        var actualSize = 0
        if AEGetParamPtr(&reply, AEKeyword(keyErrorNumber), DescType(typeSInt32), &actualType, &errorNumber, MemoryLayout<Int32>.size, &actualSize) == noErr,
           errorNumber != 0 {
            AEDisposeDesc(&reply)
            throw error(forStatus: OSStatus(errorNumber))
        }
        return reply
    }
}
