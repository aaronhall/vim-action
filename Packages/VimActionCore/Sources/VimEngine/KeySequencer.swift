/// Keeps typing in order around the actions that take time.
///
/// It owns the engine and decides what happens to each key. With nothing going on, a key goes straight
/// through the engine. While an action runs, new keys are held; once its outcome is known, they go through
/// the engine in the order they were typed. Those that turn out to be plain typing are sent on to the app.
///
/// **Sending a key is slower than letting one through.** What we send joins the end of the system's event
/// queue, while a key that is let through continues at once, so it could overtake one we just sent. The
/// same goes for the keys an executor sends right before it reports `done`. So after either, a **fence**
/// follows: an event of our own that does nothing. When it comes back through the event tap, everything
/// sent before it is ahead of whatever comes next, and only then are new keys let through again.
///
/// This type is pure. It gets the time and the current app passed in, and answers with effects for its
/// owner to carry out in order. `Event` is whatever the owner needs to send a key on; it's never looked at.
public struct KeySequencer<Event> {
    /// An app, as far as it matters for who gets a key.
    public struct App: Hashable, Sendable {
        public var processID: Int32?
        public var bundleID: String?

        public init(processID: Int32? = nil, bundleID: String? = nil) {
            self.processID = processID
            self.bundleID = bundleID
        }
    }

    /// When and where something happened.
    public struct Moment: Hashable, Sendable {
        /// The app that has the keyboard focus.
        public var app: App
        /// Time since some fixed point. It must never go backwards.
        public var time: Duration

        public init(app: App, time: Duration) {
            self.app = app
            self.time = time
        }
    }

    /// Something the owner has to do.
    public enum Effect {
        /// Carry out this action and pass its outcome to `actionFinished`, with the same ID.
        case run(VimAction, id: UInt32)
        /// Tell the running action to stop. Unless a `run` follows, its outcome may still matter, so pass
        /// that on as usual.
        case stop
        /// Send these keys to the app in order, then a fence. Call `fenceReturned` with its ID when it
        /// comes back through the event tap, and keep it from reaching the app.
        case send([Event], fence: UInt32)
        /// An action failed, or gave no result in time. The reason is for the log.
        case reportFailure(String)
    }

    /// What to do with the key just passed to `keyDown`.
    public struct Decision {
        /// Whether the original event may continue to the app. If not, drop it: it was used or is held.
        public var passesThrough: Bool
        public var effects: [Effect] = []
    }

    private struct HeldKey {
        /// `nil` if the engine has no name for it, such as an arrow key. Those always go to the app.
        let key: Key?
        let event: Event
        let app: App
        /// The `Esc` that stopped a command. It still leaves Visual, but has no business in the app.
        var stoppedCommand = false
    }

    private enum State {
        /// Nothing is under way: keys go straight through the engine.
        case idle
        case running(id: UInt32, action: VimAction, since: Duration)
        /// The action was told to stop, but its outcome isn't in yet. The executor may still be sending keys,
        /// such as the one that clears its selection, so nothing else may start.
        case stopping(id: UInt32, reason: StopReason)
        /// Waiting for the fence behind the last keys that were sent.
        case settling(fence: UInt32)
    }

    private enum StopReason {
        case escape
        case timeLimit
    }

    private var engine: VimEngine
    private var state = State.idle
    private var held: [HeldKey] = []
    /// Shared by actions and fences, and kept through a reset, so nothing late is ever taken for current.
    private var lastID: UInt32 = 0

    /// When to call `deadlineReached`, or `nil` if there's nothing to wait for. Check it after every call.
    public private(set) var deadline: Duration?

    public var mode: Mode { engine.mode }

    public init(configuration: VimEngine.Configuration = .init()) {
        engine = VimEngine(configuration: configuration)
    }

    /// Starts over in Insert and drops the held keys. The outcome of an action still running is ignored;
    /// stopping it is up to the caller.
    public mutating func reset(configuration: VimEngine.Configuration) {
        engine = VimEngine(configuration: configuration)
        held.removeAll()
        state = .idle
        deadline = nil
    }

    // MARK: - What can happen

    /// Handles a key press. `key` is `nil` if the engine has no name for it.
    ///
    /// `event` is only evaluated if the key has to be held.
    public mutating func keyDown(
        _ key: Key?, isRepeat: Bool = false, at moment: Moment, event: @autoclosure () -> Event
    ) -> Decision {
        guard case .idle = state else {
            if case .running(let id, let action, let since) = state,
                isStop(key, for: action, after: moment.time - since)
            {
                let escape = HeldKey(
                    key: .escape, event: event(), app: moment.app, stoppedCommand: true)
                // Everything typed before it is dropped: it was meant for where the command would have ended.
                held = [escape]
                return Decision(
                    passesThrough: false, effects: stop(id, reason: .escape, at: moment.time))
            }
            // Holding a key down sends repeats faster than some apps can follow. Queued up, they'd go on
            // long after the key was released; dropped, the key repeats as fast as the app keeps up.
            if !isRepeat {
                held.append(HeldKey(key: key, event: event(), app: moment.app))
            }
            return Decision(passesThrough: false)
        }
        guard let key else { return Decision(passesThrough: true) }
        switch engine.handle(key) {
        case .passthrough:
            return Decision(passesThrough: true)
        case .swallow:
            return Decision(passesThrough: false)
        case .perform(let action):
            return Decision(passesThrough: false, effects: [start(action, at: moment.time)])
        }
    }

    /// Takes the outcome of the action with this ID. Ignored if that action is no longer waited for.
    public mutating func actionFinished(
        _ id: UInt32, _ outcome: ActionOutcome, at moment: Moment
    ) -> [Effect] {
        var outcome = outcome
        var wasStopped = false
        switch state {
        case .running(id, _, _):
            break
        case .stopping(id, .escape):
            wasStopped = true
        case .stopping(id, .timeLimit):
            // It had failed when its time was up, whatever it says now.
            outcome = .failed("no result within the time limit")
        default:
            return []
        }

        let shouldEnterInsert = engine.modeWhenDone == .insert
        engine.finish(outcome)
        // What was typed ahead was meant as text. As Normal commands it could wreck the document. After an
        // Esc that doesn't hold: whatever follows it was typed for Normal.
        if shouldEnterInsert, outcome != .done, !wasStopped {
            held.removeAll()
        }

        // `unsupported` promises that nothing was sent.
        var effects = handleHeldKeys(afterSending: outcome != .unsupported, at: moment)
        // Last, because the owner may answer it with a reset. A command the user stopped didn't fail.
        if case .failed(let reason) = outcome, !wasStopped {
            effects.append(.reportFailure(reason))
        }
        return effects
    }

    /// Takes note that a fence has come back. Ignored if it isn't the one being waited for.
    public mutating func fenceReturned(_ id: UInt32, at moment: Moment) -> [Effect] {
        guard case .settling(id) = state else { return [] }
        return handleHeldKeys(afterSending: false, at: moment)
    }

    /// Gives up waiting, so that the keyboard never stays stuck. Does nothing before the `deadline`.
    public mutating func deadlineReached(at moment: Moment) -> [Effect] {
        guard let deadline, moment.time >= deadline else { return [] }
        switch state {
        case .idle:
            return []
        case .running(let id, _, _):
            return stop(id, reason: .timeLimit, at: moment.time)
        case .stopping(let id, _):
            return actionFinished(id, .failed("no result after it was told to stop"), at: moment)
        case .settling:
            return handleHeldKeys(afterSending: false, at: moment)
        }
    }

    // MARK: - Held keys

    /// Takes the held keys through the engine until one starts an action or none are left.
    ///
    /// `afterSending`: whether something may have been sent that no fence has confirmed yet.
    private mutating func handleHeldKeys(afterSending: Bool, at moment: Moment) -> [Effect] {
        held.removeAll { $0.app != moment.app }

        var events: [Event] = []
        while let next = held.first {
            if next.stoppedCommand, engine.mode == .normal {
                held.removeFirst()
                continue
            }
            var engine = self.engine
            let output = next.key.map { engine.handle($0) } ?? .passthrough
            // An action must not start before the app has what was sent ahead of it. The key that
            // starts it stays held until the fence is back.
            if case .perform = output, afterSending || !events.isEmpty { break }

            held.removeFirst()
            self.engine = engine
            switch output {
            case .passthrough: events.append(next.event)
            case .swallow: break
            case .perform(let action): return [start(action, at: moment.time)]
            }
        }

        guard afterSending || !events.isEmpty else {
            state = .idle
            deadline = nil
            return []
        }
        let fence = nextID()
        state = .settling(fence: fence)
        deadline = moment.time + Self.fenceTimeLimit
        return [.send(events, fence: fence)]
    }

    private mutating func start(_ action: VimAction, at time: Duration) -> Effect {
        let id = nextID()
        state = .running(id: id, action: action, since: time)
        deadline = time + Self.timeLimit(for: action)
        return .run(action, id: id)
    }

    private mutating func nextID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    // MARK: - Stopping an action

    /// Tells the action to stop and gives it a moment to report back.
    private mutating func stop(_ id: UInt32, reason: StopReason, at time: Duration) -> [Effect] {
        state = .stopping(id: id, reason: reason)
        deadline = time + Self.stopTimeLimit
        return [.stop]
    }

    /// Whether this key is an `Esc` that is meant to stop `action`, which has been running for `runTime`.
    ///
    /// `Esc` is also an ordinary key that people type ahead, as in `ciwfoo<Esc>`, and taking that one for a
    /// stop would lose the edit. So it only stops a counted command that has run long enough for the user to
    /// react to it, and only if `Esc` has nothing to do in what was typed ahead.
    private func isStop(_ key: Key?, for action: VimAction, after runTime: Duration) -> Bool {
        guard let key, VimEngine.normalized(key) == .escape else { return false }
        return action.count > 1 && runTime >= Self.reactionTime && !escapeIsTypedAhead
    }

    /// Whether `Esc` has something to do in what was typed ahead: end the text, a half-typed command or a
    /// Visual selection. This supposes that everything before it works.
    ///
    /// What the running command itself leads to doesn't count. `Esc` during `1000cc` would leave the Insert
    /// mode that comes with it, but nobody has typed anything there yet.
    private var escapeIsTypedAhead: Bool {
        guard !held.isEmpty else { return false }
        var engine = self.engine
        engine.finish(.done)
        var startsSelection = false
        for case let key? in held.map(\.key) {
            guard case .perform(let action) = engine.handle(key) else { continue }
            if case .beginSelection = action { startsSelection = true }
            engine.finish(.done)
        }
        switch engine.handle(.escape) {
        case .swallow: return true
        // It would leave Visual, which may also have been there before the running command.
        case .perform: return startsSelection
        case .passthrough: return false
        }
    }
}

// MARK: - Time limits

extension KeySequencer {
    /// How long an action of a single step may take.
    static var baseTimeLimit: Duration { .milliseconds(500) }

    /// What each further step adds. A long count can rightly take seconds: an executor that edits with the
    /// app's shortcuts needs a gap between its keys, which comes to about 6 ms per key.
    static var timeLimitPerStep: Duration { .milliseconds(10) }

    /// How long an action that was told to stop has for clearing up. Going on sooner could start the next
    /// command on a selection that is about to be cleared; an executor that takes longer is stuck.
    static var stopTimeLimit: Duration { .milliseconds(200) }

    /// How long to wait for a fence. It normally takes about a millisecond, so after this it isn't coming,
    /// for example because macOS has switched the tap off.
    static var fenceTimeLimit: Duration { .milliseconds(100) }

    /// Nobody reacts to what they see on screen faster than this. An `Esc` that comes sooner after the start
    /// of an action was typed ahead.
    static var reactionTime: Duration { .milliseconds(150) }

    /// How long to wait for the outcome of an action before it counts as failed.
    static func timeLimit(for action: VimAction) -> Duration {
        baseTimeLimit + timeLimitPerStep * (action.stepCount - 1)
    }
}

extension VimAction {
    /// How often this repeats something: the count that was typed, or 1 if it makes no difference.
    var count: Int {
        switch self {
        case .move(_, let count), .extendSelection(_, let count), .paste(_, let count),
            .undo(let count), .redo(let count), .scroll(_, _, let count),
            .edit(_, .motion(_, let count)), .edit(_, .line(let count)),
            .edit(_, .linewiseMotion(_, let count)):
            return count
        case .edit(_, .textObject), .edit(_, .selection), .edit(_, .selectedLines),
            .beginSelection, .switchSelectionWise, .clearSelection, .openLine:
            return 1
        }
    }

    /// Roughly how many keys an executor sends for it, not counting the few that every command needs.
    var stepCount: Int {
        switch self {
        // A page is dozens of arrow keys, which is also why the engine caps this count lower.
        case .scroll: count * 30
        // macOS has no shortcut for the start of the next word. It takes two words forward and one back.
        case .edit(_, .motion(.wordForward, _)): count * 3
        // Up to the first line, then down again to select them all.
        case .edit(_, .linewiseMotion(.lineUp, _)): count * 2
        // Moves by word take several keys too, but those need no gap between them.
        default: count
        }
    }
}

extension KeySequencer.Effect: Equatable where Event: Equatable {}
extension KeySequencer.Decision: Equatable where Event: Equatable {}
