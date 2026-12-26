import SwiftUI

/// The modules of the sampler, each in its frame, and the bars between them. While they're being moved, each is under a cover that is dragged.
struct SamplerModules: View {
    let model: AppModel
    @State private var drag: SamplerModuleDrag?
    /// Where the frames of the modules are.
    nonisolated static let space = "samplerModules"

    private var sampler: SamplerModel { model.sampler }

    var body: some View {
        let layout = sampler.layout, state = sampler.moduleState, least = SamplerTiling(layout.arrangement, state).minimum
        GeometryReader { geometry in
            let tiling = SamplerTiling(layout.arrangement, state, in: geometry.size)
            ZStack(alignment: .topLeading) {
                // Always in the same order: a module that is moved is the same view.
                ForEach(SamplerModule.allCases.filter { tiling.frames[$0] != nil }) { module in
                    let frame = tiling.frames[module]!
                    content(tiling.spec(module), frame: frame, hasMixer: state.isMixerShown && tiling.frames[.mixer] != nil)
                        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
                        .offset(x: frame.minX, y: frame.minY)
                }
                if state.isArranging { covers(tiling, size: geometry.size) }
                ForEach(tiling.bars) { bar in
                    SamplerTileHandle(layout: layout, tiling: tiling, bar: bar)
                        .frame(width: bar.frame.width, height: bar.frame.height)
                        .offset(x: bar.frame.minX, y: bar.frame.minY)
                }
                if let drag { ghost(drag) }
                // Over the modules: none of them moves.
                if sampler.isSurroundSeen {
                    SurroundOverlay(model: model, mixer: state.isMixerShown ? tiling.frames[.mixer] : nil, effects: tiling.frames[.effects], size: geometry.size)
                }
            }
            .coordinateSpace(.named(Self.space))
            .animation(.snappy(duration: 0.2), value: layout.arrangement.tile)
        }
        .frame(minWidth: least.width, minHeight: least.height)
        .onChange(of: state.isArranging) { drag = nil }
    }

    @ViewBuilder private func content(_ spec: SamplerModuleSpec, frame: CGRect, hasMixer: Bool) -> some View {
        let size = frame.size
        switch spec.module {
        case .keys: SamplerKeyboard(sampler: sampler)
        case .velocity: SamplerKeySettings(sampler: sampler)
        case .modulations: SamplerModulationsPanel(sampler: sampler)
        // They are those of a sound.
        case .amp: SamplerAmpBlock(sampler: sampler, meterStyle: model.meterStyle).disabled(sampler.track.sample == nil)
        case .pitch: SamplerPitchBlock(sampler: sampler, isRow: size.height < SamplerModuleSpec.pitchColumn).disabled(sampler.track.sample == nil)
        case .waveform:
            VStack(spacing: 8) {
                SamplerWaveformPanel(model: model)
                if spec.state.showsGrain { SamplerGrainPanel(sampler: sampler, isNarrow: size.width < SamplerModuleSpec.grainRow) }
            }
        case .playback: SamplerOptions(sampler: sampler, isNarrow: size.width < SamplerModuleSpec.playbackRow)
        case .lines: SamplerLinePanel(sampler: sampler)
        case .mixer: SamplerMixer(sampler: sampler, meterStyle: model.meterStyle, size: size, hasRows: spec.hasRows(width: size.width))
        case .effects:
            // Those of the track selected, or the master's.
            HStack(spacing: 8) {
                EffectChainBar(model: model, chain: sampler.effects, channels: sampler.channelCount(ofStrip: sampler.selection))
                    .id(sampler.selection)
                // At the other end, in the middle under the master when it's right over it.
                SurroundButton(sampler: sampler)
                    .frame(width: hasMixer ? SurroundOverlay.buttonWidth(master: sampler.surround.masterFrame, effects: frame) : nil)
            }
            .frame(height: 22)
        }
    }

    // MARK: Moving them

    @ViewBuilder private func covers(_ tiling: SamplerTiling, size: CGSize) -> some View {
        ForEach(SamplerModule.allCases.filter { tiling.frames[$0] != nil }) { module in
            let frame = tiling.frames[module]!
            SamplerModuleCover(module: module, isDragged: drag?.module == module) { place in
                let point = CGPoint(x: frame.minX + place.x, y: frame.minY + place.y)
                drag = SamplerModuleDrag(module: module, point: point, drop: SamplerDrop(module, at: point, in: tiling, size: size, largest: largest))
            } dropped: {
                if let drop = drag?.drop { sampler.layout.set(drop.arrangement) }
                drag = nil
            } hide: {
                sampler.layout.hide(module)
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
        }
    }

    /// Where the module would go, and its name under the mouse.
    @ViewBuilder private func ghost(_ drag: SamplerModuleDrag) -> some View {
        if let drop = drag.drop {
            RoundedRectangle(cornerRadius: 6)
                .fill(.tint.opacity(0.35))
                .strokeBorder(.tint, lineWidth: 2)
                .frame(width: drop.frame.width, height: drop.frame.height)
                .offset(x: drop.frame.minX, y: drop.frame.minY)
                .allowsHitTesting(false)
        }
        Text(drag.drop?.other.map { "\(drag.module.title) ⇄ \($0.title)" } ?? drag.module.title)
            .font(.callout)
            .bold()
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Color(nsColor: RGBColor.defaultBackground), in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint) }
            .shadow(radius: 6)
            .offset(x: drag.point.x + 12, y: drag.point.y + 12)
            .allowsHitTesting(false)
    }

    private var largest: CGSize { sampler.largestModules(in: model.window.sampler) }
}
