import SwiftUI

/// Everything there is to choose from, all at once in columns, in a popover. What is chosen is lit. A search only leaves what it finds.
struct SamplerPickPanel<Value: Hashable>: View {
    let groups: [SamplerPickGroup<Value>]
    let isChosen: (Value) -> Bool
    /// Another way to choose, over them: its title, and what it does.
    var shortcut: (title: String, action: () -> Void)?
    /// The popover has to fit in it.
    var screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1280, height: 720)
    let choose: (Value) -> Void
    @State private var search = ""
    @FocusState private var isSearching: Bool

    private static var padding: CGFloat { 12 }
    private static var barHeight: CGFloat { 44 }
    /// The arrow of the popover, and some air.
    private static var margins: CGFloat { 40 }

    var body: some View {
        let room = CGSize(width: screen.width - Self.margins - 2 * Self.padding, height: screen.height - Self.margins - Self.barHeight - 2 * Self.padding)
        // As large as with all of them while something is searched: nothing jumps.
        let whole = SamplerPickLayout(shown.map(\.size), in: room), found = found
        let layout = search.isEmpty ? whole : SamplerPickLayout(found.map(\.size), in: CGSize(width: max(room.width, whole.size.width), height: whole.size.height))
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearching)
                    .frame(maxWidth: 260)
                if let shortcut {
                    Button(action: shortcut.action) { SamplerPill { Label(shortcut.title, systemImage: "scope") } }
                        .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.padding)
            .frame(height: Self.barHeight)
            Divider()
            Group {
                if found.isEmpty {
                    Text("Nothing matches “\(search)”.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // It only scrolls when the screen is too small, for plugins with hundreds of settings.
                    ScrollView(.horizontal) { columns(layout, found) }
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(width: min(room.width, max(whole.size.width, 380)), height: whole.size.height, alignment: .topLeading)
            .padding(Self.padding)
        }
        .onAppear { isSearching = true }
    }

    private func columns(_ layout: SamplerPickLayout, _ groups: [SamplerPickGroup<Value>]) -> some View {
        HStack(alignment: .top, spacing: SamplerPickLayout.spacing) {
            ForEach(Array(layout.columns.enumerated()), id: \.offset) { column, parts in
                let width = layout.widths[column]
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.element) { place, part in
                        let group = groups[part.group]
                        Text(group.title)
                            .font(Font(SamplerPickLayout.titleFont))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 4)
                            .frame(height: SamplerPickLayout.lineHeight)
                            .padding(.top, place == 0 ? 0 : SamplerPickLayout.lineHeight)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(part.lines, id: \.self) { line in
                            HStack(spacing: 0) {
                                ForEach(group.items[(line * group.perLine)..<min(group.items.count, (line + 1) * group.perLine)]) { item in
                                    SamplerPickButton(title: item.title, short: item.short, help: item.help, isChosen: isChosen(item.id)) { choose(item.id) }
                                        .frame(width: width / CGFloat(group.perLine))
                                }
                            }
                        }
                    }
                }
                .frame(width: width, alignment: .topLeading)
            }
        }
    }

    private var shown: [SamplerPickGroup<Value>] { groups.compactMap { $0.shown(isChosen) } }

    /// Every word is in the title of the item or in that of its group.
    private var found: [SamplerPickGroup<Value>] {
        let words = search.split(separator: " ")
        guard !words.isEmpty else { return shown }
        return groups.compactMap { group in
            group.filter { item in words.allSatisfy { item.title.localizedStandardContains($0) || group.title.localizedStandardContains($0) } }
        }
    }
}
