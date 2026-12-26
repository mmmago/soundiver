import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One effect of the chain: its power button (⌘ while hovered turns it into a remove button), and its name, which opens its window or closes it. Dragged to another place to reorder.
struct EffectChip: View {
    let slot: EffectSlot
    let chain: EffectChain
    @State private var isTargeted = false
    @State private var isHovered = false
    @State private var isCommandDown = false
    @State private var flagsMonitor: Any?

    private var isRemoving: Bool { isHovered && isCommandDown }

    var body: some View {
        HStack(spacing: 5) {
            Button {
                if isRemoving {
                    chain.remove(slot)
                } else {
                    chain.setBypassed(!slot.isBypassed, for: slot)
                }
            } label: {
                Image(systemName: isRemoving ? "xmark" : "power")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isRemoving ? AnyShapeStyle(.red) : slot.isBypassed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green))
                    .opacity(isRemoving || slot.isActive ? 1 : 0.55)
                    .frame(width: 12, height: 12)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(isRemoving ? "Remove “\(slot.plugin.name)”" : slot.isBypassed ? "Turn on (⌘ to remove)" : "Bypass (⌘ to remove)")
            .accessibilityLabel(isRemoving ? "Remove" : "Bypass")
            .accessibilityValue(isRemoving ? "" : slot.isBypassed ? "On" : "Off")
            Button(action: slot.toggleWindow) {
                Text(slot.plugin.name)
                    .lineLimit(1)
                    .frame(maxWidth: 160)
            }
            .buttonStyle(.plain)
            .opacity(slot.isActive ? 1 : 0.55)
            .help("Show or hide the window of “\(slot.plugin.name)”")
            if let problem = slot.problem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.yellow)
                    .opacity(slot.isActive ? 1 : 0.55)
                    .help(problem)
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(.quaternary.opacity(slot.isActive ? 1 : 0.55), in: .capsule)
        .overlay { Capsule().strokeBorder(.tint, lineWidth: isTargeted ? 1.5 : 0) }
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                isCommandDown = NSEvent.modifierFlags.contains(.command)
                startMonitoringFlags()
            } else {
                isCommandDown = false
                stopMonitoringFlags()
            }
        }
        .onDisappear(perform: stopMonitoringFlags)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            isCommandDown = false
        }
        .contextMenu {
            Button("Show Window", action: slot.showWindow)
            Button(slot.isBypassed ? "Turn On" : "Bypass") { chain.setBypassed(!slot.isBypassed, for: slot) }
            Divider()
            Button("Move Left") { move(by: -1) }.disabled(index == 0)
            Button("Move Right") { move(by: 1) }.disabled(index == chain.slots.count - 1)
            Divider()
            Button("Remove", role: .destructive) { chain.remove(slot) }
        }
        .onDrag { NSItemProvider(object: slot.id.uuidString as NSString) }
        .onDrop(of: [.plainText], isTargeted: $isTargeted) { providers in
            _ = providers.first?.loadObject(ofClass: NSString.self) { item, _ in
                guard let id = (item as? String).flatMap(UUID.init) else { return }
                Task { @MainActor in
                    // In front of this one.
                    guard let dragged = chain.slots.first(where: { $0.id == id }), dragged !== slot,
                          let target = chain.slots.filter({ $0 !== dragged }).firstIndex(where: { $0 === slot }) else { return }
                    chain.move(dragged, to: target)
                }
            }
            return true
        }
    }

    private var index: Int? { chain.slots.firstIndex { $0 === slot } }

    private func move(by offset: Int) {
        guard let index else { return }
        chain.move(slot, to: index + offset)
    }

    private func startMonitoringFlags() {
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { isCommandDown = event.modifierFlags.contains(.command) }
            return event
        }
    }

    private func stopMonitoringFlags() {
        flagsMonitor.map(NSEvent.removeMonitor)
        flagsMonitor = nil
    }
}
