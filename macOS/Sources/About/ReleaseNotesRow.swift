import SwiftUI

/// One version in the About window's timeline: its number, date and notes, with a dot on the left rail (highlighted for
/// the installed version).
struct ReleaseNotesRow: View {
    let release: AppRelease
    let isLast: Bool

    private enum Status { case newer, installed, older }

    private var status: Status {
        let current = AboutWindowView.currentVersion
        if AppRelease.isVersion(release.version, newerThan: current) { return .newer }
        return AppRelease.isVersion(current, newerThan: release.version) ? .older : .installed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Version \(release.version)").font(.title3.weight(.semibold))
                switch status {
                case .installed: StatusBadge(title: "Installed", color: .accentColor)
                case .newer: StatusBadge(title: "New", color: .orange)
                case .older: EmptyView()
                }
                Spacer()
                if let date = release.date {
                    Text(date, format: .dateTime.day().month(.abbreviated).year())
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            ReleaseNotesBodyView(markdown: release.notes)
        }
        .padding(.leading, 26)
        .padding(.bottom, isLast ? 0 : 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) { rail }
    }

    /// The row's dot, and the line to the next (older) version.
    private var rail: some View {
        VStack(spacing: 5) {
            Circle()
                .fill(status == .installed ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .frame(width: 9, height: 9)
            if !isLast {
                Capsule().fill(.quaternary).frame(width: 2)
            }
        }
        .padding(.top, 7)
        .accessibilityHidden(true)
    }
}

private struct StatusBadge: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}
