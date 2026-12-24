import VimEngine

/// What an operator works on, before Vim's adjustments.
struct Span {
    /// The positions at the two ends, in either order.
    var from: Int
    var to: Int
    /// Whether the character at the far end is taken too.
    var inclusive = false
    /// Whole lines.
    var linewise = false
}

/// `d`, `c` and `y`, following `do_pending_operator()` in Vim's `ops.c`.
extension TextWindow {
    func planEdit(
        _ op: VimAction.Operator, _ range: VimAction.TextRange, from cursor: Int,
        column: DesiredColumn?
    ) throws -> PlanResult {
        switch range {
        case .motion(let motion, let count):
            guard let span = try span(of: motion, count: count, for: op, from: cursor) else {
                return .nothingToDo
            }
            return try plan(op, span)

        case .linewiseMotion(let motion, let count):
            guard
                let target = try target(
                    of: motion, count: count, from: cursor, column: column, forOperator: true)
            else { return .nothingToDo }
            return try plan(op, Span(from: cursor, to: target.position, linewise: true))

        case .line(let count):
            // `3dd` is this line and the two below, and is refused on the last line.
            var last = cursor
            if count > 1 {
                guard let line = try line(count - 1, linesFrom: cursor, forward: true) else {
                    return .nothingToDo
                }
                last = line
            }
            return try plan(op, Span(from: cursor, to: last, linewise: true))

        case .textObject(let object):
            guard let span = try span(of: object, from: cursor) else { return .nothingToDo }
            return try plan(op, span)

        case .selection, .selectedLines:
            return .unsupported
        }
    }

    private func span(
        of motion: Motion, count: Int, for op: VimAction.Operator, from cursor: Int
    ) throws -> Span? {
        // `cw` on a word changes to its end, as `ce` does, but stays put on the last letter.
        if op == .change, motion == .wordForward, try !isLineEnd(cursor), try !isBlank(at: cursor) {
            let (end, _) = try wordEnd(from: cursor, count: count, stopAtCursor: true)
            var span = Span(from: cursor, to: end, inclusive: true)
            if end > cursor, try isLineEnd(end), try !isLineStart(end) { span.to -= 1 }
            return span
        }
        guard
            let target = try target(
                of: motion, count: count, from: cursor, column: nil, forOperator: true)
        else { return nil }
        return Span(from: cursor, to: target.position, inclusive: target.inclusive)
    }

    func plan(_ op: VimAction.Operator, _ span: Span) throws -> PlanResult {
        var start = min(span.from, span.to)
        var end = max(span.from, span.to)
        var inclusive = span.inclusive
        var linewise = span.linewise

        // An exclusive motion that ends at the start of a line stops at the end of the line before. If it
        // also began in the indent, it takes whole lines.
        if !linewise, !inclusive, try isLineStart(end), try spansLines(start, end) {
            end -= 1
            if try isInIndent(start) {
                linewise = true
            } else if try !isLineStart(end) {
                end -= 1
                inclusive = true
            }
        }

        // One past the last character taken. A line's own break is never part of it.
        var limit = end
        if inclusive, try !isLineEnd(end) { limit += 1 }

        // A delete over several lines that would only leave a blank line takes the lines.
        if !linewise, op == .delete, try spansLines(start, end), try isInIndent(start) {
            var rest = limit
            while try isBlank(at: rest) { rest += 1 }
            if try isLineEnd(rest) { linewise = true }
        }

        if linewise {
            return try planLines(op, start: start, end: end)
        }

        // Deleting from an empty line deletes nothing, unless there is more than one line.
        if op == .delete, try !spansLines(start, end), try isEmptyLine(at: start) { limit = start }
        start = min(start, limit)
        return try planCharacters(op, start..<limit)
    }

    /// Whether `end` is on a later line than `start`. Looks no further than the two, so that a long line
    /// doesn't have to be in the window whole.
    private func spansLines(_ start: Int, _ end: Int) throws -> Bool {
        for position in start..<end {
            if try isLineEnd(position) { return true }
        }
        return false
    }

    private func isInIndent(_ position: Int) throws -> Bool {
        var earlier = try lineStart(position)
        while earlier < position {
            if try !isBlank(at: earlier) { return false }
            earlier += 1
        }
        return true
    }

    private func planCharacters(_ op: VimAction.Operator, _ range: Range<Int>) throws -> PlanResult {
        let selection = offset(range.lowerBound)..<offset(range.upperBound)
        if range.isEmpty {
            // Vim still puts the cursor there, and `c` still types there.
            let position = op == .change ? range.lowerBound : try onCharacter(range.lowerBound)
            return .plan(EditPlan(selection: offset(position)..<offset(position)))
        }
        switch op {
        case .change:
            return .plan(EditPlan(selection: selection, steps: [.cut]))
        case .yank:
            let caret = offset(try onCharacter(range.lowerBound))
            return .plan(EditPlan(selection: selection, steps: [.copy], caret: caret))
        case .delete:
            // With the rest of the line gone, the cursor steps back onto what is now its last character.
            var caret: Int?
            if try isLineEnd(range.upperBound), try !isLineStart(range.lowerBound) {
                caret = offset(range.lowerBound - 1)
            }
            return .plan(EditPlan(selection: selection, steps: [.cut], caret: caret))
        }
    }
}
