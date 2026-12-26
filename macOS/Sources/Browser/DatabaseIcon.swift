import SwiftUI

/// The disk of a database in the sidebar, with a cross while it isn't connected.
/// One drive for both, with the badge added to it, and not the symbol "externaldrive.badge.xmark": its drive can't be put exactly over the other one, and would move as one fades into the other.
struct DatabaseIcon: View {
    /// 1 while the disk is there, 0 without it.
    let presence: Double

    /// The badge, as in "externaldrive.badge.xmark", in the box of `SidebarIcon`.
    private static let center = CGPoint(x: 2.075, y: 11.3)
    private static let diameter: CGFloat = 6.5
    /// Cut out of the drive around it.
    private static let cutoutDiameter: CGFloat = 8.3
    /// The symbol has a margin around its circle: 13 points out of 15.
    private static let symbolSize = diameter * 15 / 13

    var body: some View {
        SidebarIcon(systemName: "externaldrive")
            .mask {
                // Larger than the box, so that only the cutout takes something away.
                Rectangle()
                    .padding(-4)
                    .overlay {
                        Circle()
                            .frame(width: Self.cutoutDiameter, height: Self.cutoutDiameter)
                            .position(Self.center)
                            .opacity(1 - presence)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .overlay {
                Image(systemName: "xmark.circle.fill")
                    .resizable()
                    .frame(width: Self.symbolSize, height: Self.symbolSize)
                    .position(Self.center)
                    .opacity(1 - presence)
                    .accessibilityHidden(true)
            }
    }
}
