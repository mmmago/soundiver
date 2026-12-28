import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    /// The sidebar's when the window opens.
    private static let sidebarWidth = 267.0
    /// `sidebarWidth` until the divider is placed, see `InitialSplitWidth`.
    @State private var sidebarMinWidth = sidebarWidth

    /// The narrowest sidebar, list and panel side by side, with the lines between them: with less, the ends of both would go out of the window.
    static let minWidth = 220 + 1 + FileListView.minWidth + 1 + AppModel.panelWidths.lowerBound

    var body: some View {
        VSplitView {
            HSplitView {
                SidebarView(model: model)
                    .frame(minWidth: sidebarMinWidth, maxWidth: 460)
                    .background(InitialSplitWidth(width: Self.sidebarWidth) { sidebarMinWidth = 220 })
                // The panel is beside the list, not a pane of the split view: opening it moves nothing else.
                HStack(spacing: 0) {
                    FileListView(model: model)
                        .frame(minWidth: FileListView.minWidth, maxWidth: .infinity)
                    if model.isPanelShown {
                        PanelResizeHandle(width: $model.panelWidth, range: AppModel.panelWidths)
                            .zIndex(1)
                        // As wide as it was made, or less in a window that is too small for it: nothing of the list goes out of it.
                        InfoPanel(model: model)
                            .frame(minWidth: AppModel.panelWidths.lowerBound, maxWidth: model.panelWidth)
                            .layoutPriority(1)
                    }
                }
                .layoutPriority(1)
            }
            .frame(minHeight: 220, idealHeight: 520, maxHeight: .infinity)
            .layoutPriority(1)
            EditorView(model: model)
                .frame(minHeight: EditorView.minHeight, idealHeight: EditorView.idealHeight, maxHeight: EditorView.maxHeight)
        }
        // Up to the top of the window: there is no title bar.
        .background(windowBackground, ignoresSafeAreaEdges: .all)
        .modifier(KeyCommands(model: model))
        .onAppear { model.window.openSampler = { openWindow(id: "sampler") } }
        .modifier(UpdatePresentation(model: model))
        .onOpenURL(perform: model.openSamplerPreset)
        // Behind the window, not around it: its checkbox would be in all the dialogs of what is inside.
        .background {
            Color.clear
                .confirmationDialog(model.channelShortage?.title ?? "", isPresented: $model.isShowingChannelShortage, presenting: model.channelShortage) { _ in
                    Button("Spot Anyway", action: model.spotDespiteShortage)
                } message: { shortage in
                    Text(shortage.message)
                }
                .dialogSuppressionToggle("Don't warn me again", isSuppressed: $model.skipsChannelWarning)
        }
        .alert("Library", isPresented: $model.isShowingLibraryError, presenting: model.libraryError) { _ in
        } message: { error in
            Text(error)
        }
        .confirmationDialog("Send \(model.selectedIDs.count) sounds to \(model.spotTarget.title)?", isPresented: $model.isConfirmingSpot) {
            Button("Send", action: model.spotSelectedFiles)
        } message: {
            Text("They are placed one after the other \(model.spotTarget.placement).")
        }
        .alert("Replace the sound on \(model.replacedStrip.map(model.sampler.title(ofStrip:))?.lowercased() ?? "")?", isPresented: $model.isConfirmingReplacement, presenting: model.replacedStrip) { strip in
            Button("Replace") { model.sendToSampler(to: strip) }
            Button("Cancel", role: .cancel) {}
        } message: { strip in
            Text("“\(model.sampler.tracks[strip].name)” is already there. ⌘Z in the sampler brings it back.")
        }
        .alert(model.spotSetup?.title ?? "", isPresented: $model.isShowingSpotSetup, presenting: model.spotSetup) { _ in
        } message: { setup in
            Text(setup.message)
        }
        .alert("Transcribe “\(model.transcriptionRequest?.database.name ?? "")”?", isPresented: $model.isConfirmingTranscription, presenting: model.transcriptionRequest) { request in
            Button("Confirm") { model.confirmTranscription(request) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
        // Only its buttons close it: both answer.
        .sheet(item: Binding { model.soundAddition } set: { _ in }) { addition in
            SoundAdditionSheet(model: model, addition: addition)
        }
        .alert("New Category", isPresented: $model.isCreatingCategory) {
            TextField("Name", text: $model.newCategoryName)
            Button("Create", action: model.confirmNewCategory)
            Button("Cancel", role: .cancel, action: model.cancelNewCategory)
        }
        .modifier(EffectAlerts(model: model, isSampler: false))
        .alert("Sounds Categorized", isPresented: $model.isShowingCategorization, presenting: model.categorization) { _ in
        } message: { result in
            Text("^[\(result.categorized) sound](inflect: true) sorted. ^[\(result.left) sound](inflect: true) left without a category: nothing in the description, name or folder says what they are.")
        }
        .tint(model.effectiveAccentColor.color)
        .environment(\.customAccentColor, model.effectiveAccentColor)
        .environment(\.waveformHighlightColor, model.effectiveWaveformHighlightColor)
        .environment(\.editRecorder, model)
        .environment(\.windowBackground, windowBackground)
    }

    private var windowBackground: Color {
        Color(nsColor: RGBColor.defaultBackground)
    }
}
