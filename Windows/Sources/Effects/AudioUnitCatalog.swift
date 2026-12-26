extension EffectCatalog {
    /// There are none on Windows.
    static func audioUnits() -> ([EffectPlugin], [EffectPlugin.Kind: UInt32]) { ([], [:]) }
}

extension EffectPlugin.Format {
    /// Those the list of effects lets the user choose between.
    static let offered: [Self] = [.vst3]
}
