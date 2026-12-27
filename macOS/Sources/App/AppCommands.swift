import SwiftUI

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if AppUpdate.isOffered { Button("Check for Updates…", action: model.updater.check) }
        }
        CommandGroup(replacing: .newItem) {
            KeyActionButton(keyAction: .addDatabase, isNative: true, keys: model.keys, perform: model.chooseFolder)
            KeyActionButton(keyAction: .newTab, isNative: true, keys: model.keys, perform: model.openTab)
            // Not the menu's shortcut: the window's Close has it, and gets it while there is one tab.
            KeyActionButton(keyAction: .closeTab, keys: model.keys) { _ = model.closeCurrentTab() }
                .disabled(model.tabs.count < 2)
        }
        CommandGroup(after: .textEditing) {
            KeyActionButton(keyAction: .search, isNative: true, keys: model.keys) { model.window.focusSearch() }
        }
        CommandGroup(after: .toolbar) {
            KeyActionButton(keyAction: .maximizeWaveform, isNative: true, keys: model.keys, perform: model.window.maximizeWaveform)
            KeyActionButton(keyAction: .minimizeWaveform, isNative: true, keys: model.keys, perform: model.window.minimizeWaveform)
        }
        CommandMenu("Sound") {
            // The keys in brackets are handled by KeyCommands (see KeyActionButton): as menu shortcuts they would also work while typing.
            KeyActionButton(keyAction: .spot, title: "Spot to \(model.spotTarget.title)", keys: model.keys, perform: model.spot)
            KeyActionButton(keyAction: .sendToSampler, keys: model.keys) { model.sendToSampler() }
            KeyActionButton(keyAction: .play, keys: model.keys, perform: model.togglePlayback)
            KeyActionButton(keyAction: .playFromStart, keys: model.keys, perform: model.playFromStart)
            KeyActionButton(keyAction: .playFromSound, keys: model.keys, perform: model.playFromSound)
            KeyActionButton(keyAction: .jumpBackward, keys: model.keys) { _ = model.jump(forward: false) }
                .disabled(model.activeAudioURL == nil)
            KeyActionButton(keyAction: .jumpForward, keys: model.keys) { _ = model.jump(forward: true) }
                .disabled(model.activeAudioURL == nil)
            Divider()
            KeyActionButton(keyAction: .soloNext, keys: model.keys) { model.stepSolo(down: true) }
                .disabled(model.waveform == nil)
            KeyActionButton(keyAction: .soloPrevious, keys: model.keys) { model.stepSolo(down: false) }
                .disabled(model.waveform == nil)
            Divider()
            KeyActionButton(keyAction: .zoomOut, keys: model.keys, perform: model.window.zoomOut)
            KeyActionButton(keyAction: .zoomIn, keys: model.keys, perform: model.window.zoomIn)
            Divider()
            Button("Clear Clip Gain", action: model.clearClipGain)
                .disabled(model.settings.clipGain.isEmpty)
            Button("Clear Pitch Line", action: model.clearPitchLine)
                .disabled(model.settings.pitchLine.isEmpty)
            KeyActionButton(keyAction: .deletePoints, keys: model.keys) { _ = model.deleteLinePointsInPortions() }
                .disabled(model.portions.isEmpty || model.settings.clipGain.isEmpty && model.settings.pitchLine.isEmpty)
            Divider()
            KeyActionButton(keyAction: .showInFinder, isNative: true, keys: model.keys, perform: model.revealSelectedFile)
                .disabled(model.file == nil)
        }
    }
}
