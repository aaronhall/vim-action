//
//  ShortcutExecutor.swift
//  VimAction
//

import AppKit
import Carbon.HIToolbox
import CoreGraphics
import os
import VimEngine

/// Carries out actions by sending the app's own keyboard shortcuts, for any field, whatever can be read
/// from it. It never reads the app's text; `ShortcutPlan` has the sequences and where they fall short.
///
/// Where the focus isn't known to be an input box, it only moves and scrolls: an editing shortcut sent to
/// a file list can delete or undo something that isn't text. The moves that would take a browser back or
/// forward (`0 ^ $ I A`) are `unsupported` there too, as are Visual mode, `aw` and the quote and bracket
/// objects everywhere.
///
/// Keys go wherever the focus is, so it stops as soon as another app is frontmost. A panel that takes
/// the keys without becoming the frontmost app, such as Spotlight, isn't noticed.
nonisolated final class ShortcutExecutor: ActionPerforming {
    /// What is read from the clipboard, to decide how `p` pastes.
    struct PasteboardReader: Sendable {
        var text: @Sendable () -> String?
        var changeCount: @Sendable () -> Int

        static let general = PasteboardReader(
            text: { NSPasteboard.general.string(forType: .string) },
            changeCount: { NSPasteboard.general.changeCount })
    }

    /// Some apps drop keys that arrive in a burst, so a cut could run before the selection it is meant
    /// for has landed. This gap between the keys of an edit is enough in the apps tried
    /// (`20260831_stroke-pacing-scope.md`).
    static let keyGap: Duration = .milliseconds(5)
    /// Long runs of moves, scrolls, undos and pastes go out in bursts of this many keys with a short gap
    /// between bursts. `CGEvent.post` returns at once, so without the gaps everything would be sent before
    /// anyone could stop it.
    static let burstLength = 8
    static let burstGap: Duration = .milliseconds(2)

    private let poster: ActionExecutor
    private let pasteboard: PasteboardReader
    private let commandKeyCodes: @Sendable () -> [Character: CGKeyCode]
    private let makeEvent: @Sendable (CGKeyCode, Bool) -> CGEvent?
    private let pause: @Sendable (Duration) -> Void
    private let frontmostProcessID: @Sendable () -> pid_t?

    /// What the last cut or copy we sent put on the clipboard: its change count from just before, and how
    /// the text pastes. Some apps copy a whole line or block without a trailing newline, so guessing from
    /// the text alone would paste it into the middle of a line (`20260806_paste-wise-resolution.md`).
    private let lastEdit = OSAllocatedUnfairLock<(changeCount: Int, wise: PasteWise)?>(initialState: nil)

    /// The parameters are for tests. `commandKeyCodes` says which keys type `z`, `x`, `c` and `v` in the
    /// current keyboard layout, `pause` blocks for a gap between keys, and `frontmostProcessID` is the app
    /// that keys would reach now.
    init(
        poster: ActionExecutor = ActionExecutor(),
        pasteboard: PasteboardReader = .general,
        commandKeyCodes: @escaping @Sendable () -> [Character: CGKeyCode] = { KeyTranslator.commandKeyCodes },
        makeEvent: @escaping @Sendable (CGKeyCode, Bool) -> CGEvent? = {
            CGEvent(keyboardEventSource: nil, virtualKey: $0, keyDown: $1)
        },
        pause: @escaping @Sendable (Duration) -> Void = { Thread.sleep(forTimeInterval: $0 / .seconds(1)) },
        frontmostProcessID: @escaping @Sendable () -> pid_t? = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
    ) {
        self.poster = poster
        self.pasteboard = pasteboard
        self.commandKeyCodes = commandKeyCodes
        self.makeEvent = makeEvent
        self.pause = pause
        self.frontmostProcessID = frontmostProcessID
    }

    @concurrent
    func perform(_ action: VimAction, on target: FocusTarget) async -> ActionOutcome {
        let isInputBox = target.inputBox == .yes
        let app = target.processID
        switch action {
        case .move(let motion, let count):
            let steps = ShortcutPlan.move(motion, count: count)
            guard isInputBox || !steps.contains(where: { ShortcutPlan.browserHistoryKeys.contains($0.key) })
            else { break }
            return send(steps, to: app)

        case .scroll(let extent, let forward, let count):
            return send(ShortcutPlan.scroll(extent, forward: forward, count: count), to: app)

        case .edit(let op, let range):
            guard isInputBox, let steps = ShortcutPlan.edit(op, range) else { break }
            return send(steps, to: app, spacedKeys: steps.count, wise: ShortcutPlan.wise(of: range, op))

        case .openLine(let above):
            // In a single-line field, even Shift-Return may submit.
            guard isInputBox, !target.isSingleLine else { break }
            let steps = ShortcutPlan.openLine(above: above)
            return send(steps, to: app, spacedKeys: steps.count)

        case .paste(let before, let count):
            guard isInputBox else { break }
            guard let wise = pasteWise() else { return .nothingToDo }
            let prefix = ShortcutPlan.pastePrefix(before: before, wise: wise)
            let pastes = Array(repeating: ShortcutStep.plain(ShortcutPlan.paste), count: count)
            // The first paste must not overtake the moves before it. Further pastes only repeat it.
            return send(prefix + pastes, to: app, spacedKeys: prefix.count + 1)

        case .undo(let count):
            guard isInputBox else { break }
            return send(Array(repeating: .plain(ShortcutPlan.undo), count: count), to: app)

        case .redo(let count):
            guard isInputBox else { break }
            return send(Array(repeating: .plain(ShortcutPlan.redo), count: count), to: app)

        case .beginSelection, .switchSelectionWise, .extendSelection, .clearSelection:
            break
        }
        return unsupported(action)
    }

    private func unsupported(_ action: VimAction) -> ActionOutcome {
        Logger.eventTap.debug("no shortcut for \(String(describing: action), privacy: .public) here")
        return .unsupported
    }

    private func pasteWise() -> PasteWise? {
        guard let guess = PasteWise(clipboardText: pasteboard.text()) else { return nil }
        // One change since our cut or copy means the clipboard holds what it took. None means the app
        // hasn't written it (yet), and more means somebody else has written since.
        guard let edit = lastEdit.withLock({ $0 }), pasteboard.changeCount() - edit.changeCount == 1
        else { return guess }
        return edit.wise
    }

    /// Sends the steps in order. The first `spacedKeys` of them are each `keyGap` apart; the rest go out
    /// in bursts. `wise` is how the text a cut or copy takes will paste.
    ///
    /// Stops when the task is cancelled, collapsing a selection it has made so the next key can't replace it.
    /// Also stops when `app` (`nil` if unknown) is no longer frontmost, and then sends nothing at all: a
    /// collapse would reach the other app, not the selection.
    private func send(
        _ steps: [ShortcutStep], to app: pid_t?, spacedKeys: Int = 0, wise: PasteWise? = nil
    ) -> ActionOutcome {
        // Every event is created before the first is sent, so a failure can't leave half an edit behind.
        let layout = commandKeyCodes()
        var keys: [[CGEvent]] = []
        keys.reserveCapacity(steps.count)
        for step in steps {
            guard let code = keyCode(for: step.key, in: layout) else {
                Logger.eventTap.error("the keyboard layout has no key for this shortcut")
                return .unsupported
            }
            guard let events = events(code, step.key.flags) else {
                return .failed("couldn't create a key event")
            }
            keys.append(events)
        }
        guard let collapse = events(ShortcutPlan.left.keyCode, ShortcutPlan.left.flags) else {
            return .failed("couldn't create a key event")
        }

        var hasSelection = false
        for (index, step) in steps.enumerated() {
            if index > 0 {
                if index < spacedKeys {
                    pause(Self.keyGap)
                } else if index.isMultiple(of: Self.burstLength) {
                    pause(Self.burstGap)
                }
            }
            if let app, frontmostProcessID() != app {
                return .failed("another app got the focus")
            }
            if Task.isCancelled {
                if hasSelection {
                    pause(Self.keyGap)
                    poster.post(collapse)
                }
                return .failed("stopped")
            }
            let changeCount = step.effect == .cut || step.effect == .copy ? pasteboard.changeCount() : nil
            poster.post(keys[index])
            if let changeCount, let wise {
                lastEdit.withLock { $0 = (changeCount, wise) }
            }
            switch step.effect {
            case .select: hasSelection = true
            case .copy: break
            case .plain, .cut: hasSelection = false
            }
        }
        return .done
    }

    /// The key to press for `stroke` in this layout. macOS matches `Cmd-` shortcuts by the letter the key
    /// types, not by its position: on a French keyboard, the QWERTY position of `Z` would close the window
    /// (`20260806_non-qwerty-command-key-handling.md`).
    private func keyCode(for stroke: KeyStroke, in layout: [Character: CGKeyCode]) -> CGKeyCode? {
        let letter: Character? =
            switch Int(stroke.keyCode) {
            case kVK_ANSI_Z: "z"
            case kVK_ANSI_X: "x"
            case kVK_ANSI_C: "c"
            case kVK_ANSI_V: "v"
            default: nil
            }
        guard let letter else { return stroke.keyCode }
        return layout[letter]
    }

    /// The key-down and key-up for one press.
    private func events(_ keyCode: CGKeyCode, _ flags: CGEventFlags) -> [CGEvent]? {
        guard let down = makeEvent(keyCode, true), let up = makeEvent(keyCode, false) else { return nil }
        // Always assigned: with no event source, the flags would otherwise be whatever modifiers the user
        // is holding.
        down.flags = flags
        up.flags = flags
        return [down, up]
    }
}
