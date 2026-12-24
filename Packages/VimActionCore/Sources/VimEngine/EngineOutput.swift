/// What to do with the key just given to `VimEngine.handle(_:)`.
public enum EngineOutput: Hashable, Sendable {
    /// Let the original key reach the app unchanged.
    case passthrough
    /// Drop the key. There is nothing to run: it switched the mode, extended a partial command, or was invalid.
    case swallow
    /// Drop the key and run this action in its place.
    ///
    /// The engine now waits: it keeps its mode until the action's result is passed to
    /// `VimEngine.finish(_:)`. A command is always exactly one action, so it has exactly one result.
    case perform(VimAction)
}
