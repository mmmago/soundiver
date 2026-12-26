/// From the file's channels to what the player node gets: the conversion, the width, the solo, the pan, then the routing
/// to the interface, unless the effects do it after the chain. The width and the pan are apart so that they can change while the sound plays.
struct HeardChannels: Equatable, Sendable {
    /// From the file to the channels of the sound.
    let conversion: ChannelMap
    /// From the channels of the sound to the outputs. nil when the effects route them.
    let routing: ChannelMap?
    var solo: ChannelSolo?

    func map(_ image: StereoImage) -> ChannelMap {
        let sound = image.applied(to: conversion, solo: solo)
        return routing.map(sound.followed) ?? sound
    }

    /// How many channels the player node gets.
    var count: Int { (routing ?? conversion).gains.count }
}
