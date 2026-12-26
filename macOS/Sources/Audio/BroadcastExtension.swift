import Foundation

/// A "bext" chunk (EBU Tech 3285).
struct BroadcastExtension: Sendable {
    /// As written, its line breaks kept: a recorder's fields are one per line.
    let rawDescription: String
    let originator: String
    let originatorReference: String
    /// "yyyy-mm-dd" and "hh:mm:ss", though some write other separators.
    let originationDate: String
    let originationTime: String
    /// The first sample's time since midnight, in samples.
    let timeReference: UInt64
    let version: Int
    /// LUFS, LU and dBTP, from version 2 when measured.
    let loudness: Double?
    let loudnessRange: Double?
    let truePeak: Double?
    let codingHistory: String
}
