/// What `TranscriptControl`, left of Universe, shows: the transcription of the database chosen in the sidebar.
enum TranscriptBar: Equatable {
    /// No database is chosen, and none is transcribed.
    case unavailable
    case ready
    /// macOS downloads the language first.
    case downloading
    case transcribing
    /// Its words can be searched.
    case searchable
}
