import Foundation

/// Puts a downloaded version in place of this one, then opens it. Windows has its own.
enum UpdateInstaller {
    /// How the name of its file ends on GitHub, as Tools/build.sh package writes it.
    static let suffix = "-macOS.pkg"
    static let note: String? = "macOS asks for an administrator's password to install it."
    /// What has to be done first.
    static let problem: String? = nil

    private static let app = "/Applications/Soundiver.app"

    /// As the administrator, in a folder that only they can write in: what is checked there is what is installed.
    static let script = """
        set -e
        folder=$(/usr/bin/mktemp -d /private/var/tmp/Soundiver.XXXXXX)
        trap '/bin/rm -rf "$folder"' EXIT
        /bin/cp "$1" "$folder/Soundiver.pkg"
        echo "$2  $folder/Soundiver.pkg" | /usr/bin/shasum -a 256 -c - > /dev/null
        printf '%s' "$3" > "$folder/choices.plist"
        /usr/sbin/installer -pkg "$folder/Soundiver.pkg" -applyChoiceChangesXML "$folder/choices.plist" -target /
        """

    /// Refused by the user: a `CancellationError`.
    static func install(_ file: URL, _ update: AppUpdate) async throws {
        let ask = """
            on run argv
                do shell script "/bin/sh -c " & quoted form of (item 1 of argv) & " sh " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv) & " " & quoted form of (item 4 of argv) with prompt (item 5 of argv) with administrator privileges
            end run
            """
        let answer = try await run("/usr/bin/osascript", ["-e", ask, script, file.path(percentEncoded: false), update.sha256, choices(), "Soundiver wants to install version \(update.version)."])
        // What AppleScript says when "Cancel" is clicked.
        if answer.contains("(-128)") { throw CancellationError() }
        if let answer = answer.isEmpty ? nil : answer { throw ParakeetError(errorDescription: "It can't be installed. \(answer)") }
        try? FileManager.default.removeItem(at: file)
        // The new one, once this one is gone.
        let opener = Process()
        opener.executableURL = URL(filePath: "/bin/sh")
        opener.arguments = ["-c", "while /bin/kill -0 $1 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app]
        try opener.run()
    }

    /// The plug-ins that aren't there were left out by the user: they stay out. The names are those of Installer/Distribution.xml.
    static func choices(in plugIns: URL = URL(filePath: "/Library/Audio/Plug-Ins")) -> String {
        let absent = [("vst3", "VST3", "vst3"), ("au", "Components", "component")].filter { _, folder, kind in
            !["Sampler", "Host"].contains { FileManager.default.fileExists(atPath: plugIns.appending(path: "\(folder)/Soundiver \($0).\(kind)").path(percentEncoded: false)) }
        }
        let changes = absent.map { "<dict><key>choiceIdentifier</key><string>\($0.0)</string><key>choiceAttribute</key><string>selected</string><key>attributeSetting</key><integer>0</integer></dict>" }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><array>\(changes.joined())</array></plist>"
    }

    /// Empty when it went well, or else what it says.
    static func run(_ program: String, _ arguments: [String]) async throws -> String {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
                let said = String(decoding: (try? errors.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: process.terminationStatus == 0 ? "" : said.isEmpty ? "Error \(process.terminationStatus)." : said)
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
