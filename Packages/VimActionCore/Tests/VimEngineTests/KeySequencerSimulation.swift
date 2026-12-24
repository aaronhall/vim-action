import Testing

@testable import VimEngine

/// A made-up Mac for `KeySequencer`: a clock, the system's event queue, an app that notes what reaches it,
/// and an executor that takes as long as it's told. Nothing sleeps; time jumps from one event to the next.
///
/// The queue is where the hazards are. What we post needs `trip` to come back through the event tap, while
/// a key that the tap lets through is in the app at once. The executor posts its edit right before it
/// reports the outcome, so the outcome arrives *before* the edit has been through the tap.
struct KeySequencerSimulation {
    /// What the app gets, in the order it gets it.
    enum Arrival: Hashable {
        case key(String)
        case edit(VimAction)
    }

    private enum Event {
        case typed(TypedKey)
        case posted(Posted)
        case outcome(id: UInt32, ActionOutcome)
        case switchApp(String)
    }

    private enum Posted {
        case key(String)
        case edit(VimAction)
        case fence(UInt32)
    }

    struct TypedKey {
        let name: String
        let key: Key?
        var isRepeat = false
    }

    /// How long an action takes.
    var actionDelay: (VimAction) -> Duration = { _ in .milliseconds(16) }
    /// `nil` never gives an outcome.
    var outcome: (VimAction) -> ActionOutcome? = { _ in .done }
    /// Whether the executor gives up when it's told to stop, as it should.
    var executorStops = true
    /// How long it needs for that.
    var stopDelay: Duration = .milliseconds(2)
    /// How long a posted event needs to get back to the tap, and so to the app.
    var trip: Duration = .milliseconds(1)
    /// `false` loses every fence, as if macOS had switched the tap off.
    var fencesReturn = true

    private(set) var sequencer = KeySequencer<String>()
    private(set) var arrivals: [Arrival] = []
    /// Every action the executor was given, with the time.
    private(set) var started: [(action: VimAction, time: Duration)] = []
    /// When actions were told to stop.
    private(set) var stops: [Duration] = []
    private(set) var failures: [String] = []
    /// Keys that had to be sent on, as opposed to let through.
    private(set) var resent: [String] = []
    private(set) var time: Duration = .zero
    private var app = KeySequencer<String>.App(processID: 1, bundleID: "app.one")

    /// Ordered by time; events at the same time stay in the order they were added.
    private var queue: [(time: Duration, event: Event)] = []

    init(mode: Mode = .normal) {
        switch mode {
        case .insert: break
        case .normal: press(.escape)
        case .visualChar, .visualLine: Issue.record("start in Normal and type v")
        }
    }

    var mode: Mode { sequencer.mode }
    var actions: [VimAction] { started.map(\.action) }
    /// The keys that reached the app, run together.
    var text: String {
        arrivals.compactMap { if case .key(let name) = $0 { name } else { nil } }.joined()
    }

    // MARK: - Setting up what happens

    /// Types `keys` one after the other, `gap` apart, the first at `start`. `⎋` stands for Esc and `←` for
    /// a key the engine has no name for.
    mutating func type(_ keys: String, from start: Duration = .zero, gap: Duration = .zero) {
        for (index, character) in keys.enumerated() {
            let key: Key? =
                switch character {
                case "⎋": .escape
                case "←": nil
                case " ": .space
                default: .char(character)
                }
            schedule(.typed(TypedKey(name: String(character), key: key)), at: start + gap * index)
        }
    }

    /// Holds a key down: the repeats a keyboard sends, without the first press.
    mutating func repeatKey(_ character: Character, every gap: Duration, from start: Duration, count: Int) {
        let key = character == "⎋" ? Key.escape : .char(character)
        for index in 0..<count {
            schedule(
                .typed(TypedKey(name: String(character), key: key, isRepeat: true)),
                at: start + gap * index)
        }
    }

    mutating func switchApp(to bundleID: String, at time: Duration) {
        schedule(.switchApp(bundleID), at: time)
    }

    private mutating func schedule(_ event: Event, at time: Duration) {
        let index = queue.firstIndex { $0.time > time } ?? queue.endIndex
        queue.insert((time, event), at: index)
    }

    // MARK: - Running

    /// Runs until nothing is left to happen, or up to `end`.
    mutating func run(until end: Duration = .seconds(60)) {
        while true {
            let nextEvent = queue.first?.time
            guard let next = [nextEvent, sequencer.deadline].compactMap({ $0 }).min(), next <= end
            else { return }
            time = max(time, next)
            // Something that is already there wins over a time limit that ends in the same moment.
            if let nextEvent, nextEvent <= time {
                handle(queue.removeFirst().event)
            } else {
                carryOut(sequencer.deadlineReached(at: moment))
            }
        }
    }

    private var moment: KeySequencer<String>.Moment { .init(app: app, time: time) }

    private mutating func press(_ key: Key) {
        let decision = sequencer.keyDown(key, at: moment, event: "")
        #expect(!decision.passesThrough)
    }

    private mutating func handle(_ event: Event) {
        switch event {
        case .typed(let typed):
            let decision = sequencer.keyDown(
                typed.key, isRepeat: typed.isRepeat, at: moment, event: typed.name)
            if decision.passesThrough { arrivals.append(.key(typed.name)) }
            carryOut(decision.effects)
        case .posted(.key(let name)):
            arrivals.append(.key(name))
        case .posted(.edit(let action)):
            arrivals.append(.edit(action))
        case .posted(.fence(let id)):
            carryOut(sequencer.fenceReturned(id, at: moment))
        case .outcome(let id, let outcome):
            carryOut(sequencer.actionFinished(id, outcome, at: moment))
        case .switchApp(let bundleID):
            app = .init(processID: 2, bundleID: bundleID)
        }
    }

    private mutating func carryOut(_ effects: [KeySequencer<String>.Effect]) {
        for effect in effects {
            switch effect {
            case .run(let action, let id):
                started.append((action, time))
                guard let outcome = outcome(action) else { continue }
                let end = time + actionDelay(action)
                if outcome == .done { schedule(.posted(.edit(action)), at: end + trip) }
                schedule(.outcome(id: id, outcome), at: end)
            case .stop:
                stops.append(time)
                if executorStops { stopExecutor() }
            case .send(let keys, let fence):
                resent += keys
                for key in keys { schedule(.posted(.key(key)), at: time + trip) }
                if fencesReturn { schedule(.posted(.fence(fence)), at: time + trip) }
            case .reportFailure(let reason):
                failures.append(reason)
            }
        }
    }

    /// Replaces the outcome that is still to come with a failure that comes soon, and takes back the edit.
    private mutating func stopExecutor() {
        for case (let end, .outcome(let id, _)) in queue {
            queue.removeAll {
                switch $0.event {
                case .outcome(id, _): true
                case .posted(.edit): $0.time == end + trip
                default: false
                }
            }
            schedule(.outcome(id: id, .failed("stopped")), at: time + stopDelay)
        }
    }
}
