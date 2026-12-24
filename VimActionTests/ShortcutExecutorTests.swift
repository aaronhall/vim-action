//
//  ShortcutExecutorTests.swift
//  VimActionTests
//

import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
import os
import VimEngine
@testable import VimAction

// MARK: - Notation

private let left = KeyStroke(kVK_LeftArrow)
private let right = KeyStroke(kVK_RightArrow)
private let up = KeyStroke(kVK_UpArrow)
private let down = KeyStroke(kVK_DownArrow)
private let optLeft = KeyStroke(kVK_LeftArrow, .maskAlternate)
private let optRight = KeyStroke(kVK_RightArrow, .maskAlternate)
private let cmdLeft = KeyStroke(kVK_LeftArrow, .maskCommand)
private let cmdRight = KeyStroke(kVK_RightArrow, .maskCommand)
private let cmdUp = KeyStroke(kVK_UpArrow, .maskCommand)
private let cmdDown = KeyStroke(kVK_DownArrow, .maskCommand)
private let newLine = KeyStroke(kVK_Return, .maskShift)
private let cut = KeyStroke(kVK_ANSI_X, .maskCommand)
private let copy = KeyStroke(kVK_ANSI_C, .maskCommand)
private let paste = KeyStroke(kVK_ANSI_V, .maskCommand)
private let undo = KeyStroke(kVK_ANSI_Z, .maskCommand)
private let redo = KeyStroke(kVK_ANSI_Z, [.maskShift, .maskCommand])

/// The same key with Shift held, which extends the selection.
private func shift(_ stroke: KeyStroke) -> KeyStroke {
    KeyStroke(Int(stroke.keyCode), stroke.flags.union(.maskShift))
}

private func times(_ count: Int, _ strokes: KeyStroke...) -> [KeyStroke] {
    Array(repeating: strokes, count: count).flatMap { $0 }
}

/// The action the engine makes of `keys` typed in Normal mode. `⌃` applies Control to the next character.
private func action(_ keys: String) -> VimAction {
    var engine = VimEngine(mode: .normal)
    var control = false
    var output = EngineOutput.swallow
    for character in keys {
        if character == "⌃" {
            control = true
            continue
        }
        output = engine.handle(.char(character, control ? [.control] : []))
        control = false
    }
    guard case .perform(let action) = output else {
        preconditionFailure("\(keys) doesn't make an action")
    }
    return action
}

// MARK: - Sequences

struct SequenceFixture: Sendable, CustomTestStringConvertible {
    let keys: String
    let expected: [KeyStroke]
    /// What the clipboard holds, for `p` and `P`.
    let clipboard: String?

    init(_ keys: String, _ expected: [KeyStroke], clipboard: String? = nil) {
        self.keys = keys
        self.expected = expected
        self.clipboard = clipboard
    }

    var testDescription: String {
        clipboard.map { "\(keys) with \($0.debugDescription) copied" } ?? keys
    }
}

/// Moves and scrolls: the commands that also work outside an input box.
private let movementFixtures: [SequenceFixture] = [
    .init("h", [left]),
    .init("l", [right]),
    .init("j", [down]),
    .init("k", [up]),
    .init("w", [optRight, optRight, optLeft]),
    .init("b", [optLeft]),
    .init("e", [optRight]),
    .init("0", [cmdLeft]),
    .init("^", [cmdLeft, optRight, optLeft]),
    .init("$", [cmdRight]),
    .init("gg", [cmdUp]),
    .init("G", [cmdDown]),
    .init("a", [right]),
    .init("A", [cmdRight]),
    .init("I", [cmdLeft, optRight, optLeft]),
    .init("3j", times(3, down)),
    .init("2w", times(2, optRight, optRight, optLeft)),
    // Repeating a motion to a fixed place changes nothing, so it is sent once.
    .init("3$", [cmdRight]),
    .init("3G", [cmdDown]),
    .init("⌃d", times(15, down)),
    .init("⌃u", times(15, up)),
    .init("⌃f", times(30, down)),
    .init("⌃b", times(30, up)),
    .init("2⌃d", times(30, down)),
]

/// Everything that changes text or the clipboard: these need an input box.
private let editingFixtures: [SequenceFixture] = [
    .init("dw", [shift(optRight), shift(optRight), shift(optLeft), cut]),
    .init("d2w", times(2, shift(optRight), shift(optRight), shift(optLeft)) + [cut]),
    .init("db", [shift(optLeft), cut]),
    .init("de", [shift(optRight), cut]),
    .init("dh", [shift(left), cut]),
    .init("dl", [shift(right), cut]),
    .init("d0", [shift(cmdLeft), cut]),
    .init("d^", [shift(cmdLeft), shift(optRight), shift(optLeft), cut]),
    .init("d$", [shift(cmdRight), cut]),
    .init("D", [shift(cmdRight), cut]),
    .init("x", [shift(right), cut]),
    .init("3x", times(3, shift(right)) + [cut]),
    .init("dd", [cmdLeft, shift(down), cut]),
    .init("3dd", [cmdLeft] + times(3, shift(down)) + [cut]),
    .init("dj", [cmdLeft, shift(down), shift(down), cut]),
    .init("dk", [cmdLeft, up, cmdLeft, shift(down), shift(down), cut]),
    .init("d2k", [cmdLeft, up, up, cmdLeft] + times(3, shift(down)) + [cut]),
    .init("dG", [cmdLeft, shift(cmdDown), cut]),
    .init("dgg", [cmdLeft, down, cmdLeft, shift(cmdUp), cut]),
    .init("diw", [optRight, optLeft, shift(optRight), cut]),

    // `cw` stops at the end of the word, like `ce`.
    .init("cw", [shift(optRight), cut]),
    .init("c2w", [shift(optRight), shift(optRight), cut]),
    .init("ce", [shift(optRight), cut]),
    .init("cb", [shift(optLeft), cut]),
    .init("ch", [shift(left), cut]),
    .init("cl", [shift(right), cut]),
    .init("s", [shift(right), cut]),
    .init("3s", times(3, shift(right)) + [cut]),
    .init("c0", [shift(cmdLeft), cut]),
    .init("c^", [shift(cmdLeft), shift(optRight), shift(optLeft), cut]),
    .init("c$", [shift(cmdRight), cut]),
    .init("C", [shift(cmdRight), cut]),
    // A change of whole lines stops at the end of the last one, leaving a line to type in.
    .init("cc", [cmdLeft, shift(cmdRight), cut]),
    .init("S", [cmdLeft, shift(cmdRight), cut]),
    .init("3cc", [cmdLeft, shift(down), shift(down), shift(cmdRight), cut]),
    .init("cj", [cmdLeft, shift(down), shift(cmdRight), cut]),
    .init("ck", [cmdLeft, up, cmdLeft, shift(down), shift(cmdRight), cut]),
    .init("cG", [cmdLeft, shift(cmdDown), cut]),
    .init("cgg", [cmdRight, shift(cmdUp), cut]),
    .init("ciw", [optRight, optLeft, shift(optRight), cut]),

    .init("yw", [shift(optRight), shift(optRight), shift(optLeft), copy, left]),
    .init("yb", [shift(optLeft), copy, left]),
    .init("ye", [shift(optRight), copy, left]),
    .init("yh", [shift(left), copy, left]),
    .init("yl", [shift(right), copy, left]),
    .init("y0", [shift(cmdLeft), copy, left]),
    .init("y^", [shift(cmdLeft), shift(optRight), shift(optLeft), copy, left]),
    .init("y$", [shift(cmdRight), copy, left]),
    .init("Y", [shift(cmdRight), copy, left]),
    .init("yy", [cmdLeft, shift(down), copy, left]),
    .init("2yy", [cmdLeft, shift(down), shift(down), copy, left]),
    .init("yj", [cmdLeft, shift(down), shift(down), copy, left]),
    .init("yk", [cmdLeft, up, cmdLeft, shift(down), shift(down), copy, left]),
    .init("yG", [cmdLeft, shift(cmdDown), copy, left]),
    .init("ygg", [cmdLeft, down, cmdLeft, shift(cmdUp), copy, left]),
    .init("yiw", [optRight, optLeft, shift(optRight), copy, left]),

    .init("u", [undo]),
    .init("3u", [undo, undo, undo]),
    .init("⌃r", [redo]),
    .init("2⌃r", [redo, redo]),
    .init("o", [cmdRight, newLine]),
    .init("O", [cmdLeft, newLine, up]),

    .init("p", [right, paste], clipboard: "word"),
    .init("P", [paste], clipboard: "word"),
    .init("3p", [right, paste, paste, paste], clipboard: "word"),
    .init("p", [cmdRight, right, cmdLeft, paste], clipboard: "line\n"),
    .init("P", [cmdLeft, paste], clipboard: "line\n"),
    .init("2P", [cmdLeft, paste, paste], clipboard: "line\n"),
]

/// The moves that send `Cmd-←` or `Cmd-→`, which a browser takes as back and forward.
private let historyKeys = ["0", "^", "$", "3$", "I", "A"]

private let inputBox = FocusTarget(inputBox: .yes)

// MARK: - Test doubles

/// Stands in for the system: records what is sent and waited for, and holds the clipboard and layout.
private final class Harness: Sendable {
    enum Entry: Equatable, Sendable {
        case key(KeyStroke)
        case pause(Duration)
    }

    private struct State {
        var log: [Entry] = []
        var events: [(keyDown: Bool, stroke: KeyStroke, marked: Bool)] = []
        var clipboard: String?
        var changeCount = 0
        var layout: [Character: CGKeyCode] = ["z": 6, "x": 7, "c": 8, "v": 9]
        var cancelAfter: Int?
        var uncreatable: CGKeyCode?
        var frontmost: pid_t? = Harness.app
        var switchAfter: Int?
    }

    /// The app the actions are meant for.
    static let app: pid_t = 100

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    var log: [Entry] { state.withLockUnchecked { $0.log } }
    var events: [(keyDown: Bool, stroke: KeyStroke, marked: Bool)] { state.withLockUnchecked { $0.events } }
    /// The keys pressed, in order.
    var keys: [KeyStroke] { events.filter(\.keyDown).map(\.stroke) }

    var layout: [Character: CGKeyCode] {
        get { state.withLockUnchecked { $0.layout } }
        set { state.withLockUnchecked { $0.layout = newValue } }
    }

    /// Cancels the running task once this many keys have been pressed.
    func cancel(afterKeys count: Int) {
        state.withLockUnchecked { $0.cancelAfter = count }
    }

    /// Brings another app to the front once this many keys have been pressed.
    func switchApp(afterKeys count: Int) {
        state.withLockUnchecked {
            if count == 0 { $0.frontmost = Self.app + 1 } else { $0.switchAfter = count }
        }
    }

    /// Makes creating an event for this key fail.
    func failToCreate(_ keyCode: CGKeyCode) {
        state.withLockUnchecked { $0.uncreatable = keyCode }
    }

    /// Something writes to the clipboard: the app carrying out our cut or copy, or the user.
    func write(_ text: String?) {
        state.withLockUnchecked {
            $0.clipboard = text
            $0.changeCount += 1
        }
    }

    func forget() {
        state.withLockUnchecked {
            $0.log = []
            $0.events = []
            $0.cancelAfter = nil
        }
    }

    func executor() -> ShortcutExecutor {
        ShortcutExecutor(
            poster: ActionExecutor(postEvent: { [self] event in record(event) }),
            pasteboard: .init(
                text: { [self] in state.withLockUnchecked { $0.clipboard } },
                changeCount: { [self] in state.withLockUnchecked { $0.changeCount } }),
            commandKeyCodes: { [self] in layout },
            makeEvent: { [self] keyCode, keyDown in
                guard keyCode != state.withLockUnchecked({ $0.uncreatable }) else { return nil }
                return CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown)
            },
            pause: { [self] duration in state.withLockUnchecked { $0.log.append(.pause(duration)) } },
            frontmostProcessID: { [self] in state.withLockUnchecked { $0.frontmost } })
    }

    private func record(_ event: CGEvent) {
        let stroke = KeyStroke(
            Int(event.getIntegerValueField(.keyboardEventKeycode)),
            event.flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]))
        let isDown = event.type == .keyDown
        let cancel = state.withLockUnchecked { state in
            state.events.append((isDown, stroke, SyntheticEventMarker.isMarked(event)))
            if isDown { state.log.append(.key(stroke)) }
            if !isDown && state.events.count == state.switchAfter.map({ $0 * 2 }) {
                state.frontmost = Self.app + 1
            }
            // On the key-up, so the press that reaches the count is complete.
            return !isDown && state.events.count == state.cancelAfter.map { $0 * 2 }
        }
        // Posting is synchronous, so the current task is the one the executor runs in.
        if cancel { withUnsafeCurrentTask { $0?.cancel() } }
    }
}

/// Runs the action in a task of its own, which the harness may cancel.
private func run(
    _ action: VimAction, on target: FocusTarget = inputBox, with executor: ShortcutExecutor
) async -> ActionOutcome {
    await Task { await executor.perform(action, on: target) }.value
}

// MARK: - Tests

struct ShortcutExecutorSequenceTests {
    @Test("Each command sends its keys", arguments: movementFixtures + editingFixtures)
    func sendsItsKeys(_ fixture: SequenceFixture) async {
        let harness = Harness()
        harness.write(fixture.clipboard)

        let outcome = await run(action(fixture.keys), with: harness.executor())

        #expect(outcome == .done)
        #expect(harness.keys == fixture.expected)
    }

    @Test("Every key is pressed and released, marked as ours", arguments: movementFixtures + editingFixtures)
    func marksEveryEvent(_ fixture: SequenceFixture) async {
        let harness = Harness()
        harness.write(fixture.clipboard)

        _ = await run(action(fixture.keys), with: harness.executor())

        let events = harness.events
        #expect(events.allSatisfy { $0.marked })
        #expect(events.map(\.keyDown) == fixture.expected.flatMap { _ in [true, false] })
        #expect(events.map(\.stroke) == fixture.expected.flatMap { [$0, $0] })
    }

    @Test(
        "Other moves and scrolls work outside an input box",
        arguments: movementFixtures.filter { !historyKeys.contains($0.keys) },
        [FocusTarget.InputBox.no, .unknown])
    func movesOutsideInputBox(_ fixture: SequenceFixture, _ inputBox: FocusTarget.InputBox) async {
        let harness = Harness()

        let outcome = await run(
            action(fixture.keys), on: FocusTarget(inputBox: inputBox), with: harness.executor())

        #expect(outcome == .done)
        #expect(harness.keys == fixture.expected)
    }
}

struct ShortcutExecutorUnsupportedTests {
    private func expectNothingSent(
        _ action: VimAction, on target: FocusTarget = inputBox, harness: Harness = Harness()
    ) async {
        let outcome = await run(action, on: target, with: harness.executor())

        #expect(outcome == .unsupported)
        #expect(harness.log.isEmpty)
    }

    @Test(
        "Objects that need the text are unsupported",
        arguments: [
            "daw", "caw", "yaw", "di\"", "da\"", "ci'", "ya`", "di(", "da)", "ci[", "da{", "yiB", "ci<",
        ])
    func textObjects(_ keys: String) async {
        await expectNothingSent(action(keys))
    }

    @Test(
        "Visual mode is unsupported",
        arguments: [
            VimAction.beginSelection(linewise: false), .beginSelection(linewise: true),
            .switchSelectionWise(linewise: true), .extendSelection(.wordForward, count: 2), .clearSelection,
            .edit(.delete, .selection), .edit(.change, .selection), .edit(.yank, .selection),
            .edit(.change, .selectedLines),
        ])
    func visualMode(_ action: VimAction) async {
        await expectNothingSent(action)
    }

    // `d3$` reaches two lines further down than the keys for `d$` would.
    @Test("A counted delete, change or yank to the line end is unsupported", arguments: ["d3$", "c2$", "y2$"])
    func countedLineEnd(_ keys: String) async {
        await expectNothingSent(action(keys))
    }

    @Test(
        "Outside an input box, no editing shortcut is sent",
        arguments: editingFixtures, [FocusTarget.InputBox.no, .unknown])
    func outsideInputBox(_ fixture: SequenceFixture, _ inputBox: FocusTarget.InputBox) async {
        let harness = Harness()
        harness.write(fixture.clipboard)

        await expectNothingSent(action(fixture.keys), on: FocusTarget(inputBox: inputBox), harness: harness)
    }

    @Test(
        "Outside an input box, no move takes a browser back or forward",
        arguments: historyKeys, [FocusTarget.InputBox.no, .unknown])
    func browserHistory(_ keys: String, _ inputBox: FocusTarget.InputBox) async {
        await expectNothingSent(action(keys), on: FocusTarget(inputBox: inputBox))
    }

    @Test("A new line is not opened in a single-line field", arguments: ["o", "O"])
    func singleLineField(_ keys: String) async {
        await expectNothingSent(action(keys), on: FocusTarget(inputBox: .yes, isSingleLine: true))
    }

    @Test(
        "A layout with no key for the shortcut's letter sends nothing",
        arguments: [("x", "dd"), ("c", "yy"), ("v", "P"), ("z", "u"), ("z", "⌃r")] as [(Character, String)])
    func missingLetter(_ letter: Character, _ keys: String) async {
        let harness = Harness()
        harness.write("word")
        harness.layout[letter] = nil

        await expectNothingSent(action(keys), harness: harness)
    }
}

struct ShortcutExecutorBehaviorTests {
    private let gap = Harness.Entry.pause(ShortcutExecutor.keyGap)
    private let burstPause = Harness.Entry.pause(ShortcutExecutor.burstGap)

    @Test("The keys of a cut or copy are 5 ms apart", arguments: ["dd", "yy", "3x", "diw", "o", "O"])
    func gapsBetweenEditKeys(_ keys: String) async {
        let harness = Harness()

        _ = await run(action(keys), with: harness.executor())

        #expect(ShortcutExecutor.keyGap == .milliseconds(5))
        let expected = harness.keys.enumerated().flatMap { index, stroke in
            index == 0 ? [.key(stroke)] : [gap, .key(stroke)]
        }
        #expect(harness.log == expected)
    }

    @Test("A long counted edit keeps the gap all the way")
    func gapsInLongEdit() async {
        let harness = Harness()

        _ = await run(action("20x"), with: harness.executor())

        #expect(harness.log.filter { $0 == gap }.count == 20)
    }

    @Test("The first paste waits for the moves before it, and further pastes don't")
    func gapsBeforePaste() async {
        let harness = Harness()
        harness.write("line\n")

        _ = await run(action("3p"), with: harness.executor())

        #expect(
            harness.log == [
                .key(cmdRight), gap, .key(right), gap, .key(cmdLeft), gap, .key(paste), .key(paste),
                .key(paste),
            ])
    }

    @Test(
        "A long run of moves, scrolls, undos or redos goes out in bursts of 8 keys, 2 ms apart",
        arguments: [("20j", down), ("⌃d", down), ("20u", undo), ("20⌃r", redo)] as [(String, KeyStroke)])
    func longRunsPause(_ keys: String, _ stroke: KeyStroke) async {
        let harness = Harness()

        _ = await run(action(keys), with: harness.executor())

        #expect(ShortcutExecutor.burstGap == .milliseconds(2))
        let count = harness.keys.count
        #expect(count > 8)
        let expected = (0..<count).flatMap { index -> [Harness.Entry] in
            index > 0 && index % 8 == 0 ? [burstPause, .key(stroke)] : [.key(stroke)]
        }
        #expect(harness.log == expected)
    }

    @Test("Repeated pastes go out in bursts too")
    func repeatedPastesPause() async {
        let harness = Harness()
        harness.write("word")

        _ = await run(action("20p"), with: harness.executor())

        // The arrow and the first paste, then the rest, paused after every 8th key.
        let pastes = { (count: Int) in Array(repeating: Harness.Entry.key(paste), count: count) }
        #expect(
            harness.log == [.key(right), gap] + pastes(7) + [burstPause] + pastes(8) + [burstPause] + pastes(5))
    }

    /// On a French keyboard the QWERTY position of Z types `w`, so `u` would close the window.
    @Test(
        "Command shortcuts use the key that types the letter in the current layout",
        arguments: [
            ("dd", "x"), ("yy", "c"), ("P", "v"), ("u", "z"), ("⌃r", "z"),
        ] as [(String, Character)])
    func nonQwertyLayout(_ keys: String, _ letter: Character) async {
        // Dvorak's positions.
        let dvorak: [Character: CGKeyCode] = ["z": 44, "x": 11, "c": 34, "v": 47]
        let harness = Harness()
        harness.write("word")
        harness.layout = dvorak

        _ = await run(action(keys), with: harness.executor())

        let commands = harness.keys.filter { dvorak.values.contains($0.keyCode) }
        #expect(commands.map(\.keyCode) == [dvorak[letter]])
        #expect(commands.allSatisfy { $0.flags.contains(.maskCommand) })
    }

    // MARK: Paste

    /// Some apps copy a whole line or block without a trailing newline.
    @Test(
        "Deleted and yanked lines paste as lines, even without a trailing newline",
        arguments: ["dd", "yy", "dj", "ygg", "dG"])
    func ownLinesPasteAsLines(_ keys: String) async {
        let harness = Harness()
        let executor = harness.executor()

        _ = await run(action(keys), with: executor)
        harness.write("a block")
        harness.forget()
        _ = await run(action("P"), with: executor)

        #expect(harness.keys == [cmdLeft, paste])
    }

    /// A change leaves its line in place, and a charwise cut may end in a newline.
    @Test(
        "Deleted characters and changed lines paste within the line",
        arguments: ["x", "dw", "cc", "cj", "yiw", "y$"])
    func ownCharactersPasteInLine(_ keys: String) async {
        let harness = Harness()
        let executor = harness.executor()

        _ = await run(action(keys), with: executor)
        harness.write("text\n")
        harness.forget()
        _ = await run(action("P"), with: executor)

        #expect(harness.keys == [paste])
    }

    /// No change since our cut: the app hasn't written it. Two or more: somebody else has written since.
    @Test("The clipboard's text decides unless it changed exactly once since our cut", arguments: [0, 2])
    func otherWritesAreGuessed(_ writes: Int) async {
        let harness = Harness()
        let executor = harness.executor()
        harness.write("word")

        _ = await run(action("dd"), with: executor)
        for _ in 0..<writes { harness.write("word") }
        harness.forget()
        _ = await run(action("P"), with: executor)

        #expect(harness.keys == [paste])
    }

    @Test("With no text on the clipboard there is nothing to paste", arguments: [nil, ""] as [String?])
    func emptyClipboard(_ text: String?) async {
        let harness = Harness()
        harness.write(text)

        let outcome = await run(action("p"), with: harness.executor())

        #expect(outcome == .nothingToDo)
        #expect(harness.log.isEmpty)
    }

    // MARK: Stopping

    @Test("Stopping a long counted move sends nothing more and selects nothing")
    func stopsCountedMove() async {
        let harness = Harness()
        harness.cancel(afterKeys: 10)

        let outcome = await run(action("1000j"), with: harness.executor())

        #expect(outcome == .failed("stopped"))
        #expect(harness.keys == times(10, down))
    }

    @Test("Stopping a counted edit while it selects collapses the selection and cuts nothing")
    func stopsCountedEdit() async {
        let harness = Harness()
        harness.cancel(afterKeys: 10)

        let outcome = await run(action("500x"), with: harness.executor())

        #expect(outcome == .failed("stopped"))
        #expect(harness.keys == times(10, shift(right)) + [left])
        // The collapse needs its gap too, or the app may drop it.
        #expect(harness.log.suffix(3) == [gap, gap, .key(left)])
    }

    @Test("Stopping between the selection and the copy collapses the selection")
    func stopsBeforeCopy() async {
        let harness = Harness()
        harness.cancel(afterKeys: 2)

        let outcome = await run(action("yy"), with: harness.executor())

        #expect(outcome == .failed("stopped"))
        #expect(harness.keys == [cmdLeft, shift(down), left])
    }

    @Test("Stopping between the copy and its collapse still collapses the selection")
    func stopsAfterCopy() async {
        let harness = Harness()
        harness.cancel(afterKeys: 3)

        let outcome = await run(action("yy"), with: harness.executor())

        #expect(outcome == .failed("stopped"))
        #expect(harness.keys == [cmdLeft, shift(down), copy, left])
    }

    @Test("Stopping before anything is selected sends no collapse")
    func stopsBeforeSelecting() async {
        let harness = Harness()
        harness.cancel(afterKeys: 1)

        _ = await run(action("dd"), with: harness.executor())

        #expect(harness.keys == [cmdLeft])
    }

    @Test("A stopped edit leaves no memory of a cut")
    func stoppedEditIsForgotten() async {
        let harness = Harness()
        let executor = harness.executor()
        harness.cancel(afterKeys: 2)

        _ = await run(action("dd"), with: executor)
        harness.write("word")
        harness.forget()
        _ = await run(action("P"), with: executor)

        #expect(harness.keys == [paste])
    }

    // MARK: Another app

    private let target = FocusTarget(processID: Harness.app, inputBox: .yes)

    @Test("Keys are sent while the app they are meant for is frontmost")
    func sameApp() async {
        let harness = Harness()

        let outcome = await run(action("dd"), on: target, with: harness.executor())

        #expect(outcome == .done)
        #expect(harness.keys == [cmdLeft, shift(down), cut])
    }

    /// Nothing more means no collapse either: it would reach the other app.
    @Test(
        "Once another app is frontmost, nothing more is sent",
        arguments: [
            ("500x", 0, []),
            ("500x", 3, times(3, shift(right))),
            ("1000j", 10, times(10, down)),
            ("yy", 3, [cmdLeft, shift(down), copy]),
            ("20u", 2, [undo, undo]),
        ] as [(String, Int, [KeyStroke])])
    func appSwitch(_ keys: String, _ switchAfter: Int, _ sent: [KeyStroke]) async {
        let harness = Harness()
        harness.switchApp(afterKeys: switchAfter)

        let outcome = await run(action(keys), on: target, with: harness.executor())

        #expect(outcome == .failed("another app got the focus"))
        #expect(harness.keys == sent)
    }

    @Test("An event that can't be created fails before anything is sent", arguments: ["dd", "yy"])
    func eventCreationFails(_ keys: String) async {
        let harness = Harness()
        // The last key of the sequence: the cut, or the collapse after the copy.
        harness.failToCreate(keys == "dd" ? cut.keyCode : left.keyCode)

        let outcome = await run(action(keys), with: harness.executor())

        #expect(outcome == .failed("couldn't create a key event"))
        #expect(harness.log.isEmpty)
    }
}

/// The app's wiring: `AppState` gives the controller this executor, and commands typed into the
/// controller reach the app as shortcuts.
@MainActor
struct ShortcutExecutorWiringTests {
    @Test("The app uses the shortcut executor")
    func appUsesShortcutExecutor() {
        let executor = Mirror(reflecting: AppState().eventTap).children.first { $0.label == "executor" }

        #expect(executor?.value is ShortcutExecutor)
    }

    @Test(
        "A typed edit is sent, and a change enters Insert",
        .enabled("Typing c needs a QWERTY layout") {
            await isQwertyLayout()
        })
    func typedChangeEntersInsert() async throws {
        try await withTemporaryDefaults { defaults in
            let harness = Harness()
            let controller = EventTapController(
                defaults: defaults,
                frontmostAppGate: FrontmostAppGate(
                    notificationCenter: NotificationCenter(), frontmostBundleID: nil),
                executor: harness.executor())

            for key in [kVK_Escape, kVK_ANSI_C, kVK_ANSI_C] {
                _ = controller.handleKeyDown(try keyDown(key))
            }
            await controller.runningAction?.value

            #expect(harness.keys == [cmdLeft, shift(cmdRight), cut])
            #expect(controller.mode == .insert)
        }
    }
}
