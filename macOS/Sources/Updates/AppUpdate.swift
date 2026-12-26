import Foundation

/// A newer version than this one, as GitHub's releases have it.
struct AppUpdate: Identifiable, Equatable {
    let version: String
    /// Those that this one hasn't, most recent first: `version` and the ones before it.
    let releases: [AppRelease]
    let file: URL
    let length: Int64
    let sha256: String

    var id: String { version }

    static func == (a: Self, b: Self) -> Bool { a.version == b.version && a.sha256 == b.sha256 }

    /// Only the app that is published there: another build of it, with an identifier of its own, is never replaced by it.
    static let isOffered = AppIdentity.bundleIdentifier == "io.github.mmmago.Soundiver"

    /// Another address can only be given as the app is opened ("-updateFeed <address>"), to try it all with a server of one's own: a preference would let
    /// any program choose what is installed.
    static let ownFeed: URL? = {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.firstIndex(of: "-updateFeed").flatMap { arguments.indices.contains($0 + 1) ? URL(string: arguments[$0 + 1]) : nil }
    }()
    static let feed = ownFeed ?? URL(string: "https://api.github.com/repos/mmmago/soundiver/releases?per_page=30")!

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String, browser_download_url: URL, size: Int64
            /// "sha256:…"
            let digest: String?
        }
        let tag_name: String, draft: Bool, prerelease: Bool, published_at: String?, body: String?, assets: [Asset]

        /// "1.2", of the tag "v1.2" or "1.2".
        var version: String? {
            let text = tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
            return text.wholeMatch(of: /\d+(\.\d+)*/) == nil ? nil : text
        }
    }

    /// The most recent one that has an installer for this system (its name ends in `suffix`), nil when there is none after `current`.
    static func newest(in data: Data, after current: String, suffix: String, isTrusted: (URL) -> Bool = isFromGitHub) throws -> AppUpdate? {
        let newer = try JSONDecoder().decode([Release].self, from: data)
            .filter { !$0.draft && !$0.prerelease }
            .compactMap { release in release.version.map { (version: $0, release: release) } }
            .filter { AppRelease.isVersion($0.version, newerThan: current) }
            .sorted { AppRelease.isVersion($0.version, newerThan: $1.version) }
        for (index, one) in newer.enumerated() {
            guard let asset = one.release.assets.first(where: { $0.name.hasSuffix(suffix) }), isTrusted(asset.browser_download_url), asset.size > 0,
                  let digest = asset.digest, digest.hasPrefix("sha256:"), digest.count == 71 else { continue }
            let releases = newer[index...].map { version, release in
                AppRelease(version: version, date: release.published_at.flatMap { try? Date($0, strategy: .iso8601) }, notes: release.body ?? "")
            }
            return AppUpdate(version: one.version, releases: releases, file: asset.browser_download_url, length: asset.size, sha256: String(digest.dropFirst(7)))
        }
        return nil
    }

    static func isFromGitHub(_ url: URL) -> Bool {
        ownFeed != nil || url.scheme == "https" && url.host() == "github.com" && url.path().lowercased().hasPrefix("/mmmago/soundiver/releases/")
    }
}
