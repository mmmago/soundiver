/// The sounds a scan has added to a database.
struct SoundAddition: Identifiable, Equatable, Sendable {
    let databaseID: Int64
    var fileIDs: Set<Int64>

    var id: Int64 { databaseID }

    func title(database: String) -> String {
        let sounds = fileIDs.count == 1 ? "1 sound has" : "\(fileIDs.count.formatted()) sounds have"
        return "\(sounds) been added to the “\(database)” database."
    }

    var question: String { "Would you like to automatically categorize \(fileIDs.count == 1 ? "it" : "them")?" }
}
