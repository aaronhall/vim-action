/// The result of one `VimAction`. The engine enters Insert or Visual only on `done`, so what a user
/// types after a command lands in the text only if the command worked.
public enum ActionOutcome: Hashable, Sendable {
    /// Vim would call it successful. That includes having nothing to move or delete where Vim doesn't
    /// mind: `cc` on an empty line, or `A` with the cursor already at the end.
    ///
    /// Return it only once everything has been sent to the app, because typing may resume right after.
    case done
    /// Vim would refuse the command, such as `ci"` on a line with no quotes. Nothing was changed.
    case nothingToDo
    /// This action can't be carried out on this target. Nothing was changed or sent.
    case unsupported
    /// It was tried and didn't work, so the app may be left partway through. The reason is for the log,
    /// so it must never contain the user's text.
    case failed(String)
}
