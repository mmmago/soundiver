import SwiftUI

/// Above the file list: the search field, over the names, a new tab, the transcripts, Universe, and the number of sounds.
/// Nothing moves from one database to another: all but the search field have a width that doesn't depend on what they show.
struct FileListBar: View {
    /// Over the controls, as high as a title bar: the window is always moved from there, whatever is in the bar.
    static let topRoom = 32.0

    @Bindable var model: AppModel

    var body: some View {
        HStack {
            SearchField(text: $model.searchText, prompt: "Search names, folders, descriptions",
                        help: "Put a “-” before a word to leave out the sounds that have it: “door -car”.",
                        leave: model.window.focusFileList, register: { model.window.focusSearch = $0 })
                .frame(minWidth: 120, maxWidth: 560)
                .layoutPriority(1)
            NewTabButton(model: model)
            TranscriptControl(model: model)
            UniverseButton(model: model)
            ResultCount(model: model).gesture(WindowDragGesture())
        }
        .padding([.horizontal, .bottom], 8)
        .padding(.top, Self.topRoom)
        // Behind the controls, not around them: a drag in a search field selects its text.
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .modifier(BarBackground())
    }
}
