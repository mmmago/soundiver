import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
@testable import Soundiver

@Suite struct UpdateTests {
    private static let digest = "sha256:" + String(repeating: "ab", count: 32)

    private func release(_ tag: String, files: [String] = ["-macOS.pkg", "-Windows-x64.exe"], digest: String? = digest, host: String = "github.com", more: [String: Any] = [:]) -> [String: Any] {
        let assets = files.map { ending -> [String: Any] in
            ["name": "Soundiver-\(tag)\(ending)", "browser_download_url": "https://\(host)/mmmago/Soundiver/releases/download/\(tag)/Soundiver-\(tag)\(ending)", "size": 1000, "digest": digest ?? NSNull()]
        }
        return ["tag_name": tag, "draft": false, "prerelease": false, "published_at": "2027-01-02T03:04:05Z", "body": "- New in \(tag)", "assets": assets].merging(more) { $1 }
    }

    private func newest(_ releases: [[String: Any]], after current: String = "1.0", suffix: String = "-macOS.pkg") throws -> AppUpdate? {
        try AppUpdate.newest(in: JSONSerialization.data(withJSONObject: releases), after: current, suffix: suffix)
    }

    @Test func findsTheNewestVersion() throws {
        // In whatever order, with those that were missed, most recent first.
        let update = try #require(try newest([release("v1.2"), release("v1.10"), release("1.0"), release("0.9")]))
        #expect(update.version == "1.10" && update.releases.map(\.version) == ["1.10", "1.2"] && update.releases[0].notes == "- New in v1.10")
        #expect(update.file.lastPathComponent == "Soundiver-v1.10-macOS.pkg" && update.length == 1000 && update.sha256 == String(repeating: "ab", count: 32))
        #expect(update.releases[0].date == Date(timeIntervalSince1970: 1_798_859_045))
        #expect(try newest([release("v1.0"), release("v0.9")]) == nil && newest([]) == nil)
        #expect(try newest([release("v1.1")], after: "1.1") == nil && newest([release("v1.1")], after: "1.1.1") == nil)
        // One system may come before the other.
        let mixed = [release("v1.2", files: ["-macOS.pkg"]), release("v1.1")]
        #expect(try newest(mixed)?.version == "1.2")
        let windows = try #require(try newest(mixed, suffix: "-Windows-x64.exe"))
        #expect(windows.version == "1.1" && windows.releases.map(\.version) == ["1.1"])
        #expect(try newest(mixed, suffix: "-Windows-arm64.exe") == nil)
    }

    @Test func leavesOutWhatIsNotToBeInstalled() throws {
        #expect(try newest([release("v2.0", more: ["draft": true]), release("v2.1", more: ["prerelease": true]), release("nightly"), release("v2.2-beta")]) == nil)
        // Without a checksum, or from elsewhere.
        #expect(try newest([release("v2.0", digest: nil), release("v2.1", digest: "md5:1234"), release("v2.2", host: "example.com")]) == nil)
        #expect(!AppUpdate.isFromGitHub(URL(string: "http://github.com/mmmago/Soundiver/releases/download/v2/a.pkg")!) && !AppUpdate.isFromGitHub(URL(string: "https://github.com/another/Soundiver/releases/download/v2/a.pkg")!))
        #expect(throws: (any Error).self) { try AppUpdate.newest(in: Data("{\"message\": \"Not Found\"}".utf8), after: "1.0", suffix: "-macOS.pkg") }
    }

    @MainActor @Test func showsWhatIsNewOncePerVersion() throws {
        let name = "SoundiverTests-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(UpdatePresentation.isNewHere("1.0", in: defaults) && !UpdatePresentation.isNewHere("1.0", in: defaults))
        #expect(UpdatePresentation.isNewHere("1.1", in: defaults) && !UpdatePresentation.isNewHere("1.1", in: defaults))
        // What the About window shows for it.
        #expect(AppRelease.all.first?.version == AboutWindowView.currentVersion)
    }

    /// Without the administrator's password, nor the installer: the script up to there.
    @Test func checksThePackageBeforeItIsInstalled() async throws {
        let scratch = try Scratch(), package = scratch.url.appending(path: "it's one.pkg"), done = scratch.url.appending(path: "done.plist")
        try Data("package".utf8).write(to: package)
        let sum = SHA256.hash(data: Data("package".utf8)).map { String(format: "%02x", $0) }.joined()
        let script = UpdateInstaller.script.replacing("/usr/sbin/installer -pkg \"$folder/Soundiver.pkg\" -applyChoiceChangesXML \"$folder/choices.plist\" -target /", with: "/bin/cp \"$folder/choices.plist\" \"$4\"")
        #expect(script.contains("\"$4\""))
        func run(_ sum: String) async throws -> String {
            try await UpdateInstaller.run("/bin/sh", ["-c", script, "sh", package.path(percentEncoded: false), sum, UpdateInstaller.choices(in: scratch.url), done.path(percentEncoded: false)])
        }
        #expect(try await !run(String(repeating: "0", count: 64)).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: done.path(percentEncoded: false)))
        #expect(try await run(sum).isEmpty)
        // No plug-ins there: they stay out.
        let choices = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: done), format: nil) as? [[String: Any]])
        #expect(choices.map { $0["choiceIdentifier"] as? String } == ["vst3", "au"] && choices.allSatisfy { $0["attributeSetting"] as? Int == 0 })
        try FileManager.default.createDirectory(at: scratch.url.appending(path: "VST3/Soundiver Host.vst3"), withIntermediateDirectories: true)
        #expect(UpdateInstaller.choices(in: scratch.url).contains("<string>au</string>") && !UpdateInstaller.choices(in: scratch.url).contains("<string>vst3</string>"))
    }

    /// TEST_RUNNER_UPDATE_PICTURE=<file.png>: the sheet as it's offered, downloaded, installed and refused, then the About window.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["UPDATE_PICTURE"] != nil)) func drawsTheSheet() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["UPDATE_PICTURE"]), scratch = try Scratch()
        let model = try AppModel(store: LibraryStore(location: scratch.url.appending(path: "Library.sqlite")))
        let update = try #require(try newest([release("v1.2", more: ["body": AppRelease.all[0].notes]), release("v1.1")]))
        let phases = [AppUpdater.Phase.offered, .downloading(0.4), .installing, .failed("It can't be installed. The disk is full.")]
        let view = NSHostingView(rootView: HStack(alignment: .top, spacing: 0) {
            ForEach(phases.indices, id: \.self) { UpdateSheet(model: model, updater: AppUpdater(update: update, phase: phases[$0]), update: update) }
            AboutWindowView().frame(width: 640, height: 452).padding(.top, 24)
        }.background(Color(white: 0.16)))
        view.appearance = NSAppearance(named: .darkAqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(1))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(filePath: path))
    }
}
