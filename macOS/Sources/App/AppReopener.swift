import Foundation

/// Opens an app again once this one is gone.
enum AppReopener {
    static func reopen(_ app: String = Bundle.main.bundlePath) throws {
        let opener = Process()
        opener.executableURL = URL(filePath: "/bin/sh")
        opener.arguments = ["-c", "while /bin/kill -0 $1 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), app]
        try opener.run()
    }
}
