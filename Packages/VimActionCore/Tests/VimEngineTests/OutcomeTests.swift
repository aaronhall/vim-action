import Testing

@testable import VimEngine

/// How the outcome of an action decides the mode, and what the engine does while it waits for one.

/// A command whose action decides the next mode: its keys, the action it hands out, and where `done` leads.
struct OutcomeCase: Sendable, CustomTestStringConvertible {
    let keys: String
    var startMode: Mode = .normal
    let action: VimAction
    let onDone: Mode
    /// Where every other outcome leads.
    let otherwise: Mode

    var testDescription: String { "\(startMode) \(keys)" }

    /// An engine that has just handed out this command's action and is waiting.
    func waitingEngine() -> VimEngine {
        var engine = VimEngine(mode: startMode)
        for key in keys.dropLast() {
            #expect(engine.handle(.char(key)) == .swallow, "\(key) in \(keys)")
        }
        #expect(engine.handle(.char(keys.last!)) == .perform(action), "\(keys)")
        return engine
    }
}

private let allOutcomes: [ActionOutcome] = [.done, .nothingToDo, .unsupported, .failed("test")]

private typealias Target = (keys: String, range: VimAction.TextRange)

private let motionTargets: [Target] = [
    ("w", .motion(.wordForward, count: 1)),
    ("b", .motion(.wordBackward, count: 1)),
    ("e", .motion(.wordEndForward, count: 1)),
    ("h", .motion(.charLeft, count: 1)),
    ("l", .motion(.charRight, count: 1)),
    ("0", .motion(.lineStart, count: 1)),
    ("^", .motion(.lineFirstNonBlank, count: 1)),
    ("$", .motion(.lineEnd, count: 1)),
    ("j", .linewiseMotion(.lineDown, count: 1)),
    ("k", .linewiseMotion(.lineUp, count: 1)),
    ("G", .linewiseMotion(.documentEnd, count: 1)),
    ("gg", .linewiseMotion(.documentStart, count: 1)),
    ("c", .line(count: 1)),
]

private func objectTargets(_ prefix: String, _ scope: VimAction.TextObject.Scope) -> [Target] {
    let objects: [(key: String, object: VimAction.TextObject)] = [
        ("w", .word(scope)),
        ("\"", .quote(.double, scope)),
        ("'", .quote(.single, scope)),
        ("`", .quote(.backtick, scope)),
        ("(", .pair(.paren, scope)),
        (")", .pair(.paren, scope)),
        ("b", .pair(.paren, scope)),
        ("[", .pair(.bracket, scope)),
        ("]", .pair(.bracket, scope)),
        ("{", .pair(.brace, scope)),
        ("}", .pair(.brace, scope)),
        ("B", .pair(.brace, scope)),
        ("<", .pair(.angle, scope)),
        (">", .pair(.angle, scope)),
    ]
    return objects.map { (prefix + $0.key, .textObject($0.object)) }
}

private func insertCase(
    _ keys: String, from startMode: Mode = .normal, _ action: VimAction
) -> OutcomeCase {
    OutcomeCase(
        keys: keys, startMode: startMode, action: action, onDone: .insert, otherwise: .normal)
}

private let changeCases: [OutcomeCase] =
    (motionTargets + objectTargets("i", .inner) + objectTargets("a", .around))
    .map { insertCase("c" + $0.keys, .edit(.change, $0.range)) }

private let otherInsertCases: [OutcomeCase] = [
    insertCase("a", .move(.charRightForAppend, count: 1)),
    insertCase("I", .move(.lineFirstNonBlankForInsert, count: 1)),
    insertCase("A", .move(.lineEndForAppend, count: 1)),
    insertCase("o", .openLine(above: false)),
    insertCase("O", .openLine(above: true)),
    insertCase("C", .edit(.change, .motion(.lineEnd, count: 1))),
    insertCase("s", .edit(.change, .motion(.charRight, count: 1))),
    insertCase("S", .edit(.change, .line(count: 1))),
    insertCase("c", from: .visualChar, .edit(.change, .selection)),
    insertCase("s", from: .visualChar, .edit(.change, .selection)),
    insertCase("S", from: .visualChar, .edit(.change, .selectedLines)),
    insertCase("c", from: .visualLine, .edit(.change, .selection)),
    insertCase("s", from: .visualLine, .edit(.change, .selection)),
    insertCase("S", from: .visualLine, .edit(.change, .selection)),
]

/// Every command that ends in Insert, except plain `i`, which needs no action.
private let insertCases = changeCases + otherInsertCases

/// Every motion in Visual, from both kinds. A motion that failed leaves the session as it was.
private let visualMotionCases: [OutcomeCase] = {
    let motions: [(keys: String, motion: Motion)] = [
        ("h", .charLeft),
        ("l", .charRight),
        ("j", .lineDown),
        ("k", .lineUp),
        ("w", .wordForward),
        ("b", .wordBackward),
        ("e", .wordEndForward),
        ("0", .lineStart),
        ("^", .lineFirstNonBlank),
        ("$", .lineEnd),
        ("G", .documentEnd),
        ("gg", .documentStart),
    ]
    return [Mode.visualChar, .visualLine].flatMap { mode in
        motions.map {
            OutcomeCase(
                keys: $0.keys, startMode: mode, action: .extendSelection($0.motion, count: 1),
                onDone: mode, otherwise: mode)
        }
    }
}()

/// Every command that enters Visual or switches its kind. A failed switch keeps the kind that is still on
/// screen.
private let visualCases: [OutcomeCase] = [
    OutcomeCase(
        keys: "v", action: .beginSelection(linewise: false), onDone: .visualChar,
        otherwise: .normal),
    OutcomeCase(
        keys: "V", action: .beginSelection(linewise: true), onDone: .visualLine,
        otherwise: .normal),
    OutcomeCase(
        keys: "V", startMode: .visualChar, action: .switchSelectionWise(linewise: true),
        onDone: .visualLine, otherwise: .visualChar),
    OutcomeCase(
        keys: "v", startMode: .visualLine, action: .switchSelectionWise(linewise: false),
        onDone: .visualChar, otherwise: .visualLine),
]

/// Commands that leave Visual for Normal, which they must do even if the action failed.
private func leaveVisualCase(_ keys: String, from startMode: Mode, _ action: VimAction) -> OutcomeCase {
    OutcomeCase(
        keys: keys, startMode: startMode, action: action, onDone: .normal, otherwise: .normal)
}

private let leaveVisualCases: [OutcomeCase] = [
    leaveVisualCase("y", from: .visualChar, .edit(.yank, .selection)),
    leaveVisualCase("d", from: .visualChar, .edit(.delete, .selection)),
    leaveVisualCase("x", from: .visualLine, .edit(.delete, .selection)),
    leaveVisualCase("v", from: .visualChar, .clearSelection),
    leaveVisualCase("V", from: .visualLine, .clearSelection),
]

@Test(
    "The mode changes only once the outcome is known, and as the outcome says",
    arguments: insertCases + visualCases + visualMotionCases + leaveVisualCases, allOutcomes)
func outcomeDecidesMode(_ command: OutcomeCase, _ outcome: ActionOutcome) {
    var engine = command.waitingEngine()
    #expect(engine.mode == command.startMode, "no change before the outcome")
    #expect(engine.isWaiting)
    #expect(engine.modeWhenDone == command.onDone)

    engine.finish(outcome)

    #expect(engine.mode == (outcome == .done ? command.onDone : command.otherwise))
    #expect(!engine.isWaiting)
    #expect(engine.modeWhenDone == nil)
}

@Test("Esc leaves Visual whatever the outcome", arguments: allOutcomes)
func escapeLeavesVisual(_ outcome: ActionOutcome) {
    var engine = VimEngine(mode: .visualChar)
    #expect(engine.handle(.escape) == .perform(.clearSelection))
    engine.finish(outcome)
    #expect(engine.mode == .normal)
}

@Test("A command that stays in Normal does so with every outcome, and also waits", arguments: allOutcomes)
func normalCommandsStayInNormal(_ outcome: ActionOutcome) {
    let commands: [(Key, VimAction)] = [
        (.char("j"), .move(.lineDown, count: 1)),
        (.char("x"), .edit(.delete, .motion(.charRight, count: 1))),
        (.char("p"), .paste(before: false, count: 1)),
        (.char("u"), .undo(count: 1)),
        (.char("d", [.control]), .scroll(.halfPage, forward: true, count: 1)),
    ]
    for (key, action) in commands {
        var engine = VimEngine(mode: .normal)
        #expect(engine.handle(key) == .perform(action))
        #expect(engine.isWaiting)
        engine.finish(outcome)
        #expect(engine.mode == .normal)
        #expect(!engine.isWaiting)
    }
}

@Test("Plain i needs no action, so it enters Insert at once")
func plainInsertDoesNotWait() {
    var engine = VimEngine(mode: .normal)
    #expect(engine.handle(.char("i")) == .swallow)
    #expect(engine.mode == .insert)
    #expect(!engine.isWaiting)
}

@Test(
    "A key that arrives while an action runs is swallowed and changes nothing",
    arguments: [
        Key.char("f"), .char("i"), .char("3"), .char("d"), .escape, .char("[", [.control]),
        Key(.space, [.command]),
    ])
func keyWhileWaitingIsSwallowed(_ key: Key) {
    var engine = VimEngine(
        mode: .normal, configuration: .init(normalModeEscapeModifiers: [.command]))
    _ = engine.handle(.char("x"))

    #expect(engine.handle(key) == .swallow)
    #expect(engine.mode == .normal)
    #expect(engine.isWaiting, "the action's outcome is still owed")

    engine.finish(.done)
    #expect(engine.mode == .normal)
    // Nothing is left over from the swallowed key: a pending 3 or d would change this command.
    #expect(engine.handle(.char("w")) == .perform(.move(.wordForward, count: 1)))
}

@Test("finish does nothing when no action is running")
func finishWithoutActionIsIgnored() {
    var engine = VimEngine(mode: .normal)
    engine.finish(.done)
    #expect(engine.mode == .normal)

    _ = engine.handle(.char("c"))
    _ = engine.handle(.char("c"))
    engine.finish(.unsupported)
    engine.finish(.done)
    #expect(engine.mode == .normal, "a second result for the same command must not enter Insert")
}
