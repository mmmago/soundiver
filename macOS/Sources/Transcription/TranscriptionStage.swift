/// How far the transcription of a whole database is. Kept in the library.
enum TranscriptionStage: Int64, Sendable {
    /// Not asked for, or stopped.
    case none
    /// Goes on by itself the next time the app is opened, or the disk connected.
    case started
    /// Done once: its words can be searched. The sounds added since are transcribed as they come.
    case done
}
