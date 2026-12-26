import SwiftUI

/// The About window: the app's version and credits, above every released version (most recent first) with its notes.
struct AboutWindowView: View {
    static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(minWidth: 460, idealWidth: 520, maxWidth: 720, minHeight: 420, idealHeight: 640, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Soundiver")
                    .font(.title2.bold())
                Text("Version \(Self.currentVersion)")
                    .foregroundStyle(.secondary)
                Text("made by Lucas Magotteaux")
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .fixedSize()
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                // Over a hidden copy of the coffee button: both buttons have the same size.
                BuyMeACoffeeButton()
                    .hidden()
                    .overlay { ViewOnGitHubButton() }
                BuyMeACoffeeButton()
            }
            .fixedSize()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private var content: some View {
        if AppRelease.all.isEmpty {
            ContentUnavailableView("No Release Notes Yet", systemImage: "doc.text")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(AppRelease.all) { release in
                        ReleaseNotesRow(release: release, isLast: release.id == AppRelease.all.last?.id)
                    }
                }
                .padding(24)
            }
        }
    }
}
