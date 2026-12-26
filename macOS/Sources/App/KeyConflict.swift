/// Why a shortcut can't simply be given to an action.
enum KeyConflict: Equatable {
    /// Other actions have it: they lose it if the user goes on.
    case used(by: [KeyAction])
    /// It can't be taken: a key of the list, or the shortcut of a menu.
    case reserved(String)
}
