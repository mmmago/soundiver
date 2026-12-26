/// What a project keeps of the Host.
struct HostState: Codable {
    var version = 1
    /// The place of a track in the mixer of the app, or the master.
    var strip = SamplerRenderer.master
}
