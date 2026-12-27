/// What the menus of the sidebar's rows ask (`SidebarDialogs`).
enum SidebarDialog {
    /// The folders to leave out of their database.
    case excluding([LibraryFilter])
    /// Those that were, to bring them back.
    case excludedFolders(database: Int64)
    case renaming(SoundDatabase)
    case removing(SoundDatabase)
    case removingTranscripts(SoundDatabase)
}
