import SDPlatform
import SoundiverKit

extension SoundCraftClient {
    /// Sets the port in the user's environment, which Windows gives to the apps opened afterwards. A SoundCraft that is already open doesn't see it.
    static func enableControl() throws {
        _ = "SOUNDCRAFT_CONTROL_PORT".withWide { name in String(controlPort).withWide { sd_environment_set(name, $0) } }
    }
}
