import VimEngine

/// What the planner is given: a window of the text, where the cursor is, and the command.
///
/// All offsets are in UTF-16 units from the start of the whole text, as macOS counts them.
public struct PlannerInput: Sendable {
    /// Part of the text, around the cursor. It may be all of it.
    public var window: String
    /// Where the window starts in the whole text.
    public var windowStart: Int
    /// The length of the whole text.
    public var totalLength: Int
    /// The selection, empty for a plain caret. The caret sits between characters, and the character "under
    /// the cursor" is the one to its right, or the line's last one when the caret is at the end of a line.
    /// Commands start from the lower bound.
    public var selection: Range<Int>
    public var action: VimAction
    /// The column that `j` and `k` aim for: pass back the `column` of the previous plan, or `nil` to take
    /// the column the cursor is in.
    public var column: DesiredColumn?
    /// What `p` and `P` would paste, or `nil` if the clipboard holds no text. Only they read it.
    public var clipboard: Clipboard?

    public init(
        window: String, windowStart: Int = 0, totalLength: Int? = nil, selection: Range<Int>,
        action: VimAction, column: DesiredColumn? = nil, clipboard: Clipboard? = nil
    ) {
        self.window = window
        self.windowStart = windowStart
        self.totalLength = totalLength ?? windowStart + window.utf16.count
        self.selection = selection
        self.action = action
        self.column = column
        self.clipboard = clipboard
    }
}

public struct Clipboard: Hashable, Sendable {
    public var text: String
    /// Whether it is whole lines, to be pasted above or below a line.
    public var isLinewise: Bool

    /// Pass `isLinewise` for text a plan put there, from `EditPlan.isLinewise`. Otherwise it is whole
    /// lines if it ends with a line break.
    public init(text: String, isLinewise: Bool? = nil) {
        self.text = text
        self.isLinewise = isLinewise ?? (text.last.map(TextWindow.isLineBreak) ?? false)
    }
}

/// The column that vertical movement aims for, counted in characters from the start of the line.
public enum DesiredColumn: Hashable, Sendable {
    case at(Int)
    /// The end of every line, however long: what `$` leaves behind.
    case lineEnd
}

/// How to carry a command out. In order: select `selection`, perform `steps`, then, if `caret` is not
/// `nil`, put the caret there.
public struct EditPlan: Equatable, Sendable {
    /// What to select first. Empty means putting the caret there. Never splits a character.
    public var selection: Range<Int>
    public var steps: [Step]
    /// Where the caret belongs afterwards, as an offset in the text as it is after the steps. `nil` means
    /// wherever the last step left it.
    public var caret: Int?
    /// Whether what `cut` or `copy` puts on the clipboard is whole lines. The text doesn't always show
    /// it: the last line has no newline to take along.
    public var isLinewise: Bool
    /// The column to pass with the next action. `nil` means the next one takes it from the cursor.
    public var column: DesiredColumn?

    public init(
        selection: Range<Int>, steps: [Step] = [], caret: Int? = nil, isLinewise: Bool = false,
        column: DesiredColumn? = nil
    ) {
        self.selection = selection
        self.steps = steps
        self.caret = caret
        self.isLinewise = isLinewise
        self.column = column
    }

    public enum Step: Hashable, Sendable {
        /// Cut the selection to the clipboard. Only ever on a non-empty selection.
        case cut
        /// Copy the selection to the clipboard. Only ever on a non-empty selection.
        case copy
        /// Paste the clipboard once. `3p` is three of these, with a `newLine` between where the text
        /// needs one. It counts as one edit (`VimAction.paste`, docs/KEYBINDINGS.md), so an executor has
        /// to join them into a single paste, which one undo takes back.
        case paste
        /// Insert a line break at the caret, as Return does.
        case newLine
        /// Delete the character before the caret, as Backspace does.
        case deleteBackward
    }
}

public enum PlanResult: Equatable, Sendable {
    /// The command succeeds in Vim. The plan may have nothing in it to do.
    case plan(EditPlan)
    /// Vim would refuse the command. Change nothing.
    case nothingToDo
    /// The window doesn't reach far enough to be sure. Ask again with a larger one.
    case needsMoreText
    /// Not something the planner works out: Visual mode, undo, redo and scrolling.
    case unsupported
}

/// Works out what exactly a Vim command selects and does, as Vim itself would.
///
/// Expected results come from real Vim (`Scripts/vim-fixtures.py`, which also lists where this differs).
public enum Planner {
    public static func plan(_ input: PlannerInput) -> PlanResult {
        do {
            let text = try TextWindow(input)
            let cursor = try text.cursor(at: input.selection.lowerBound)
            switch input.action {
            case .move(let motion, let count):
                return try text.planMove(motion, count: count, from: cursor, column: input.column)
            case .edit(let op, let range):
                return try text.planEdit(op, range, from: cursor, column: input.column)
            case .openLine(let above):
                return try text.planOpenLine(above: above, from: cursor)
            case .paste(let before, let count):
                guard let clipboard = input.clipboard else { return .nothingToDo }
                return try text.planPaste(clipboard, before: before, count: count, from: cursor)
            case .beginSelection, .switchSelectionWise, .extendSelection, .clearSelection, .undo,
                .redo, .scroll:
                return .unsupported
            }
        } catch {
            return .needsMoreText
        }
    }
}
