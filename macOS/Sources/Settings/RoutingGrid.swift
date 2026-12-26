import SwiftUI

/// The channels of a format, from top to bottom in the order of film (as on the waveform), and the outputs of the interface, from left to right.
struct RoutingGrid: View {
    let format: ChannelFormat
    let outputs: [String]
    let matrix: RoutingMatrix
    let toggle: (_ channel: Int, _ output: Int) -> Void

    private let headerHeight: CGFloat = 96

    var body: some View {
        // Up to 49 channels, for the 6th order of Ambisonics.
        ScrollView(.vertical) {
            grid
        }
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
    }

    private var grid: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(width: 1, height: headerHeight)
                ForEach(format.filmOrder, id: \.self) { channel in
                    Text(format.title(ofChannel: channel)).frame(height: RoutingCell.size)
                }
            }
            // The names of the channels stay in view beside a wide interface.
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(outputs.indices, id: \.self) { output in
                            Text(outputs[output])
                                .font(.callout)
                                .lineLimit(1)
                                .frame(width: headerHeight - 6, alignment: .leading)
                                .rotationEffect(.degrees(-90))
                                .frame(width: RoutingCell.size, height: headerHeight)
                                .help(outputs[output])
                        }
                    }
                    .accessibilityHidden(true)
                    ForEach(format.filmOrder, id: \.self) { channel in
                        HStack(spacing: 0) {
                            ForEach(outputs.indices, id: \.self) { output in
                                RoutingCell(channel: format.title(ofChannel: channel), output: outputs[output], level: matrix[channel, output],
                                            isInverted: matrix.isInverted(channel: channel, output: output)) {
                                    toggle(channel, output)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 14)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }
}
