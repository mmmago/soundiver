/// The transcription of a database, until the user confirms it.
struct TranscriptionRequest {
    let database: SoundDatabase
    /// Those macOS has to download first, "fr_BE", or Parakeet's when it isn't installed.
    let missingLanguages: [String]

    var message: String {
        let warning = "This will automatically transcribe the whole database. This can take a while, depending on the number of files and tracks."
        guard !missingLanguages.isEmpty else { return warning }
        if missingLanguages == [TranscriptionEngine.parakeetLanguage] {
            return warning + "\n\nParakeet, which transcribes, is downloaded first: \(ParakeetModel.size), once."
        }
        return warning + "\n\nmacOS first downloads \(missingLanguages.map(TranscriptionLanguages.name).formatted(.list(type: .and)))."
    }
}
