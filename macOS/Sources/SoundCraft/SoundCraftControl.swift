import Foundation

extension SoundCraftClient {
    /// Sets the port in the environment that macOS gives to the apps it opens, until the user logs out: nothing is written in SoundCraft nor on
    /// the disk. A SoundCraft that is already open doesn't see it.
    static func enableControl() throws {
        let launchctl = Process()
        launchctl.executableURL = URL(filePath: "/bin/launchctl")
        launchctl.arguments = ["setenv", "SOUNDCRAFT_CONTROL_PORT", String(controlPort)]
        try launchctl.run()
    }
}
