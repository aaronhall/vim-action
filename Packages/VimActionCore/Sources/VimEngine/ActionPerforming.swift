/// Carries out `VimAction`s in the focused app: an executor. The engine decides what a key sequence
/// means; an executor decides how to make it happen, and reports whether it did.
///
/// What a caller guarantees:
/// - One action at a time. The next call comes only after the previous one has returned, unless that one
///   was cancelled: the caller may not wait for a cancelled call to return.
/// - The call doesn't run on the main thread, so it may wait for the app.
///
/// What an executor must do:
/// - **Always return.** Keyboard input waits for the result, so put a time limit on anything that
///   depends on the app. The caller has one too: 500 ms, plus 10 ms for each further step of a count.
///   A step is one key, so some counts are worth more: 30 for a scroll, 3 for an edit by `w`, 2 for an
///   edit of lines upwards. After that it cancels the call and treats the action as failed.
/// - Return `done` only when the whole action is finished, including every repetition of its count.
/// - Never carry out part of an action it can't complete: return `unsupported` before sending anything.
/// - Leave the mode alone. For a `change` or `openLine`, prepare the text and the cursor; the engine
///   enters Insert when it gets `done`.
/// - **Stop when its task is cancelled.** That is how a caller interrupts a long action such as `1000j`.
///   Check `Task.isCancelled` between steps and return `failed`. Send nothing more, with one exception:
///   if you selected something to carry out this action, collapse that selection first, even if it takes
///   a key press. Left in place, the next key could replace it. The caller waits up to 200 ms for this
///   before it goes on, so return as soon as it's done.
///
/// In a module whose default isolation is the main actor, declare the conforming type `nonisolated`.
public protocol ActionPerforming: Sendable {
    /// Carries out `action` on `target` and returns its one result.
    @concurrent
    func perform(_ action: VimAction, on target: FocusTarget) async -> ActionOutcome
}
