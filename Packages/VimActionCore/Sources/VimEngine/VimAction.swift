/// An abstract action produced by the engine: one complete command, with its count.
/// It expresses only "what to do"; "how to execute it" (an AX call or key synthesis) is the job of an
/// executor, an `ActionPerforming`.
///
/// Every count is at least 1. The engine caps counts at 1,000, and at 33 for `scroll`.
public enum VimAction: Hashable, Sendable {
    /// Moves the cursor, `count` times over. Repeating a motion to a fixed place (`lineStart`,
    /// `documentEnd`, ...) changes nothing, so the count can be ignored there.
    case move(Motion, count: Int)
    case edit(Operator, TextRange)
    /// Starts a Visual selection session, always a new one: any leftover session state is
    /// discarded and the anchor resets to the current caret. If `linewise` (entered with V), the whole
    /// current line is selected immediately. The anchor and the actual range are executor state.
    /// The engine enters Visual only on `done`.
    case beginSelection(linewise: Bool)
    /// v↔V switch while a session is active — keeps the anchor and only swaps and re-applies the wise.
    /// With no active session, it is treated as a new session like `beginSelection` (defensive rule).
    /// On any outcome but `done` the engine stays in the old kind of Visual, so leave the session and the
    /// on-screen selection as they were.
    case switchSelectionWise(linewise: Bool)
    /// A motion in Visual: extends the selection rather than moving, with the same count rule as `move`.
    /// Line rounding in a linewise session is up to the executor, which knows the wise.
    /// The engine stays in Visual whatever the outcome.
    case extendSelection(Motion, count: Int)
    /// Leaves Visual — clears (collapses) the on-screen selection. The engine returns to Normal whatever
    /// the outcome.
    case clearSelection
    /// Opens a new line — `o` (below) / `O` (above) — and leaves the cursor on it. The engine enters
    /// Insert on `done`. A leading count is ignored — Vim's `3o`
    /// "repeat the typed text" cannot be expressed without remembering the Insert session (same principle as 3i).
    case openLine(above: Bool)
    /// Paste — `p` (after) / `P` (before). The count is one edit unit
    /// (`3p` = three copies at once, the `3x` rule). Deciding charwise/linewise for the clipboard
    /// content is the job of the executor, which knows the clipboard — v1 uses the system clipboard, no registers.
    case paste(before: Bool, count: Int)
    /// Undo — `u`. Delegated to the app's native undo, `count` steps of it.
    case undo(count: Int)
    /// Redo — `Ctrl-r`. The mirror of `undo`, delegated to the app's native redo.
    case redo(count: Int)
    /// Viewport scroll — `Ctrl-d`/`Ctrl-u` (half), `Ctrl-f`/`Ctrl-b` (full), `count` times over.
    /// The means of execution (key synthesis vs AX) and whether the cursor moves along are the executor's job.
    /// Vim's "count = set the scroll line count" cannot be expressed, so it is accepted as repetition.
    case scroll(ScrollExtent, forward: Bool, count: Int)

    /// Scroll unit — the direction is carried by the `forward` parameter, not by the case
    /// (the Bool direction convention of `openLine(above:)`/`paste(before:)`).
    public enum ScrollExtent: Hashable, Sendable {
        case halfPage
        case fullPage
    }

    /// The kind of edit operator. The range it applies to is carried alongside by `TextRange`.
    public enum Operator: Hashable, Sendable {
        case delete
        /// Deletes the range and leaves the cursor where typing should start. The engine enters Insert on
        /// `done`, and goes to Normal on any other outcome.
        case change
        case yank
    }

    /// The range an operator applies to.
    public enum TextRange: Hashable, Sendable {
        /// From the cursor to the point reached by applying the motion count times — one edit unit (`d3w`
        /// is not move repeated 3 times but a range that deletes 3 words at once).
        case motion(Motion, count: Int)
        /// The text object under the cursor — `diw`/`daw`.
        case textObject(TextObject)
        /// count lines starting at the current line — `dd`, `2dd`.
        case line(count: Int)
        /// A linewise motion range — `dj` (current + next line), `dG` (from current to the last line).
        /// Interpreting how many lines in total is the executor's job. Absolute motions (G/gg) only ever
        /// come with count 1 — with a count attached, the engine treats it as invalid.
        case linewiseMotion(Motion, count: Int)
        /// The current selection — Visual's `y d x c s`. The actual range comes from the selection
        /// state the executor maintains.
        ///
        /// The engine leaves Visual whatever the outcome. Deleting removes the on-screen selection by
        /// itself; a `yank` includes collapsing it to its start, as Vim does.
        case selection
        /// Every whole line the current selection touches — Visual's `S` on a charwise selection.
        /// Otherwise the same as `selection`.
        case selectedLines
    }

    /// A text object. The actual meaning of its boundaries (what a word is, how much surrounding whitespace,
    /// inside/including quotes, nested brackets) is decided by the executor; the engine emits only the kind and scope.
    public enum TextObject: Hashable, Sendable {
        case word(Scope)
        /// Quote objects — `ci"`/`da'`/``yi` ``.
        case quote(Quote, Scope)
        /// Bracket pair objects — `ci(`/`da[`/`yiB`. Completing with either the opening or closing key gives the same kind.
        case pair(Pair, Scope)

        public enum Quote: Hashable, Sendable {
            case double
            case single
            case backtick
        }

        public enum Pair: Hashable, Sendable {
            case paren
            case bracket
            case brace
            case angle
        }

        /// `i` (inner: the object body only) / `a` (around: including surrounding whitespace).
        public enum Scope: Hashable, Sendable {
            case inner
            case around
        }
    }
}

/// The kind of cursor movement. The actual meaning of word and line boundaries (where a word ends, etc.)
/// is decided by the executor; the engine emits only abstract cases.
public enum Motion: Hashable, Sendable, CaseIterable {
    case charLeft
    case charRight
    case lineUp
    case lineDown
    case wordForward
    case wordBackward
    case wordEndForward
    case lineStart
    case lineFirstNonBlank
    case lineEnd
    case documentStart
    case documentEnd
    /// `a` only. In Vim, `l` (charRight) stops on the last character of the line, but append has to
    /// go past the last character, so it is a separate case the executor can tell apart.
    case charRightForAppend
    /// `A` only. `$` (lineEnd) lands on the last character, `A` after it — same reason as above.
    case lineEndForAppend
    /// `I` only. On a line of only blanks `^` lands on the last blank, `I` after it.
    case lineFirstNonBlankForInsert
}
