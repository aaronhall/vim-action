//
//  ShortcutPlan.swift
//  VimAction
//

import Carbon.HIToolbox
import CoreGraphics
import VimEngine

/// One key press to synthesize.
nonisolated struct KeyStroke: Equatable, Sendable {
    let keyCode: CGKeyCode
    let flags: CGEventFlags

    init(_ keyCode: Int, _ flags: CGEventFlags = []) {
        self.keyCode = CGKeyCode(keyCode)
        self.flags = flags
    }
}

/// How the clipboard's text pastes: as part of a line, or as whole lines.
nonisolated enum PasteWise: Hashable, Sendable {
    case charwise
    case linewise

    /// The guess for text somebody else copied: a trailing newline means whole lines. `nil` if there is
    /// no text to paste.
    init?(clipboardText text: String?) {
        guard let text, !text.isEmpty else { return nil }
        self = text.last?.isNewline == true ? .linewise : .charwise
    }
}

/// One step of a plan: a key, and what it leaves behind.
nonisolated struct ShortcutStep: Equatable, Sendable {
    enum Effect: Hashable, Sendable {
        /// Leaves no selection behind: a move, a command, or collapsing a selection.
        case plain
        /// Extends the selection.
        case select
        /// Copies the selection, which stays.
        case copy
        /// Cuts the selection, which is then gone.
        case cut
    }

    let key: KeyStroke
    let effect: Effect

    static func plain(_ key: KeyStroke) -> ShortcutStep { ShortcutStep(key: key, effect: .plain) }
    static func select(_ key: KeyStroke) -> ShortcutStep { ShortcutStep(key: key, effect: .select) }
    static func copy(_ key: KeyStroke) -> ShortcutStep { ShortcutStep(key: key, effect: .copy) }
    static func cut(_ key: KeyStroke) -> ShortcutStep { ShortcutStep(key: key, effect: .cut) }
}

/// The app shortcuts that carry out each command. The sequences come from upstream's key mappers
/// (git history at commit `3924469`), where they were tried in real apps.
///
/// Nothing here reads the app's text, so a few sequences go wrong at the edge of a line or document:
/// `x` at the end of a line takes the newline, and `dw` inside the last word of the text takes the letters
/// before the cursor. `docs/KEYBINDINGS.md` lists these.
///
/// Command keys carry their QWERTY key codes (`X`, `C`, `V`, `Z`). The executor replaces them with the
/// keys that type those letters in the current layout.
nonisolated enum ShortcutPlan {
    static let left = KeyStroke(kVK_LeftArrow)
    static let right = KeyStroke(kVK_RightArrow)
    static let up = KeyStroke(kVK_UpArrow)
    static let down = KeyStroke(kVK_DownArrow)
    static let commandLeft = KeyStroke(kVK_LeftArrow, .maskCommand)
    static let commandRight = KeyStroke(kVK_RightArrow, .maskCommand)
    /// Outside a text field, a browser takes these as back and forward, so no move sends them there.
    static let browserHistoryKeys = [commandLeft, commandRight]
    /// Not a plain Return, which sends the message in many apps.
    static let newLine = KeyStroke(kVK_Return, .maskShift)
    static let cut = KeyStroke(kVK_ANSI_X, .maskCommand)
    static let copy = KeyStroke(kVK_ANSI_C, .maskCommand)
    static let paste = KeyStroke(kVK_ANSI_V, .maskCommand)
    static let undo = KeyStroke(kVK_ANSI_Z, .maskCommand)
    static let redo = KeyStroke(kVK_ANSI_Z, [.maskShift, .maskCommand])

    /// Lines one `Ctrl-d` or `Ctrl-u` moves. The viewport's height isn't read.
    static let halfPageLines = 15
    /// Lines one `Ctrl-f` or `Ctrl-b` moves.
    static let fullPageLines = 30

    // MARK: - Moves

    /// The keys for one motion.
    static func keys(for motion: Motion) -> [KeyStroke] {
        switch motion {
        case .charLeft: [left]
        case .charRight, .charRightForAppend: [right]
        case .lineUp: [up]
        case .lineDown: [down]
        // macOS has no "next word start": go past the end of the next word, then back to its start.
        case .wordForward:
            [
                KeyStroke(kVK_RightArrow, .maskAlternate),
                KeyStroke(kVK_RightArrow, .maskAlternate),
                KeyStroke(kVK_LeftArrow, .maskAlternate),
            ]
        case .wordBackward: [KeyStroke(kVK_LeftArrow, .maskAlternate)]
        case .wordEndForward: [KeyStroke(kVK_RightArrow, .maskAlternate)]
        case .lineStart: [commandLeft]
        // Nor "first non-blank": line start, past the first word, back to its start.
        case .lineFirstNonBlank:
            [
                commandLeft,
                KeyStroke(kVK_RightArrow, .maskAlternate),
                KeyStroke(kVK_LeftArrow, .maskAlternate),
            ]
        case .lineEnd, .lineEndForAppend: [commandRight]
        case .documentStart: [KeyStroke(kVK_UpArrow, .maskCommand)]
        case .documentEnd: [KeyStroke(kVK_DownArrow, .maskCommand)]
        }
    }

    /// Whether the motion goes to a fixed place, so repeating it changes nothing.
    private static func goesToFixedPlace(_ motion: Motion) -> Bool {
        switch motion {
        case .lineStart, .lineFirstNonBlank, .lineEnd, .lineEndForAppend, .documentStart, .documentEnd:
            true
        case .charLeft, .charRight, .charRightForAppend, .lineUp, .lineDown, .wordForward,
            .wordBackward, .wordEndForward:
            false
        }
    }

    static func move(_ motion: Motion, count: Int) -> [ShortcutStep] {
        repeated(keys(for: motion), goesToFixedPlace(motion) ? 1 : count).map(ShortcutStep.plain)
    }

    /// Arrows rather than page keys, which move the view but not the cursor, so the next motion snaps
    /// the view back (`20260730_scroll-arrow-repetition.md`).
    static func scroll(_ extent: VimAction.ScrollExtent, forward: Bool, count: Int) -> [ShortcutStep] {
        let lines = extent == .halfPage ? halfPageLines : fullPageLines
        return repeated([forward ? down : up], lines * count).map(ShortcutStep.plain)
    }

    // MARK: - Edits

    /// Selects `range`, then cuts or copies it. `nil` if the range can't be selected this way.
    static func edit(_ op: VimAction.Operator, _ range: VimAction.TextRange) -> [ShortcutStep]? {
        guard let selection = selection(for: range, op) else { return nil }
        switch op {
        // Change cuts too: the clipboard is Vim's unnamed register.
        case .delete, .change: return selection + [.cut(cut)]
        // The arrow collapses the selection to its start, where Vim leaves the cursor.
        case .yank: return selection + [.copy(copy), .plain(left)]
        }
    }

    /// What `p` will paste as after this edit. A change keeps the line it empties, so what it cuts
    /// never ends in a newline.
    static func wise(of range: VimAction.TextRange, _ op: VimAction.Operator) -> PasteWise {
        switch range {
        case .line, .linewiseMotion: op == .change ? .charwise : .linewise
        case .motion, .textObject, .selection, .selectedLines: .charwise
        }
    }

    private static func selection(
        for range: VimAction.TextRange, _ op: VimAction.Operator
    ) -> [ShortcutStep]? {
        switch range {
        case .motion(let motion, let count):
            // `cw` changes to the end of the word, like `ce`.
            let motion = op == .change && motion == .wordForward ? .wordEndForward : motion
            // `d3$` also takes the two lines below, which this sequence wouldn't.
            guard motion != .lineEnd || count == 1 else { return nil }
            return select(motion, goesToFixedPlace(motion) ? 1 : count)

        case .line(let count):
            return move(.lineStart, count: 1) + selectLines(count, op)

        case .linewiseMotion(.lineDown, let count):
            return move(.lineStart, count: 1) + selectLines(count + 1, op)

        case .linewiseMotion(.lineUp, let count):
            // Up to the top line of the range, then down over all of it.
            return move(.lineStart, count: 1) + move(.lineUp, count: count)
                + move(.lineStart, count: 1) + selectLines(count + 1, op)

        case .linewiseMotion(.documentEnd, _):
            return move(.lineStart, count: 1) + select(.documentEnd, 1)

        case .linewiseMotion(.documentStart, _):
            if op == .change {
                return move(.lineEnd, count: 1) + select(.documentStart, 1)
            }
            // From the start of the next line, so this line's newline goes too.
            return move(.lineStart, count: 1) + move(.lineDown, count: 1) + move(.lineStart, count: 1)
                + select(.documentStart, 1)

        case .textObject(.word(.inner)):
            // Past the end of the word, back to its start, then select to its end.
            return move(.wordEndForward, count: 1) + move(.wordBackward, count: 1)
                + select(.wordEndForward, 1)

        // No other motion makes a whole-line range. `aw`, quotes and brackets need the text, and there
        // is no Visual selection to act on.
        case .linewiseMotion, .textObject, .selection, .selectedLines:
            return nil
        }
    }

    /// `count` lines from the start of the current one. Delete and yank take the newlines with them;
    /// change stops at the end of the last line, so a line is left to type in.
    private static func selectLines(_ count: Int, _ op: VimAction.Operator) -> [ShortcutStep] {
        op == .change
            ? select(.lineDown, count - 1) + select(.lineEnd, 1)
            : select(.lineDown, count)
    }

    /// A motion with Shift held: it extends the selection instead of moving.
    private static func select(_ motion: Motion, _ count: Int) -> [ShortcutStep] {
        repeated(keys(for: motion), count).map {
            .select(KeyStroke(Int($0.keyCode), $0.flags.union(.maskShift)))
        }
    }

    // MARK: - Other commands

    /// `O` breaks the line at its start and then goes up. Going up first would do nothing on the first line,
    /// so `O` would act like `o` there.
    static func openLine(above: Bool) -> [ShortcutStep] {
        move(above ? .lineStart : .lineEnd, count: 1)
            + [.plain(newLine)] + (above ? [.plain(up)] : [])
    }

    /// Moves the cursor to where the first paste goes. The `Cmd-V`s are `count` more steps after it.
    static func pastePrefix(before: Bool, wise: PasteWise) -> [ShortcutStep] {
        switch (wise, before) {
        case (.charwise, true): []
        // Vim pastes after the character the cursor is on.
        case (.charwise, false): move(.charRight, count: 1)
        case (.linewise, true): move(.lineStart, count: 1)
        // The start of the next line. The final line start matters on the last line, where the right
        // arrow has nowhere to go: without it, the pasted lines would be appended to that line.
        case (.linewise, false):
            move(.lineEnd, count: 1) + move(.charRight, count: 1) + move(.lineStart, count: 1)
        }
    }

    private static func repeated(_ keys: [KeyStroke], _ count: Int) -> [KeyStroke] {
        Array(repeating: keys, count: max(count, 0)).flatMap { $0 }
    }
}
