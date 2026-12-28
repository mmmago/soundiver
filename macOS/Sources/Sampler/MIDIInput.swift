import CoreMIDI
import Foundation
import Observation

/// The MIDI devices of the Mac, as they come and go, and what those chosen send. Only once `start` was called: with the sampler's window.
@MainActor @Observable
final class MIDIInput {
    private(set) var sources: [MIDISource] = []
    private(set) var error: String?
    var choice: MIDIChoice {
        didSet {
            guard choice != oldValue else { return }
            choiceChanged(choice)
            connect()
        }
    }
    @ObservationIgnored var choiceChanged: (MIDIChoice) -> Void = { _ in }
    @ObservationIgnored var received: (MIDIMessage) -> Void = { _ in }

    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var port = MIDIPortRef()
    @ObservationIgnored private var endpoints: [Int32: MIDIEndpointRef] = [:]
    @ObservationIgnored private var connected: [Int32: MIDIEndpointRef] = [:]

    init(choice: MIDIChoice) { self.choice = choice }

    func start() {
        guard client == 0 else { return }
        let status = Self.open(&client, &port, changed: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }, received: { [weak self] messages in
            // In the order they came.
            DispatchQueue.main.async { MainActor.assumeIsolated { messages.forEach { self?.received($0) } } }
        })
        error = status == noErr ? nil : "MIDI isn't available (error \(status))"
        guard status == noErr else { return stop() }
        refresh()
    }

    func stop() {
        // Its port and connections go with it.
        if client != 0 { MIDIClientDispose(client) }
        client = 0
        port = 0
        connected = [:]
    }

    /// Outside of the main actor: MIDI calls these blocks on its own threads.
    private nonisolated static func open(_ client: inout MIDIClientRef, _ port: inout MIDIPortRef, changed: @escaping @Sendable () -> Void,
                                         received: @escaping @Sendable ([MIDIMessage]) -> Void) -> OSStatus {
        let status = MIDIClientCreateWithBlock("Soundiver" as CFString, &client) { notification in
            if notification.pointee.messageID == .msgSetupChanged { changed() }
        }
        guard status == noErr else { return status }
        return MIDIInputPortCreateWithProtocol(client, "Sampler" as CFString, ._1_0, &port) { list, _ in
            let messages = MIDIMessage.messages(in: list)
            if !messages.isEmpty { received(messages) }
        }
    }

    private func refresh() {
        guard client != 0 else { return }
        endpoints = [:]
        sources = (0..<MIDIGetNumberOfSources()).compactMap { index in
            let endpoint = MIDIGetSource(index)
            var id: Int32 = 0, isOffline: Int32 = 0, name: Unmanaged<CFString>?
            guard endpoint != 0, MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &id) == noErr else { return nil }
            MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyOffline, &isOffline)
            guard isOffline == 0 else { return nil }
            MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name)
            let title = name.map { $0.takeRetainedValue() as String } ?? "MIDI Device"
            // Soundiver's own, for Cubase (`CubasePort`).
            guard title != "Soundiver Spot" else { return nil }
            endpoints[id] = endpoint
            return MIDISource(id: id, name: title)
        }
        // Plugged in elsewhere, a device can come back with another id.
        if case .source(let chosen) = choice, !sources.contains(chosen), let same = sources.first(where: { $0.name == chosen.name }) { choice = .source(same) }
        connect()
    }

    private func connect() {
        guard port != 0 else { return }
        let wanted = endpoints.filter { id, _ in
            switch choice {
            case .all: true
            case .none: false
            case .source(let source): source.id == id
            }
        }
        for (id, endpoint) in connected where wanted[id] != endpoint {
            MIDIPortDisconnectSource(port, endpoint)
            // The release of its keys won't come.
            received(.allNotesOff)
        }
        for (id, endpoint) in wanted where connected[id] != endpoint { MIDIPortConnectSource(port, endpoint, nil) }
        connected = wanted
    }
}

extension MIDIMessage {
    /// Read on the MIDI thread.
    static func messages(in list: UnsafePointer<MIDIEventList>) -> [MIDIMessage] {
        var result: [MIDIMessage] = []
        for packet in list.unsafeSequence() {
            var skipped = 0
            for word in packet.words() {
                if skipped > 0 {
                    skipped -= 1
                    continue
                }
                MIDIMessage(word: word).map { result.append($0) }
                skipped = wordCounts[Int(word >> 28)] - 1
            }
        }
        return result
    }

    /// How many words a message takes, by type.
    private static let wordCounts = [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4]
}
