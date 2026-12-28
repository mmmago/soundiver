import Foundation

/// Soundiver's MIDI Remote script for Cubase 12 and later, in JavaScript (ES5): Cubase has no other way in. It's written in Cubase's
/// "Driver Scripts", which it reads when it starts. It answers `CubaseClient` over `CubasePort`, in system exclusive messages: the same
/// lines of JSON as the other DAWs' extensions, in plain ASCII.
enum CubaseRemoteScript {
    /// Raised when the script changes: an older one, still running in Cubase, asks for a restart.
    static let version = 1

    /// "vendor/device/vendor_device.js": Cubase asks for these names.
    static var folder: URL {
        URL.documentsDirectory.appending(path: "Steinberg/Cubase/MIDI Remote/Driver Scripts/Local/soundiver/spot", directoryHint: .isDirectory)
    }
    static let filename = "soundiver_spot.js"

    /// Writes the script, unless it's already there. Returns whether it was written.
    @discardableResult
    static func install(to folder: URL = folder) throws -> Bool {
        let file = folder.appending(path: filename)
        let data = Data(source.utf8)
        if (try? Data(contentsOf: file)) == data { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return true
    }

    /// The script can't import a file, but it can press Cubase's own commands: Soundiver puts the file on the clipboard, and has it pasted.
    /// Cubase runs a command when its value goes up to 1, but it only looks at the values now and then: up and down too fast, nothing happens.
    /// `mOnValueChange` says when it has seen one: only then does it go back to 0, and does the press count.
    static let source = #"""
    // Soundiver's MIDI Remote script: lets Soundiver place sounds on the track selected in Cubase.
    // Written by Soundiver, which replaces it when it changes. There is nothing to set up nor to map here.
    var api = require('midiremote_api_v1')

    var VERSION = \#(version)
    var driver = api.makeDeviceDriver('Soundiver', 'Spot', 'Soundiver')
    var input = driver.mPorts.makeMidiInput('In')
    var output = driver.mPorts.makeMidiOutput('Out')
    driver.makeDetectionUnit().detectPortPair(input, output)
        .expectInputNameEquals('\#(CubasePort.name)')
        .expectOutputNameEquals('\#(CubasePort.name)')
    driver.mSurface.makeLabelField(0, 0, 4, 1)

    var page = driver.mMapping.makePage('Spot')
    var transport = page.mHostAccess.mTransport
    var channel = page.mHostAccess.mTrackSelection.mMixerChannel
    // Not in the first versions of Cubase 12.
    var access = page.mHostAccess.makeDirectAccess ? page.mHostAccess.makeDirectAccess(channel) : null
    var mapping = null
    var track = ''
    var time = ''
    var moves = 0
    var playing = false

    function command(category, name) {
        var key = { value: driver.mSurface.makeCustomValueVariable(name), presses: 0, isUp: true }
        page.makeCommandBinding(key.value, category, name).mOnValueChange = function (device, active, value) {
            if (value > 0) {
                key.presses += 1
                key.value.setProcessValue(device, 0)
            } else {
                key.isUp = true
            }
        }
        return key
    }

    var keys = {
        selectNone: command('Edit', 'Select None'),
        paste: command('Edit', 'Paste'),
        selectionStart: command('Transport', 'Locate Selection'),
        selectionEnd: command('Transport', 'Locate Selection End')
    }

    page.makeValueBinding(driver.mSurface.makeCustomValueVariable('Playing'), transport.mValue.mStart).mOnValueChange =
        function (device, active, value) { playing = value > 0 }

    page.mOnActivate = function (device, active) {
        mapping = active
        if (access) access.activate(active)
    }

    channel.mOnTitleChange = function (device, active, title) {
        mapping = active
        track = title
    }

    transport.mTimeDisplay.mPrimary.mTransportLocator.mOnChange = function (device, active, text) {
        mapping = active
        time = text
        moves += 1
    }

    // What the selected track is, and how many channels it has.
    function describe(state) {
        if (!access || !mapping || !track) return state
        var id = access.getBaseObjectID(mapping)
        state.kind = access.getObjectTypeName(mapping, id)
        var count = access.getNumberOfParameters(mapping, id)
        for (var i = 0; i < count; i++) {
            var tag = access.getParameterTagByIndex(mapping, id, i)
            if (access.getParameterTitle(mapping, id, tag, 32) === 'Streams') {
                state.channels = parseInt(access.getParameterDisplayValue(mapping, id, tag), 10) || 0
                break
            }
        }
        return state
    }

    function answer(device, request) {
        switch (request.command) {
        case 'hello':
            return { version: VERSION }
        case 'state':
            return describe({ track: track, kind: '', channels: 0, time: time, moves: moves, playing: playing })
        case 'press':
        case 'release':
        case 'key':
            var key = keys[request.key]
            if (!key) throw new Error('unknown key')
            if (request.command === 'press') key.isUp = false
            if (request.command !== 'key') key.value.setProcessValue(device, request.command === 'press' ? 1 : 0)
            return { presses: key.presses, isUp: key.isUp }
        case 'locate':
            transport.mTimeDisplay.mPrimary.mTransportLocator.setTime(mapping, request.time)
            return {}
        }
        throw new Error('unknown command')
    }

    // A system exclusive message only takes 7 bits.
    function send(device, reply) {
        var text = JSON.stringify(reply).replace(/[\u007f-\uffff]/g, function (c) {
            return '\\u' + ('0000' + c.charCodeAt(0).toString(16)).slice(-4)
        })
        var message = [0xF0, 0x7D]
        for (var i = 0; i < text.length; i++) message.push(text.charCodeAt(i))
        message.push(0xF7)
        output.sendMidi(device, message)
    }

    input.mOnSysex = function (device, message) {
        var text = ''
        for (var i = 2; i < message.length - 1; i++) text += String.fromCharCode(message[i])
        var request = {}
        try {
            request = JSON.parse(text)
            send(device, { id: request.id, ok: true, result: answer(device, request) })
        } catch (error) {
            send(device, { id: request.id || 0, ok: false, error: String(error) })
        }
    }

    """#
}
