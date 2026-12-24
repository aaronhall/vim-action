import Testing

@testable import VimEngine

private typealias Simulation = KeySequencerSimulation

private let ciw = VimAction.edit(.change, .textObject(.word(.inner)))
private let dd = VimAction.edit(.delete, .line(count: 1))
private let dw = VimAction.edit(.delete, .motion(.wordForward, count: 1))
private let x = VimAction.edit(.delete, .motion(.charRight, count: 1))
private let j = VimAction.move(.lineDown, count: 1)
private let thousandJ = VimAction.move(.lineDown, count: 1000)

private func ms(_ milliseconds: Int) -> Duration { .milliseconds(milliseconds) }

// MARK: - Typing fast

/// The delays are how long the edit takes, the trips how long a posted event is on its way. The trip matters
/// because the edit is still under way when its outcome arrives.
@Test(
    "ciw then f: the edit always comes first, then the f",
    arguments: [0, 5, 10, 20, 40, 80], [0, 16, 100])
func editComesBeforeTyping(gap: Int, delay: Int) {
    for trip in [0, 1, 7, 30] {
        var mac = Simulation()
        mac.actionDelay = { _ in ms(delay) }
        mac.trip = ms(trip)
        mac.type("ciwf", gap: ms(gap))
        mac.run()
        #expect(mac.arrivals == [.edit(ciw), .key("f")], "trip \(trip) ms")
        #expect(mac.mode == .insert)
    }
}

/// A command sequence typed with no gaps, what the app gets, and where it ends.
struct TypedAheadCase: Sendable, CustomTestStringConvertible {
    let keys: String
    let arrivals: [KeySequencerSimulation.Arrival]
    let mode: Mode
    var testDescription: String { keys }
}

@Test(
    "Typed with no gaps, everything happens once and in order",
    arguments: [
        TypedAheadCase(
            keys: "ddp", arrivals: [.edit(dd), .edit(.paste(before: false, count: 1))], mode: .normal),
        TypedAheadCase(keys: "dwdw", arrivals: [.edit(dw), .edit(dw)], mode: .normal),
        TypedAheadCase(keys: "xxx", arrivals: [.edit(x), .edit(x), .edit(x)], mode: .normal),
        TypedAheadCase(
            keys: "ciwfoo⎋", arrivals: [.edit(ciw), .key("f"), .key("o"), .key("o")], mode: .normal),
        TypedAheadCase(
            keys: "ofoo⎋",
            arrivals: [.edit(.openLine(above: false)), .key("f"), .key("o"), .key("o")], mode: .normal),
        TypedAheadCase(
            keys: "ciwfoo⎋xj", arrivals: [.edit(ciw), .key("f"), .key("o"), .key("o"), .edit(x), .edit(j)],
            mode: .normal),
        TypedAheadCase(
            keys: "3x⎋", arrivals: [.edit(.edit(.delete, .motion(.charRight, count: 3))), .key("⎋")],
            mode: .normal),
    ], [0, 16, 100])
func typedWithoutGaps(_ typed: TypedAheadCase, delay: Int) {
    for trip in [0, 1, 7, 30] {
        var mac = Simulation()
        mac.actionDelay = { _ in ms(delay) }
        mac.trip = ms(trip)
        mac.type(typed.keys)
        mac.run()
        #expect(mac.arrivals == typed.arrivals, "trip \(trip) ms")
        #expect(mac.mode == typed.mode)
    }
}

// MARK: - With nothing going on

@Test("With no action running, keys pass or are swallowed on the spot and nothing is sent")
func idleKeysPassStraightThrough() {
    var sequencer = KeySequencer<String>()
    let moment = KeySequencer<String>.Moment(app: .init(), time: .zero)
    func unexpected() -> String {
        Issue.record("the event must not even be copied")
        return ""
    }

    let passes = KeySequencer<String>.Decision(passesThrough: true)
    let isSwallowed = KeySequencer<String>.Decision(passesThrough: false)
    #expect(sequencer.keyDown(.char("a"), at: moment, event: unexpected()) == passes)
    #expect(sequencer.keyDown(.char("a"), isRepeat: true, at: moment, event: unexpected()) == passes)
    #expect(sequencer.keyDown(nil, at: moment, event: unexpected()) == passes)
    #expect(sequencer.keyDown(.escape, at: moment, event: unexpected()) == isSwallowed)
    #expect(sequencer.keyDown(nil, at: moment, event: unexpected()) == passes)
    #expect(sequencer.deadline == nil)
}

@Test("Once an action is over, keys pass straight through again")
func passesThroughAgainAfterAnAction() {
    var mac = Simulation()
    mac.type("ciwf")
    mac.type("oo", from: ms(200), gap: ms(100))
    mac.run()
    #expect(mac.text == "foo")
    #expect(mac.resent == ["f"], "only the key that was held")
}

// MARK: - Rule 1

@Test("Rule 1: keys typed while an action runs are held and don't stop it")
func newKeysDoNotStopAnAction() {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(100) }
    mac.type("ciwfo⎋")
    mac.run(until: ms(99))
    #expect(mac.arrivals.isEmpty)
    #expect(mac.actions == [ciw])

    mac.run()
    #expect(mac.stops.isEmpty)
    #expect(mac.arrivals == [.edit(ciw), .key("f"), .key("o")])
}

// MARK: - Rule 2

@Test("Rule 2: held keys are taken in the mode the outcome leads to")
func heldKeysUseTheResultingMode() {
    // The same key is text after a change, and a command after a delete.
    var change = Simulation()
    change.type("ccx")
    change.run()
    #expect(change.text == "x")
    #expect(change.actions.count == 1)

    var delete = Simulation()
    delete.type("ddx")
    delete.run()
    #expect(delete.text.isEmpty)
    #expect(delete.actions == [dd, x])
}

@Test("Rule 2: an action that leaves the mode alone doesn't cost the keys behind it, even if it fails",
    arguments: [ActionOutcome.done, .nothingToDo, .unsupported, .failed("test")])
func heldCommandsSurviveAnyOutcome(_ outcome: ActionOutcome) {
    var mac = Simulation()
    mac.outcome = { _ in outcome }
    mac.type("xjx")
    mac.run()
    #expect(mac.actions == [x, j, x])
}

@Test("Rule 2: keys the engine has no name for keep their place")
func unnamedKeysKeepTheirPlace() {
    var mac = Simulation()
    mac.type("ciwfo←o⎋←x")
    mac.run()
    #expect(mac.arrivals == [
        .edit(ciw), .key("f"), .key("o"), .key("←"), .key("o"), .key("←"), .edit(x),
    ])
}

// MARK: - Rule 3

/// `b` is typed at every moment from the outcome to well after the fence, so also while `a` is on its way.
@Test("Rule 3: a new key never overtakes a held one that is still on its way", arguments: 0...40)
func newKeysNeverOvertake(offset: Int) {
    var mac = Simulation()
    mac.trip = ms(12)
    mac.type("ciwa")
    mac.type("b", from: ms(10 + offset))
    mac.run()
    #expect(mac.arrivals == [.edit(ciw), .key("a"), .key("b")])
}

@Test("Rule 3: an action waits until the text typed before it is through")
func actionWaitsForSentKeys() {
    var mac = Simulation()
    mac.trip = ms(12)
    mac.type("ciwfoo⎋x")
    mac.run()
    // 16 ms for the change, then a trip for the text. Its fence goes along behind it.
    #expect(mac.started.map(\.time) == [ms(0), ms(28)])
    #expect(mac.arrivals.last == .edit(x))
}

/// Everything here is typed after the outcome, while the edit is still on its way.
@Test("Rule 3: text typed while a fence is out isn't lost to the command behind it")
func textBeforeACommandWhileSettling() {
    var mac = Simulation()
    mac.trip = ms(12)
    mac.type("ciw")
    mac.type("foo⎋x", from: ms(20))
    mac.run()
    #expect(mac.arrivals == [.edit(ciw), .key("f"), .key("o"), .key("o"), .edit(x)])
}

@Test("If a fence never comes back, typing goes on after a moment")
func lostFenceDoesNotBlockTyping() {
    var mac = Simulation()
    mac.fencesReturn = false
    mac.type("ciwab")
    mac.type("c", from: ms(1000))
    mac.run()
    #expect(mac.text == "abc")
    #expect(mac.resent == ["a", "b"])
    #expect(mac.sequencer.deadline == nil)
}

@Test("A fence that comes back too late is not taken for a later one")
func lateFenceIsIgnored() {
    var sequencer = KeySequencer<String>()
    func moment(_ time: Int) -> KeySequencer<String>.Moment { .init(app: .init(), time: ms(time)) }
    _ = sequencer.keyDown(.escape, at: moment(0), event: "")
    #expect(sequencer.keyDown(.char("x"), at: moment(0), event: "").effects == [.run(x, id: 1)])
    #expect(sequencer.actionFinished(1, .done, at: moment(10)) == [.send([], fence: 2)])
    #expect(sequencer.deadlineReached(at: moment(110)).isEmpty)

    #expect(sequencer.keyDown(.char("o"), at: moment(200), event: "").effects.count == 1)
    #expect(sequencer.actionFinished(3, .done, at: moment(210)) == [.send([], fence: 4)])
    #expect(sequencer.fenceReturned(2, at: moment(211)).isEmpty)
    #expect(!sequencer.keyDown(.char("a"), at: moment(212), event: "a").passesThrough, "still waiting")
    #expect(sequencer.fenceReturned(4, at: moment(213)) == [.send(["a"], fence: 5)])
}

// MARK: - Rule 4

/// An executor that takes 3 seconds unless it's stopped.
private func longCommand(_ keys: String) -> Simulation {
    var mac = Simulation()
    mac.actionDelay = { $0.stepCount > 1 ? ms(3000) : ms(16) }
    mac.type(keys)
    return mac
}

@Test("Rule 4: Esc stops a long counted command, and the app doesn't get that Esc")
func escapeStopsLongCommand() {
    var mac = longCommand("1000j")
    mac.type("⎋", from: ms(400))
    mac.type("x", from: ms(600))
    mac.run()
    #expect(mac.stops == [ms(400)])
    #expect(mac.actions == [thousandJ, x])
    #expect(mac.arrivals == [.edit(x)])
    #expect(mac.failures.isEmpty, "stopping a command isn't a failure")
}

@Test("Rule 4: Ctrl-[ stops it as well")
func controlBracketStopsLongCommand() {
    var sequencer = KeySequencer<String>()
    func moment(_ time: Int) -> KeySequencer<String>.Moment { .init(app: .init(), time: ms(time)) }
    for key: Key in [.escape, .char("9"), .char("9"), .char("j")] {
        _ = sequencer.keyDown(key, at: moment(0), event: "")
    }
    #expect(sequencer.keyDown(.char("[", [.control]), at: moment(300), event: "").effects == [.stop])
}

@Test("Rule 4: keys typed before that Esc are dropped, keys after it are not")
func escapeDropsWhatWasTypedBefore() {
    var mac = longCommand("1000jdd")
    mac.type("⎋x", from: ms(400))
    mac.run()
    #expect(mac.actions == [thousandJ, x])
}

@Test("Rule 4: in Visual, Esc stops the command and then leaves Visual")
func escapeStopsAndLeavesVisual() {
    var mac = longCommand("v1000j")
    mac.type("⎋", from: ms(400))
    mac.run()
    #expect(mac.stops.count == 1)
    #expect(mac.actions.last == .clearSelection)
    #expect(mac.mode == .normal)
}

@Test("Rule 4: Esc stops a counted change too, as long as nothing was typed ahead",
    arguments: ["1000cc", "c1000j", "c500w", "1000s"])
func escapeStopsCountedChange(command: String) {
    var mac = longCommand(command)
    mac.type("⎋x", from: ms(1000))
    mac.run()
    #expect(mac.stops == [ms(1000)])
    #expect(mac.arrivals == [.edit(x)], "the change didn't happen, and x is a command again")
    #expect(mac.mode == .normal)
}

@Test("Rule 4: an Esc that ends a selection typed ahead stops nothing", arguments: ["v", "vjj", "Vj"])
func escapeAfterSelectionIsTypedAhead(selection: String) {
    var mac = longCommand("1000j" + selection)
    mac.type("⎋", from: ms(400))
    mac.run()
    #expect(mac.stops.isEmpty)
    #expect(mac.actions.count == selection.count + 2)
    #expect(mac.actions.last == .clearSelection)
    #expect(mac.mode == .normal)
}

@Test("Rule 4: in Visual, motions typed ahead don't keep Esc from stopping the command")
func escapeStopsWithMotionsTypedAheadInVisual() {
    var mac = longCommand("v1000jjj")
    mac.type("⎋", from: ms(400))
    mac.run()
    #expect(mac.stops == [ms(400)])
    #expect(mac.actions.last == .clearSelection)
    #expect(mac.mode == .normal)
}

@Test("Rule 4: an Esc that belongs to the text typed ahead stops nothing")
func escapeAfterTextIsTypedAhead() {
    var mac = longCommand("1000cwfoo")
    mac.type("⎋", from: ms(400))
    mac.run()
    #expect(mac.stops.isEmpty)
    #expect(mac.text == "foo")
    #expect(mac.mode == .normal)
}

@Test("Rule 4: an Esc typed right after a counted command stops nothing")
func earlyEscapeStopsNothing() {
    var mac = longCommand("1000j")
    mac.type("⎋", from: ms(149))
    mac.run()
    #expect(mac.stops.isEmpty)
    #expect(mac.arrivals == [.edit(thousandJ), .key("⎋")])
}

@Test("Rule 4: an Esc held down stops the command once it has run for a while")
func heldDownEscapeStops() {
    var mac = longCommand("1000j⎋")
    mac.repeatKey("⎋", every: ms(30), from: ms(250), count: 5)
    mac.run()
    #expect(mac.stops == [ms(250)])
}

/// `dw` takes several keys, but it's still a single edit.
@Test("Rule 4: Esc doesn't stop a single edit that takes long", arguments: [("dd", dd), ("dw", dw)])
func escapeDoesNotStopSingleEdit(command: String, action: VimAction) {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(400) }
    mac.type(command)
    mac.type("⎋", from: ms(300))
    mac.run()
    #expect(mac.stops.isEmpty)
    #expect(mac.arrivals == [.edit(action), .key("⎋")])
}

@Test("Rule 4: an executor that doesn't stop is given up on")
func deafExecutorIsGivenUpOn() {
    var mac = longCommand("1000j")
    mac.executorStops = false
    mac.type("⎋x", from: ms(400))
    mac.run(until: ms(1500))
    #expect(mac.actions == [thousandJ, x])
    #expect(mac.started.last.map { $0.time <= ms(1000) } == true)
}

@Test("Rule 4: a reset, which is what the kill switch does, drops everything and lets keys pass")
func resetDropsHeldKeys() {
    var sequencer = KeySequencer<String>()
    let moment = KeySequencer<String>.Moment(app: .init(), time: .zero)
    for key: Key in [.escape, .char("c"), .char("c"), .char("f")] {
        _ = sequencer.keyDown(key, at: moment, event: "\(key)")
    }

    sequencer.reset(configuration: .init())

    #expect(sequencer.mode == .insert)
    #expect(sequencer.deadline == nil)
    #expect(sequencer.keyDown(.char("a"), at: moment, event: "a").passesThrough)
    #expect(sequencer.actionFinished(1, .done, at: moment).isEmpty, "the late outcome is ignored")
    #expect(sequencer.mode == .insert)

    // The held f must not turn up behind the next command.
    _ = sequencer.keyDown(.escape, at: moment, event: "")
    #expect(sequencer.keyDown(.char("o"), at: moment, event: "").effects.count == 1)
    #expect(sequencer.actionFinished(2, .done, at: moment) == [.send([], fence: 3)])
}

// MARK: - Rule 5

@Test("Rule 5: if a command that should have entered Insert doesn't succeed, the held keys are dropped",
    arguments: ["ciw", "cc", "A", "o", "s"], [ActionOutcome.nothingToDo, .unsupported, .failed("test")])
func failedInsertDropsHeldKeys(command: String, outcome: ActionOutcome) {
    var mac = Simulation()
    mac.outcome = { _ in outcome }
    mac.type(command + "dd⎋x")
    mac.type("j", from: ms(500))
    mac.run()
    #expect(mac.text.isEmpty)
    #expect(mac.actions.count == 2)
    #expect(mac.actions.last == j, "later keys work as usual")
    #expect(mac.mode == .normal)
}

// MARK: - Rule 6

@Test("Rule 6: with no outcome after 500 ms, the action counts as failed and typing goes on")
func missingOutcomeCountsAsFailed() {
    var mac = Simulation()
    mac.outcome = { $0 == x ? nil : .done }
    mac.type("xj")
    mac.run(until: ms(499))
    #expect(mac.failures.isEmpty)
    #expect(mac.actions == [x])

    mac.run()
    #expect(mac.stops == [ms(500)])
    #expect(mac.failures.count == 1)
    #expect(mac.actions == [x, j])
}

/// After 600 ms the sequencer still waits for the executor to stop; after 800 ms it has given up on it.
@Test("Rule 6: an outcome that comes after the time limit makes no difference", arguments: [600, 800])
func outcomeAfterTheLimitIsIgnored(delay: Int) {
    var mac = Simulation()
    mac.executorStops = false
    mac.actionDelay = { _ in ms(delay) }
    mac.type("ccfoo")
    mac.run()
    #expect(mac.mode == .normal)
    #expect(mac.failures.count == 1)
    #expect(mac.text.isEmpty, "rule 5 holds here as well")
}

/// The limit for `x` is 500 ms, and for `1000j` it is 10,490 ms. The `Esc` comes just before that.
@Test("After a stop, the next command waits until the executor has cleared up",
    arguments: [("xj", nil, 500), ("1000j", "⎋j", 10_485)] as [(String, String?, Int)])
func nextCommandWaitsForTheStop(command: String, then keys: String?, stop: Int) {
    var mac = Simulation()
    mac.actionDelay = { $0 == j ? ms(16) : ms(60_000) }
    mac.stopDelay = ms(20)
    mac.type(command)
    if let keys { mac.type(keys, from: ms(stop)) }
    mac.run(until: ms(20_000))
    #expect(mac.stops == [ms(stop)])
    // The stop, 20 ms to clear up, and a trip for the fence.
    #expect(mac.started.last?.action == j)
    #expect(mac.started.last?.time == ms(stop + 21))
}

/// Measured with the shortcut executor of aaronhall/vim-action#33.
@Test("Rule 6: a long count gets the time it needs",
    arguments: [
        ("1000w", 1000), ("1000x", 6280), ("33p", 400), ("d60w", 1120), ("d100w", 1910), ("y200w", 3800),
        ("d200k", 2520), ("d500k", 6280),
    ])
func longCountsAreNotCutOff(keys: String, takes: Int) {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(takes) }
    mac.type(keys)
    mac.run()
    #expect(mac.stops.isEmpty)
    #expect(mac.failures.isEmpty)
    #expect(mac.arrivals.count == 1)
}

@Test("Rule 6: the limit grows with the count, and a scroll counts as many steps")
func timeLimits() {
    typealias Sequencer = KeySequencer<String>
    #expect(Sequencer.timeLimit(for: dd) == ms(500))
    #expect(Sequencer.timeLimit(for: ciw) == ms(500))
    #expect(Sequencer.timeLimit(for: .edit(.delete, .selection)) == ms(500))
    #expect(Sequencer.timeLimit(for: .edit(.delete, .line(count: 11))) == ms(600))
    #expect(Sequencer.timeLimit(for: .edit(.delete, .linewiseMotion(.lineDown, count: 11))) == ms(600))
    #expect(Sequencer.timeLimit(for: .edit(.delete, .linewiseMotion(.lineUp, count: 11))) == ms(710))
    #expect(Sequencer.timeLimit(for: .edit(.yank, .motion(.wordForward, count: 11))) == ms(820))
    #expect(Sequencer.timeLimit(for: thousandJ) == ms(10_490))
    #expect(Sequencer.timeLimit(for: .scroll(.halfPage, forward: true, count: 33)) == ms(10_390))
}

// MARK: - Rule 7

@Test("Rule 7: keys held for one app are dropped if another has the focus by then")
func appSwitchDropsHeldKeys() {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(100) }
    mac.type("ciwfoo")
    mac.switchApp(to: "app.two", at: ms(50))
    mac.type("bar", from: ms(60), gap: ms(5))
    mac.run()
    #expect(mac.text == "bar", "what was typed into the new app stays")
}

@Test("Rule 7: a held command isn't carried out in another app either")
func appSwitchDropsHeldCommands() {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(100) }
    mac.type("xdd")
    mac.switchApp(to: "app.two", at: ms(50))
    mac.run()
    #expect(mac.actions == [x])
}

@Test("Rule 7: it also holds between two rounds of sending")
func appSwitchWhileWaitingForTheFence() {
    var mac = Simulation()
    mac.trip = ms(20)
    mac.type("ciwf⎋x")
    mac.switchApp(to: "app.two", at: ms(25))
    mac.run()
    #expect(mac.actions == [ciw], "the x was typed into the other app")
}

// MARK: - Held-down keys

/// Repeats come every 30 ms, and each step takes 100 ms. Queued up, the cursor would go on for 3 seconds
/// after the key was released.
@Test("A held-down key repeats only as fast as the app keeps up, and stops when released")
func repeatsDoNotPileUp() {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(100) }
    mac.type("j")
    mac.repeatKey("j", every: ms(30), from: ms(250), count: 40)
    mac.run()
    let released = ms(250 + 40 * 30)
    #expect(mac.actions.count > 5)
    #expect(mac.actions.count < 15)
    #expect(mac.started.allSatisfy { $0.time < released })
}

@Test("Pressing a key twice isn't a repeat, so both count")
func pressingTwiceIsNotARepeat() {
    var mac = Simulation()
    mac.actionDelay = { _ in ms(100) }
    mac.type("jjj")
    mac.run()
    #expect(mac.actions == [j, j, j])
}
