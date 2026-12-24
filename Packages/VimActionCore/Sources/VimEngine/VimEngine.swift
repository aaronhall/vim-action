/// The mode state machine. Takes a normalized `Key` and says what to do with it: pass it through, swallow
/// it, or perform one abstract action.
///
/// After `perform` it waits, in the same mode, until the action's outcome is passed to `finish(_:)`.
///
/// This type knows nothing of macOS — it makes no AX calls, synthesizes no key events and does not
/// track the frontmost app. That logic belongs to the execution layer and must not come in here.
public struct VimEngine: Sendable {
    /// The partial command being accumulated in Normal or Visual mode.
    /// A builder that fills the grammar slots of multi-key commands such as `3w`, `dd` and `diw`;
    /// an invalid follow-up key is a no-op that discards the pending state together with that key (Vim's invalid command behavior).
    private struct PendingCommand: Sendable {
        /// Leading count — the 3 in `3w`, the 2 in `2dd`.
        var count: Int?
        /// Pending operator — `d`/`c`/`y`.
        var op: VimAction.Operator?
        /// Count after the operator — the 3 in `d3w`. The effective count is the product of the two counts (`2d3w` = 6).
        var opCount: Int?
        /// A prefix waiting for one completing key. The two cases are distinguished by whether `op` is set.
        var prefix: Prefix?

        enum Prefix: Sendable {
            /// `g` — waiting for `gg`. With `op == nil` it completes as motion gg; with `op != nil`
            /// as linewise documentStart (dgg/cgg).
            case g
            /// Waiting for the object key after `di`/`da` (`op != nil` guaranteed).
            case textObjectScope(VimAction.TextObject.Scope)
        }
    }

    /// Where a running action leads.
    private struct ModeChange: Sendable {
        var onDone: Mode
        /// For every other outcome.
        var otherwise: Mode
    }

    /// The current mode. Starts in Insert — by default it does not get in the way of normal typing in the app.
    public private(set) var mode: Mode

    private var pending: PendingCommand?

    /// Set while an action is running: from `perform` until `finish(_:)`.
    private var modeChange: ModeChange?

    /// Whether an action is running, so that its outcome is still owed to `finish(_:)`.
    public var isWaiting: Bool { modeChange != nil }

    /// The mode the running action leads to if it succeeds, or `nil` if none is running. Comparing it with
    /// `mode` after `finish(_:)` shows whether, say, a command that should have entered Insert did.
    public var modeWhenDone: Mode? { modeChange?.onDone }

    /// Injected behavior settings. The default (empty set) keeps the existing behavior unchanged.
    private let configuration: Configuration

    public init(mode: Mode = .insert, configuration: Configuration = Configuration()) {
        self.mode = mode
        self.configuration = configuration
    }

    /// Handles one key. If the result is `perform`, run the action and pass its outcome to `finish(_:)`.
    ///
    /// Don't send keys while `isWaiting`: what they mean depends on the outcome. One that arrives anyway is
    /// swallowed and changes nothing, `Esc` and shortcuts included. Passing it through could put it in the
    /// text ahead of the edit, and interpreting it could run it in the wrong mode.
    public mutating func handle(_ key: Key) -> EngineOutput {
        guard !isWaiting else { return .swallow }
        // Ctrl-[ is a full alias of Esc (same as Vim) — normalized before the mode branch so
        // it takes the same path as Esc in all three modes (including Insert's Esc → Normal).
        // It comes before the escape combo check, so it does not clash with a Ctrl escape setting either.
        let key = Self.normalized(key)
        switch mode {
        case .insert:
            return handleInsert(key)
        case .normal:
            return handleNormal(key)
        case .visualChar, .visualLine:
            return handleVisual(key)
        }
    }

    /// Reports how the running action ended, and enters the mode that follows from it. Does nothing if no
    /// action is running.
    public mutating func finish(_ outcome: ActionOutcome) {
        guard let modeChange else { return }
        self.modeChange = nil
        mode = outcome == .done ? modeChange.onDone : modeChange.otherwise
    }

    /// Hands out an action and starts waiting for its outcome. The mode stays as it is unless told otherwise.
    private mutating func perform(
        _ action: VimAction, onDone: Mode? = nil, otherwise: Mode? = nil
    ) -> EngineOutput {
        modeChange = ModeChange(onDone: onDone ?? mode, otherwise: otherwise ?? mode)
        return .perform(action)
    }

    private mutating func handleInsert(_ key: Key) -> EngineOutput {
        // Esc goes to Normal mode and is swallowed. Every other key passes through to the app.
        if key == .escape {
            mode = .normal
            return .swallow
        }
        return .passthrough
    }

    private mutating func handleNormal(_ key: Key) -> EngineOutput {
        // Cancel — a cross-cutting rule that takes precedence over any mapping (before entering step).
        //
        // An exact-match Esc (no modifiers) branches on whether something is pending — either way Normal
        // is kept: if something is pending, it is discarded and the Esc swallowed (so a cancelling Esc does not
        // also close an app modal). Otherwise it passes through to the app — so repeated Esc gives "enter Normal → pass
        // a cancel to the app". An escape modifier combo discards pending even in the middle of a command
        // and escapes to Insert — so typing right after a system shortcut (Spotlight, Raycast, etc.)
        // is not blocked. An Esc with modifiers (Cmd+Esc, etc.) takes this check, not the
        // Esc branch.
        if key == .escape {
            guard pending != nil else { return .passthrough }
            pending = nil
            return .swallow
        }
        // Mapped Ctrl combos are excluded from the escape check — for a mapped key the Vim feature
        // always wins. This exception is Normal-only: Visual has no such mapping, so
        // handleVisual's check stays as is.
        if !Self.mappedComboKeys.contains(key), isEscapeCombo(key) {
            pending = nil
            mode = .insert
            return .passthrough
        }

        return step(key)
    }

    /// Advances the accumulated partial command by one step with this key — the result is one of three.
    ///
    /// - extend: while the grammar continues, fills a slot in pending and keeps it (`g`, then counts and operators).
    /// - complete: when the command completes, clears pending and emits its action.
    /// - invalid: an invalid continuation is a no-op that discards pending together with this key.
    ///
    /// Pending is cleared on entry, so only the extend paths refill it explicitly.
    private mutating func step(_ key: Key) -> EngineOutput {
        let current = pending ?? PendingCommand()
        pending = nil

        // A prefix waits for exactly one completing key — it is checked before any other mapping.
        // The switch is exhaustive over cases, so adding a Prefix breaks compilation here — the type
        // prevents the mistake of a new prefix leaking into the general mapping below.
        switch current.prefix {
        case .g:
            // Real Vim commands such as `gi` also fall to invalid until they are supported.
            if key == .char("g") {
                if let op = current.op {
                    // dgg/cgg — an absolute motion, so any count (leading or after op)
                    // makes it invalid (same criterion as dG). It is filtered here, not at
                    // extend time — filtering at extend would let the g right after the invalid open a new
                    // .g pending and leave residual state.
                    guard current.count == nil && current.opCount == nil else { return .swallow }
                    return complete(op, .linewiseMotion(.documentStart, count: 1))
                }
                // The leading count of motion gg is dropped — 3gg also emits a single documentStart
                // (same principle as ignoring the count of mode-change keys).
                return perform(.move(.documentStart, count: 1))
            }
            return .swallow
        case .textObjectScope(let scope):
            // Entered only through operator + i/a (di, ci, ya, etc.), so op != nil is guaranteed.
            //
            // Count + object (d2i(, 3diw, etc.) has a Vim meaning (bracket nesting level, word count)
            // that cannot be expressed. It is a destructive edit, so it is treated as invalid rather than
            // misinterpreted (same criterion as d3G).
            guard current.count == nil && current.opCount == nil else { return .swallow }
            guard let op = current.op else { return .swallow }
            if key == .char("w") {
                return complete(op, .textObject(.word(scope)))
            }
            if let quote = Self.quoteObjectKeys[key] {
                return complete(op, .textObject(.quote(quote, scope)))
            }
            if let pair = Self.pairObjectKeys[key] {
                return complete(op, .textObject(.pair(pair, scope)))
            }
            return .swallow
        case nil:
            break
        }

        // g — the same prefix extend whether or not op is set (gg / dgg).
        if key == .char("g") {
            return openGPrefix(current)
        }

        // Operator pending — all that can follow is a scope (i/a), a count, a motion or
        // the operator key (dd).
        if let op = current.op {
            // i/a are not Insert entry here but a text object scope prefix.
            if key == .char("i") || key == .char("a") {
                var next = current
                next.prefix = .textObjectScope(key == .char("i") ? .inner : .around)
                pending = next
                return .swallow
            }

            // Count digit → accumulate into opCount. A 0 after d, while opCount is empty,
            // falls to lineStart in the whitelist below and becomes motion d0 (the 0 rule).
            if let digit = Self.countDigit(key, accumulating: current.opCount != nil) {
                var next = current
                next.opCount = Self.accumulate(next.opCount, digit: digit)
                pending = next
                return .swallow
            }

            // The effective count is the product of the two counts — 2d3w = 6 words. The product can bypass
            // the 1,000 clamp on each count (1000d1000w ≈ 1e6), so it is clamped again to the same cap —
            // the product path also honors the count cap consumers rely on.
            let effectiveCount = min((current.count ?? 1) * (current.opCount ?? 1), Self.maxCount)
            // A repeated operator key (dd/cc/yy) is a linewise range. Mixes (dc, yd, etc.) are
            // not in the grammar, so they fall to invalid below.
            if Self.operatorKeys[key] == op {
                return complete(op, .line(count: effectiveCount))
            }
            if let entry = Self.opMotions[key] {
                switch entry.kind {
                case .charwise:
                    return complete(op, .motion(entry.motion, count: effectiveCount))
                case .linewiseRelative:
                    return complete(op, .linewiseMotion(entry.motion, count: effectiveCount))
                case .linewiseAbsolute:
                    // Vim's d3G has the absolute-line meaning "up to line 3", which cannot be
                    // expressed. It is a destructive edit, so rather than misinterpret it, any count at all
                    // makes it invalid (a different criterion from motion 3G, which is accepted as repetition).
                    guard current.count == nil && current.opCount == nil else { return .swallow }
                    return complete(op, .linewiseMotion(entry.motion, count: 1))
                }
            }
            // Everything outside the whitelist is invalid — including invalid keys such as dq.
            return .swallow
        }

        // Top-level operator key (d/c/y) — fills the op slot and waits for the next key.
        if let op = Self.operatorKeys[key] {
            var next = current
            next.op = op
            pending = next
            return .swallow
        }

        // To-end-of-line shorthands (D/C/Y) — same output as d$/c$/y$, so no extra executor rule
        // is needed. A count (3D/3C/3Y) has a Vim meaning (line end + the next N-1 lines) that cannot be
        // expressed, so it is invalid rather than misread as running only to the line end (same criterion as d3G).
        // C's Insert transition is handled by complete (same as c$), and yank does not change
        // the mode, so Normal is kept.
        if let op = Self.lineEndShorthands[key] {
            guard current.count == nil else { return .swallow }
            return complete(op, .motion(.lineEnd, count: 1))
        }

        switch key {
        case .char("i"):
            mode = .insert
            return .swallow
        case .char("v"):
            // The leading count is dropped (same principle as 3i). A v while an operator is pending (dv)
            // does not get here; it falls to invalid in the op branch above — no special case.
            return perform(.beginSelection(linewise: false), onDone: .visualChar)
        case .char("V"):
            return perform(.beginSelection(linewise: true), onDone: .visualLine)
        case .char("a"):
            return perform(.move(.charRightForAppend, count: 1), onDone: .insert)
        case .char("I"):
            return perform(.move(.lineFirstNonBlankForInsert, count: 1), onDone: .insert)
        case .char("A"):
            return perform(.move(.lineEndForAppend, count: 1), onDone: .insert)
        case .char("x"):
            // Reuses delete-over-motion without a dedicated case — the count is carried as the range's
            // count, not as repetition (3x = 3 characters as one edit unit).
            return perform(.edit(.delete, .motion(.charRight, count: current.count ?? 1)))
        case .char("s"):
            // s ≡ cl — deletes a character and goes to Insert (the transition is handled by complete). The count
            // is the range's count, not repetition (the 3x rule): Vim's 3s = c3l, so the meaning is
            // expressed exactly and there is no reason to treat it as invalid like D/C/Y.
            return complete(.change, .motion(.charRight, count: current.count ?? 1))
        case .char("S"):
            // S ≡ cc — a linewise change. 3S = 3cc, so the count is expressed exactly too.
            // No indentation preservation (Vim autoindent) is the same deviation as cc.
            return complete(.change, .line(count: current.count ?? 1))
        case .char("o"):
            // Open a new line — enters Insert once it worked, like change/a/A. The leading count
            // is dropped (the 3i principle — Vim 3o's "repeat the input" cannot be expressed).
            return perform(.openLine(above: false), onDone: .insert)
        case .char("O"):
            return perform(.openLine(above: true), onDone: .insert)
        case .char("p"):
            // 3p is one edit unit
            // (same rule as x: a single insertion = one step of app undo).
            return perform(.paste(before: false, count: current.count ?? 1))
        case .char("P"):
            return perform(.paste(before: true, count: current.count ?? 1))
        case .char("u"):
            return perform(.undo(count: current.count ?? 1))
        default:
            break
        }

        // Normal-only Ctrl combos. While an operator is pending they are outside the op branch
        // whitelist above, fall to invalid and never get here (precedent: do/du).
        if let makeAction = Self.normalCtrlCombos[key] {
            return perform(makeAction(current.count ?? 1))
        }

        return motionTail(key, current, make: VimAction.move)
    }

    private mutating func handleVisual(_ key: Key) -> EngineOutput {
        // Cancel first — the same cross-cutting rule as Normal (before entering step).
        //
        // An exact-match Esc clears the selection and returns to Normal. An escape modifier combo
        // is passthrough, so it cannot also carry clearSelection (the decisions are exclusive) —
        // delivering the original combo comes first (Cmd+C may act on the selection, which is actually useful),
        // and the leftover on-screen selection and executor session are accepted: beginSelection always resets,
        // so a stale session does not contaminate the next entry.
        if key == .escape {
            pending = nil
            return leaveVisual()
        }
        if isEscapeCombo(key) {
            pending = nil
            mode = .insert
            return .passthrough
        }

        return visualStep(key)
    }

    /// The Visual step — the same extend/complete/invalid structure as Normal `step`, but
    /// a different grammar: operators complete immediately on the selection without waiting,
    /// and only counts and the g prefix accumulate in pending.
    private mutating func visualStep(_ key: Key) -> EngineOutput {
        let current = pending ?? PendingCommand()
        pending = nil

        switch current.prefix {
        case .g:
            // Motion gg — the leading count is dropped (same principle as Normal's gg).
            if key == .char("g") {
                return perform(.extendSelection(.documentStart, count: 1))
            }
            return .swallow
        case .textObjectScope:
            // Visual has no way in (there is no operator pending) — a defensive invalid.
            return .swallow
        case nil:
            break
        }

        if key == .char("g") {
            return openGPrefix(current)
        }

        // v/V — the same key leaves, the other key switches the wise (same as Vim). Switching is a
        // different signal from entering: begin always resets, switchSelectionWise keeps the anchor and
        // swaps and re-applies the wise.
        switch key {
        case .char("v"):
            if mode == .visualChar { return leaveVisual() }
            return perform(.switchSelectionWise(linewise: false), onDone: .visualChar)
        case .char("V"):
            if mode == .visualLine { return leaveVisual() }
            return perform(.switchSelectionWise(linewise: true), onDone: .visualLine)
        default:
            break
        }

        // Visual S — Vim changes the lines covered by the selection linewise. A visualLine
        // session is already linewise, so the same output as `c` is correct.
        if key == .char("S") {
            return complete(.change, mode == .visualLine ? .selection : .selectedLines)
        }

        // Selection actions y d x c s — complete immediately on the selection. The leading count is dropped
        // and the action runs (same as Vim): the operand is an already settled selection, so the count
        // cannot change the result — a different criterion from d3G, which is invalid because it could be misread.
        if let op = Self.visualOperatorKeys[key] {
            return complete(op, .selection)
        }

        // Every motion extends the selection.
        return motionTail(key, current, make: VimAction.extendSelection)
    }

    /// Clears the selection and returns to Normal. The outcome makes no difference: staying in Visual
    /// because clearing failed would leave the user no way out.
    private mutating func leaveVisual() -> EngineOutput {
        perform(.clearSelection, onDone: .normal, otherwise: .normal)
    }

    /// The tail grammar shared by step/visualStep — count digit accumulation, single-key motions
    /// and the unmapped fallback. Normal injects the `.move` constructor, Visual `.extendSelection` — the policy lives in one place so the 0 rule, the clamp and the pass-through criteria
    /// cannot silently drift apart between the two modes.
    private mutating func motionTail(
        _ key: Key, _ current: PendingCommand, make: (Motion, Int) -> VimAction
    ) -> EngineOutput {
        // Count digit — a 0 while the count slot is empty falls to lineStart in the
        // motion mapping below (the 0 rule).
        if let digit = Self.countDigit(key, accumulating: current.count != nil) {
            var next = current
            next.count = Self.accumulate(next.count, digit: digit)
            pending = next
            return .swallow
        }

        if let motion = Self.singleKeyMotions[key] {
            return perform(make(motion, current.count ?? 1))
        }

        // Unmapped modifier combinations (Cmd+C, etc.) are system shortcuts, so they pass through.
        // (handleNormal/handleVisual already filtered out escape combos, so only
        // non-escape combos reach here.) Only unmapped keys without modifiers are swallowed (so mode keys
        // do not leak into the app).
        if key.modifiers.isEmpty {
            return .swallow
        }
        return .passthrough
    }

    /// Opens the g prefix — an extend waiting for one completing key (gg, etc.). Shared by Normal and Visual;
    /// the count invalid check belongs to the completion point (the second g).
    private mutating func openGPrefix(_ current: PendingCommand) -> EngineOutput {
        var next = current
        next.prefix = .g
        pending = next
        return .swallow
    }

    /// The shared command-completion path of Normal and Visual — a change enters Insert once it worked
    /// (all of `cc`/`c$`/`ciw`, like `a`/`A`). Everything else ends in Normal, as a failed operator does
    /// in Vim, even from Visual.
    private mutating func complete(_ op: VimAction.Operator, _ range: VimAction.TextRange)
        -> EngineOutput
    {
        perform(
            .edit(op, range), onDone: op == .change ? .insert : .normal, otherwise: .normal)
    }

    /// Ctrl-[ → Esc normalization. Exact match only — Cmd+Ctrl+[ and others with extra modifiers
    /// are not aliases (same criterion as the Esc exact-match principle — just as Cmd+Esc goes through
    /// the combo check).
    ///
    /// Why it is normalized in the engine rather than the app layer (`KeyTranslator`): engine fixtures can cover
    /// all three modes. As an intended side effect, Ctrl-[ in Insert also does not reach the app and transitions
    /// to Normal — this clashes with apps that use Ctrl-[, but it is accepted as the core purpose of the alias (escaping Insert).
    static func normalized(_ key: Key) -> Key {
        key == .char("[", [.control]) ? .escape : key
    }

    /// Whether the combo intersects the escape modifiers (e.g. Cmd/Opt) — such combos escape to Insert
    /// so typing right after a system shortcut (Spotlight, Raycast, etc.) is not blocked.
    private func isEscapeCombo(_ key: Key) -> Bool {
        !key.modifiers.isDisjoint(with: configuration.normalModeEscapeModifiers)
    }

    /// The value if this key is a count digit (with the 0 rule applied) — 1–9 always start or
    /// extend accumulation; 0 is a place value only when that count slot is already accumulating.
    /// A digit with modifiers (Ctrl+3, etc.) is not a count.
    private static func countDigit(_ key: Key, accumulating: Bool) -> Int? {
        guard key.modifiers.isEmpty, case .char(let c) = key.base, c.isASCII, c.isNumber,
            let digit = c.wholeNumberValue, digit >= 1 || accumulating
        else { return nil }
        return digit
    }

    /// The cap on count accumulation. Unbounded, it would risk an Int overflow trap (a crash in the system-wide hook) and
    /// a runaway action, so it is clamped here.
    /// The value is based on the upper bound of everyday use — a count over 1,000 is treated as a typo or runaway rather than
    /// intent, and the execution time (even 1,000j takes seconds) is already the practical limit.
    /// Stopping an action only cuts off posting; it cannot reclaim a backlog already posted, so the total itself is
    /// reduced — when the cap was 9,999, `9999j` took about 27 seconds to drain in TextEdit (~2.7 ms per event).
    private static let maxCount = 1_000
    /// The scroll cap, lower than `maxCount` because each scroll takes dozens of keystrokes:
    /// 999 Ctrl-f ≈ 30k strokes. 33 is the maxCount equivalent (≈ 990 strokes) at fullPage's 30 strokes.
    /// The 30 came from the editing code that has since been removed, so check it again when scrolling
    /// is rebuilt. half (15 strokes) has no separate cap, to keep a single cap.
    private static let maxScrollCount = 33

    /// Accumulates one digit into the count — once the cap is reached, further digits are
    /// ignored and the accumulated state is kept.
    private static func accumulate(_ count: Int?, digit: Int) -> Int {
        min((count ?? 0) * 10 + digit, maxCount)
    }

    /// Operator keys that open the op slot at the top level. The same table is used to detect
    /// a repeat of the operator's "own key" while it is pending (dd/cc/yy = line range).
    private static let operatorKeys: [Key: VimAction.Operator] = [
        .char("d"): .delete,
        .char("c"): .change,
        .char("y"): .yank,
    ]

    /// To-end-of-line shorthand keys — complete immediately with the same output as `d$`/`c$`/`y$`.
    /// `Y` follows the Neovim default (`y$`), not the Vim default (`yy`) — `yy` is already two strokes,
    /// and this matches the "uppercase = from the cursor to the line end" of `D`/`C`.
    /// Unlike `visualOperatorKeys`, it is not derived from `operatorKeys`: there is no guarantee that
    /// an operator always has an uppercase shorthand, so deriving it would be a coupling that is not a fact.
    private static let lineEndShorthands: [Key: VimAction.Operator] = [
        .char("D"): .delete,
        .char("C"): .change,
        .char("Y"): .yank,
    ]

    /// The kind of motion after an operator — the output range and count rule differ by kind.
    private enum OpMotionKind: Sendable {
        /// A charwise-safe range (`.motion`) — the count is the product of the two counts.
        case charwise
        /// A linewise relative range (`.linewiseMotion`, `d2j` = down 2) — the count follows the same
        /// product rule as charwise.
        case linewiseRelative
        /// A linewise absolute range (`.linewiseMotion`) — the absolute-line meaning cannot be
        /// expressed, so any count at all makes it invalid.
        case linewiseAbsolute
    }

    /// The whitelist of single-key motions that may follow an operator — the kind decides the output
    /// range and count rule. Only gg, being multi-key, is completed separately by the prefix
    /// mechanism (`.g`).
    private static let opMotions: [Key: (motion: Motion, kind: OpMotionKind)] = [
        .char("w"): (.wordForward, .charwise),
        .char("b"): (.wordBackward, .charwise),
        .char("e"): (.wordEndForward, .charwise),
        .char("h"): (.charLeft, .charwise),
        .char("l"): (.charRight, .charwise),
        .char("0"): (.lineStart, .charwise),
        .char("^"): (.lineFirstNonBlank, .charwise),
        .char("$"): (.lineEnd, .charwise),
        .char("j"): (.lineDown, .linewiseRelative),
        .char("k"): (.lineUp, .linewiseRelative),
        .char("G"): (.documentEnd, .linewiseAbsolute),
    ]

    /// Operator keys that complete immediately on the selection in Visual — derived from `operatorKeys`
    /// so the two tables cannot drift apart. `x` has no dedicated case and gives the same output as
    /// `d` (the PRD defines both as "delete selection"). `s` likewise gives the same output as `c`
    /// (Vim `v_s`) — only the linewise `S` involves a wise switch and takes the branch above.
    private static let visualOperatorKeys: [Key: VimAction.Operator] =
        operatorKeys.merging([.char("x"): .delete, .char("s"): .change]) { _, added in added }

    /// Quote object completing keys after the scope prefix (i/a).
    private static let quoteObjectKeys: [Key: VimAction.TextObject.Quote] = [
        .char("\""): .double,
        .char("'"): .single,
        .char("`"): .backtick,
    ]

    /// Pair object completing keys after the scope prefix (i/a) — accepts both the opening and
    /// closing keys and the Vim aliases (b = paren, B = brace).
    private static let pairObjectKeys: [Key: VimAction.TextObject.Pair] = [
        .char("("): .paren, .char(")"): .paren, .char("b"): .paren,
        .char("["): .bracket, .char("]"): .bracket,
        .char("{"): .brace, .char("}"): .brace, .char("B"): .brace,
        .char("<"): .angle, .char(">"): .angle,
    ]

    /// Normal-only Ctrl combos → completing actions, made from the count. The escape combo exception set (`mappedComboKeys`) is
    /// derived from this table's keys, so adding a mapping keeps the exception in sync automatically.
    private static let normalCtrlCombos: [Key: @Sendable (Int) -> VimAction] = [
        .char("d", [.control]): { .scroll(.halfPage, forward: true, count: min($0, maxScrollCount)) },
        .char("u", [.control]): { .scroll(.halfPage, forward: false, count: min($0, maxScrollCount)) },
        .char("f", [.control]): { .scroll(.fullPage, forward: true, count: min($0, maxScrollCount)) },
        .char("b", [.control]): { .scroll(.fullPage, forward: false, count: min($0, maxScrollCount)) },
        .char("r", [.control]): { .redo(count: $0) },
    ]

    /// Mapped combo keys excluded from the escape combo check — the single source is the table above.
    /// (Ctrl-[ is normalized at the entry of handle(), so it never reaches the escape check in the first place.)
    private static let mappedComboKeys: Set<Key> = Set(normalCtrlCombos.keys)

    /// Motions that complete with a single key and no pending state. Matching uses `Key`'s Hashable, so
    /// keys with modifiers (Ctrl+h, etc.) naturally do not match.
    private static let singleKeyMotions: [Key: Motion] = [
        .char("h"): .charLeft,
        .char("l"): .charRight,
        .char("j"): .lineDown,
        .char("k"): .lineUp,
        .char("w"): .wordForward,
        .char("b"): .wordBackward,
        .char("e"): .wordEndForward,
        .char("0"): .lineStart,
        .char("^"): .lineFirstNonBlank,
        .char("$"): .lineEnd,
        .char("G"): .documentEnd,
    ]
}
