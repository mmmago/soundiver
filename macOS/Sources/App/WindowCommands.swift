import AppKit

/// What the keyboard, the menus and the waveform ask of the window's AppKit views.
@MainActor
final class WindowCommands {
    weak var fileTable: NSTableView?
    weak var waveform: WaveformNSView?
    /// Shown in place of the file list by Universe.
    weak var universe: NSView?
    /// Set by the search field.
    var focusSearch: () -> Void = {}
    /// The sampler's window, once it has been opened.
    weak var sampler: NSWindow?
    /// Set by the main window.
    var openSampler: () -> Void = {}

    /// Whether the transcript's search field is being typed in: the keys of its occurrences then work (`KeyCommands`).
    var isSearchingTranscript = false
    /// The same for the field above the list, which searches all the transcripts.
    var isSearchingDatabase = false

    /// Leaves the search field: the arrow keys and the single-key commands then work again.
    /// The universe instead of the list while it's shown.
    func focusFileList() {
        if let universe, let window = universe.window {
            window.makeFirstResponder(universe)
        } else {
            fileTable.map { _ = $0.window?.makeFirstResponder($0) }
        }
    }

    /// Leaves the transcript's search field: the single-key commands then work on the sound shown. Not the file list: a table that gets
    /// the keyboard from a key, with nothing selected, selects its first row.
    func focusWaveform() {
        waveform.map { _ = $0.window?.makeFirstResponder($0) }
    }

    /// Opens the sampler's window, or brings it to the front, with the keyboard.
    func showSampler() {
        openSampler()
        // Once it's there, and what asked for it is gone: the main window takes the keyboard back as its alert closes.
        Task {
            for _ in 0..<25 where sampler?.isVisible != true || fileTable?.window?.attachedSheet != nil { try? await Task.sleep(for: .milliseconds(20)) }
            if let sampler, sampler.isVisible, !sampler.isKeyWindow { sampler.makeKeyAndOrderFront(nil) }
        }
    }

    func selectAllFiles() {
        focusFileList()
        fileTable?.selectAll(nil)
    }

    func zoomIn() { waveform?.zoom(by: 2) }
    /// The channel whose lane of the waveform is under the mouse, for ⇧S.
    var channelUnderMouse: Int? { waveform?.channelUnderMouse }
    func zoomOut() { waveform?.zoom(by: 0.5) }

    func maximizeWaveform() { setWaveformHeight(EditorView.maxHeight) }
    func minimizeWaveform() { setWaveformHeight(EditorView.minHeight) }

    /// Moves the horizontal split divider so the bottom waveform panel takes `height` (clamped by the split view's bounds and pane limits).
    func setWaveformHeight(_ height: CGFloat, in splitView: NSSplitView? = nil) {
        guard let splitView = splitView ?? editorSplitView, splitView.arrangedSubviews.count >= 2 else { return }
        let position = max(0, splitView.bounds.height - splitView.dividerThickness - height)
        splitView.setPosition(position, ofDividerAt: 0)
    }

    /// The VSplitView's NSSplitView (horizontal divider between the browser and the editor).
    private var editorSplitView: NSSplitView? {
        guard let start: NSView = waveform ?? fileTable else { return nil }
        return sequence(first: start, next: \.superview).lazy
            .compactMap { $0 as? NSSplitView }
            .first { !$0.isVertical }
    }
}
