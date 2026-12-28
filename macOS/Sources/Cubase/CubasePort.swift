import CoreMIDI
import Foundation

/// The virtual MIDI port that Cubase's script (`CubaseRemoteScript`) looks for: a source and a destination of the same name. It's there from
/// the moment Cubase is chosen until the app quits: Cubase takes a few seconds to notice it.
final class CubasePort: @unchecked Sendable {
    /// What the script looks for.
    static let name = "Soundiver Spot"
    /// The tests' has another name, never to reach the project open in Cubase.
    static let shared = CubasePort(name: UserDefaults.standard.string(forKey: "cubasePort") ?? name)

    private let name: String
    private let lock = NSLock()
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    private var destination = MIDIEndpointRef()
    private var opened: ContinuousClock.Instant?
    /// Of the message being received, without its first byte.
    private var message: [UInt8] = []

    private(set) lazy var link = CubaseLink { [weak self] in self?.send($0) }

    init(name: String) { self.name = name }

    deinit { if client != 0 { MIDIClientDispose(client) } }

    /// Returns since when it's there.
    @discardableResult
    func open() throws -> ContinuousClock.Instant {
        try lock.withLock {
            if let opened { return opened }
            _ = link
            var status = MIDIClientCreateWithBlock("Soundiver Spot" as CFString, &client, nil)
            if status == noErr { status = MIDISourceCreate(client, name as CFString, &source) }
            if status == noErr {
                status = MIDIDestinationCreateWithBlock(client, name as CFString, &destination) { [weak self] list, _ in self?.receive(list) }
            }
            guard status == noErr else {
                if client != 0 { MIDIClientDispose(client) }
                client = 0
                throw CubaseError.refused("MIDI isn't available (error \(status))")
            }
            let now = ContinuousClock.now
            opened = now
            return now
        }
    }

    private func send(_ json: Data) {
        let bytes: [UInt8] = [0xF0, 0x7D] + json + [0xF7]
        let size = MemoryLayout<MIDIPacketList>.size + bytes.count
        let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<MIDIPacketList>.alignment)
        defer { memory.deallocate() }
        let list = memory.assumingMemoryBound(to: MIDIPacketList.self)
        MIDIPacketListAdd(list, size, MIDIPacketListInit(list), 0, bytes.count, bytes)
        MIDIReceived(source, list)
    }

    /// On MIDI's own thread, always the same. An answer can come in several packets.
    private func receive(_ list: UnsafePointer<MIDIPacketList>) {
        let start = MemoryLayout<MIDIPacket>.offset(of: \.data)!
        for packet in list.unsafeSequence() {
            for byte in UnsafeRawBufferPointer(start: UnsafeRawPointer(packet) + start, count: Int(packet.pointee.length)) {
                switch byte {
                case 0xF0: message = []
                case 0xF7:
                    // After the id of the maker, 7D: "for research".
                    link.receive(Data(message.dropFirst()))
                    message = []
                case ..<0x80: message.append(byte)
                default: break
                }
            }
        }
    }
}
