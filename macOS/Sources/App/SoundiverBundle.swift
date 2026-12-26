import Foundation

// In the plug-ins, both are others: `Bundle.main` and the standard preferences are the DAW's (Plugins/Sampler/PluginBundle.swift).

extension Bundle {
    static var soundiver: Bundle { .main }
}

extension UserDefaults {
    static var soundiver: UserDefaults { .standard }
}
