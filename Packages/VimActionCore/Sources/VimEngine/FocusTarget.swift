/// What had the keyboard focus when the user finished a command: where an action is to be carried out.
///
/// It is a snapshot. Focus can move while an action runs, so an executor that needs to know whether it is
/// still in the same place has to check for itself. The defaults mean "nothing is known".
public struct FocusTarget: Hashable, Sendable {
    /// The process that owns the focused element (a `pid_t`), or `nil` if no app is being observed.
    public var processID: Int32?
    /// The frontmost app's bundle ID, or `nil` if it has none.
    public var bundleID: String?
    /// Whether the focused element is a box the user can type into.
    public var inputBox: InputBox
    /// How precisely text can be edited there.
    public var editPath: EditPath
    /// Whether it is known to be a single-line field, where Return may submit instead of adding a line.
    /// `false` also covers "not known".
    public var isSingleLine: Bool

    public init(
        processID: Int32? = nil,
        bundleID: String? = nil,
        inputBox: InputBox = .unknown,
        editPath: EditPath = .unknown,
        isSingleLine: Bool = false
    ) {
        self.processID = processID
        self.bundleID = bundleID
        self.inputBox = inputBox
        self.editPath = editPath
        self.isSingleLine = isSingleLine
    }

    public enum InputBox: Hashable, Sendable {
        case yes
        /// It is something else, such as a file list. An editing shortcut sent there can do damage: it
        /// may delete or undo something that isn't text.
        case no
        /// It hasn't been read yet, or couldn't be. This is not a hint in either direction, so the
        /// danger described under `no` still applies.
        case unknown
    }

    public enum EditPath: Hashable, Sendable {
        /// The text can be read and an exact range selected.
        case exact
        /// Only the app's own keyboard shortcuts work.
        case approximate
        /// It hasn't been checked, or the check failed.
        case unknown
    }
}
