import SwiftUI

/// The saved chains, then the installed effects, by maker, with a search field. Those that can't take the sound's channels aren't shown.
struct EffectBrowser: View {
    let model: AppModel
    let chain: EffectChain
    /// The sound's, as the effects get them. nil: no sound, every effect is shown.
    let channels: Int?
    let close: () -> Void
    @State private var search = ""
    @State private var format: EffectPlugin.Format?
    @FocusState private var isSearching: Bool

    private var catalog: EffectCatalog { model.effectCatalog }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearching)
                    .onSubmit { if let first = shown.first { choose(first) } else if let first = presets.first { load(first) } }
                if EffectPlugin.Format.offered.count > 1 {
                    Picker("Format", selection: $format) {
                        Text("All").tag(EffectPlugin.Format?.none)
                        ForEach(EffectPlugin.Format.offered, id: \.self) { format in
                            Text(format.title).tag(Optional(format))
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            .padding(10)
            Divider()
            if showsPresets {
                presetSection
                Divider()
            }
            if shown.isEmpty {
                ContentUnavailableView(catalog.plugins.isEmpty ? "No Effects" : "No Results", systemImage: "slider.vertical.3",
                                       description: Text(catalog.plugins.isEmpty ? "No Audio Unit or VST3 effect was found." : "No effect matches “\(search)”."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    if !pinned.isEmpty {
                        Section("Pinned") {
                            ForEach(pinned) { row($0) }
                        }
                    }
                    ForEach(groups, id: \.maker) { group in
                        Section(group.maker) {
                            ForEach(group.plugins) { row($0) }
                        }
                    }
                }
                .listStyle(.plain)
            }
            if hiddenCount > 0, let channels {
                Divider()
                Text("^[\(hiddenCount) effect](inflect: true) that can't take \(Self.title(channels)) hidden")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            if let scan = catalog.scan {
                Divider()
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Reading new plugins: \(scan.done) of \(scan.total)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .frame(width: 400, height: 480)
        .onAppear {
            catalog.load()
            isSearching = true
        }
    }

    /// Always there without a search, to save the chain; otherwise only with a preset that matches.
    private var showsPresets: Bool { search.isEmpty || !presets.isEmpty }

    private var presets: [EffectPreset] {
        let words = search.split(separator: " ")
        return model.effectPresets.presets.filter { preset in words.allSatisfy { preset.name.localizedStandardContains($0) } }
    }

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text("FX Presets")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Save Chain…") {
                    close()
                    model.promptEffectPreset(of: chain)
                }
                .help("Save the chain as a preset, with each effect's settings")
                Button("Remove All") {
                    close()
                    chain.removeAll()
                }
                .help("Remove every effect of the chain")
            }
            .buttonStyle(.link)
            .font(.callout)
            .disabled(chain.slots.isEmpty)
            if !presets.isEmpty {
                // As tall as its rows, up to five of them.
                ViewThatFits(in: .vertical) {
                    presetRows
                    ScrollView { presetRows }
                }
                .frame(maxHeight: 120)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var presetRows: some View {
        VStack(spacing: 0) {
            ForEach(presets) { preset in
                EffectPresetRow(preset: preset, load: { load(preset) }, delete: { model.deleteEffectPreset(preset) })
            }
        }
    }

    private func choose(_ plugin: EffectPlugin) {
        close()
        model.addEffect(plugin, to: chain)
    }

    private func load(_ preset: EffectPreset) {
        close()
        model.loadEffectPreset(preset, into: chain)
    }

    private func row(_ plugin: EffectPlugin) -> some View {
        EffectBrowserRow(plugin: plugin, isPinned: catalog.isPinned(plugin), pin: { catalog.setPinned($0, plugin) }) { choose(plugin) }
    }

    /// In the order they were pinned, and not again in their maker's group.
    private var pinned: [EffectPlugin] {
        let shown = Dictionary(self.shown.map { ($0.kind, $0) }, uniquingKeysWith: { first, _ in first })
        return catalog.pinned.compactMap { shown[$0] }
    }

    private var shown: [EffectPlugin] {
        let usable = matching.filter(isUsable)
        // Of those that can take the sound: an Audio Unit stays when its VST3 can't. A pinned one was chosen.
        return format == nil && catalog.hidesDuplicates ? EffectPlugin.withoutDuplicates(usable, keeping: catalog.isPinned) : usable
    }

    /// Those the search and the format would show, but that can't take the channels.
    private var hiddenCount: Int { matching.count { !isUsable($0) } }

    private var matching: [EffectPlugin] {
        let words = search.split(separator: " ")
        return catalog.plugins.filter { plugin in
            (format == nil || plugin.format == format) && words.allSatisfy { word in
                [plugin.name, plugin.manufacturer, plugin.category].contains { $0.localizedStandardContains(word) }
            }
        }
    }

    private func isUsable(_ plugin: EffectPlugin) -> Bool {
        channels.map { catalog.accepts(plugin, channels: $0) } ?? true
    }

    private static func title(_ channels: Int) -> String {
        ChannelFormat.guess(channels: channels)?.title ?? "\(channels) channels"
    }

    private var groups: [(maker: String, plugins: [EffectPlugin])] {
        var groups: [(maker: String, plugins: [EffectPlugin])] = []
        for plugin in shown where !catalog.isPinned(plugin) {
            let maker = plugin.manufacturer.isEmpty ? "Other" : plugin.manufacturer
            if groups.last?.maker == maker {
                groups[groups.count - 1].plugins.append(plugin)
            } else {
                groups.append((maker, [plugin]))
            }
        }
        return groups
    }
}
