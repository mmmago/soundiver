import AppKit
import SwiftUI

/// The window of a plugin of the chain, above the app's.
@MainActor
final class EffectWindow: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    let slot: EffectSlot
    /// Keeps an Audio Unit's view working.
    private var controller: NSViewController?
    private var vst3: SDVST3Plugin?
    private var pluginView: NSView?
    private var observer: NSObjectProtocol?

    private init(slot: EffectSlot, view: NSView, controller: NSViewController?, vst3: SDVST3Plugin?, resizable: Bool) {
        self.slot = slot
        self.controller = controller
        self.vst3 = vst3
        let size = view.frame.size.width > 0 && view.frame.size.height > 0 ? view.frame.size : NSSize(width: 480, height: 320)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: NSWindow.StyleMask([.titled, .closable, .miniaturizable]).union(resizable ? .resizable : []),
                        backing: .buffered, defer: false)
        super.init()
        panel.title = slot.plugin.name
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        if resizable {
            view.autoresizingMask = [.width, .height]
        } else {
            // A view that changes its own size takes the window with it.
            view.postsFrameChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fit() }
            }
        }
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        view.setFrameOrigin(.zero)
        content.addSubview(view)
        panel.contentView = content
        pluginView = view
        panel.center()
    }

    static func make(for slot: EffectSlot) async -> EffectWindow {
        if let effect = slot.processor as? VST3Effect {
            var window: EffectWindow?
            if let view = effect.plugin.openEditor(resizeHandler: { _ in MainActor.assumeIsolated { window?.fit() } }) {
                window = EffectWindow(slot: slot, view: view, controller: nil, vst3: effect.plugin, resizable: effect.plugin.editorCanResize)
                return window!
            }
        } else if let effect = slot.processor as? AudioUnitEffect, let (view, controller) = await effect.requestView() {
            return EffectWindow(slot: slot, view: view, controller: controller, vst3: nil, resizable: controller != nil)
        }
        let placeholder = NSHostingView(rootView: Text("“\(slot.plugin.name)” has no window of its own.").foregroundStyle(.secondary).padding(30).fixedSize())
        placeholder.setFrameSize(placeholder.fittingSize)
        return EffectWindow(slot: slot, view: placeholder, controller: nil, vst3: nil, resizable: false)
    }

    func show() { panel.makeKeyAndOrderFront(nil) }
    /// A closed window is let go of by its slot: only minimized doesn't count as open. Hidden while the app isn't active does.
    var isOpen: Bool { !panel.isMiniaturized }
    func close() { panel.close() }

    /// The window takes the size of the plugin's view.
    private func fit() {
        guard let pluginView else { return }
        let size = pluginView.frame.size
        guard size.width > 0, size.height > 0, panel.contentView?.frame.size != size else { return }
        let top = panel.frame.maxY
        panel.setContentSize(size)
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
    }

    func windowDidResize(_ notification: Notification) {
        guard let vst3, vst3.editorCanResize, let content = panel.contentView else { return }
        let accepted = vst3.resizeEditor(to: content.frame.size)
        if accepted != content.frame.size { panel.setContentSize(accepted) }
    }

    func windowWillClose(_ notification: Notification) {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        vst3?.closeEditor()
        vst3 = nil
        pluginView = nil
        controller = nil
        if slot.window === self { slot.window = nil }
    }
}
