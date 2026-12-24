import VimEngine

/// Where a motion leads.
struct Target {
    var position: Int
    /// Whether an operator takes the character at the far end too.
    var inclusive = false
    var column: DesiredColumn?
}

extension TextWindow {
    /// Where `motion` leads from `cursor`, or `nil` if Vim refuses it there.
    ///
    /// Vim is more lenient after an operator than on its own (`dh` at a line's start is no error, `h` is),
    /// hence `forOperator`.
    func target(
        of motion: Motion, count: Int, from cursor: Int, column: DesiredColumn?, forOperator: Bool
    ) throws -> Target? {
        switch motion {
        case .charLeft:
            var position = cursor
            for _ in 0..<count {
                if try isLineStart(position) { break }
                position -= 1
            }
            if position == cursor, !forOperator { return nil }
            return Target(position: position)

        case .charRight:
            var position = cursor
            var inclusive = false
            for step in 0..<count {
                // The last character of the line is as far as the cursor goes.
                let onLineEnd = try isLineEnd(position)
                let stuck = try onLineEnd || isLineEnd(position + 1)
                guard stuck else {
                    position += 1
                    continue
                }
                if forOperator {
                    // ...but an operator takes that character too.
                    inclusive = try !isEmptyLine(at: position)
                } else if step == 0 {
                    return nil
                }
                break
            }
            return Target(position: position, inclusive: inclusive)

        case .lineStart:
            return Target(position: try lineStart(cursor))

        case .lineFirstNonBlank:
            return Target(position: try firstNonBlank(cursor, onCharacter: true))

        case .lineEnd:
            guard let line = try line(count - 1, linesFrom: cursor, forward: true) else { return nil }
            let end = try lineEnd(line)
            return Target(position: try onCharacter(end), inclusive: true, column: .lineEnd)

        case .lineUp, .lineDown:
            guard let line = try line(count, linesFrom: cursor, forward: motion == .lineDown) else {
                return nil
            }
            let desired: DesiredColumn
            if let column {
                desired = column
            } else {
                desired = .at(try cursor - lineStart(cursor))
            }
            return Target(position: try position(in: line, column: desired), column: desired)

        case .documentStart:
            var line = try lineStart(cursor)
            while let previous = try previousLineStart(line) { line = previous }
            return Target(position: try firstNonBlank(line, onCharacter: true))

        case .documentEnd:
            var line = try lineStart(cursor)
            while let next = try nextLineStart(line) { line = next }
            return Target(position: try firstNonBlank(line, onCharacter: true))

        case .wordForward:
            let (end, failed) = try wordForward(from: cursor, count: count, forOperator: forOperator)
            if failed, !forOperator, try onCharacter(end) == cursor { return nil }
            return try wordTarget(end, from: cursor, inclusive: false)

        case .wordEndForward:
            let (end, failed) = try wordEnd(from: cursor, count: count, stopAtCursor: false)
            if failed, !forOperator, try onCharacter(end) == cursor { return nil }
            return try wordTarget(end, from: cursor, inclusive: true)

        case .wordBackward:
            let (start, failed) = try wordBackward(from: cursor, count: count)
            if failed, forOperator || start == cursor { return nil }
            return Target(position: start)

        // The three that only ever move, for `a`, `A` and `I`.
        case .charRightForAppend:
            return Target(position: try isLineEnd(cursor) ? cursor : cursor + 1)
        case .lineEndForAppend:
            return Target(position: try lineEnd(cursor))
        case .lineFirstNonBlankForInsert:
            return Target(position: try firstNonBlank(cursor, onCharacter: false))
        }
    }

    /// The line `count` lines below or above the one holding `position`, stopping at the last or first.
    /// `nil` if there is none to go to.
    func line(_ count: Int, linesFrom position: Int, forward: Bool) throws -> Int? {
        var line = try lineStart(position)
        for step in 0..<count {
            guard let next = try forward ? nextLineStart(line) : previousLineStart(line) else {
                return step == 0 ? nil : line
            }
            line = next
        }
        return line
    }

    /// The position of the character in a column of a line, or of its last character if it is shorter.
    private func position(in line: Int, column: DesiredColumn) throws -> Int {
        var position = line
        var remaining: Int
        switch column {
        case .at(let index): remaining = index
        case .lineEnd: remaining = .max
        }
        while remaining > 0 {
            let onEnd = try isLineEnd(position)
            if try onEnd || isLineEnd(position + 1) { break }
            position += 1
            remaining -= 1
        }
        return position
    }

    /// Vim's cursor can't rest on a line's end. A word motion that went forward onto one steps back and
    /// takes that last character.
    private func wordTarget(_ end: Int, from cursor: Int, inclusive: Bool) throws -> Target {
        if end > cursor, try isLineEnd(end), try !isLineStart(end) {
            return Target(position: end - 1, inclusive: true)
        }
        return Target(position: end, inclusive: inclusive)
    }

    func planMove(
        _ motion: Motion, count: Int, from cursor: Int, column: DesiredColumn?
    ) throws -> PlanResult {
        guard
            let target = try target(
                of: motion, count: count, from: cursor, column: column, forOperator: false)
        else { return .nothingToDo }
        // `a`, `A` and `I` leave the caret where typing will go, which may be the line's end.
        let position: Int
        switch motion {
        case .charRightForAppend, .lineEndForAppend, .lineFirstNonBlankForInsert:
            position = target.position
        default:
            position = try onCharacter(target.position)
        }
        let offset = offset(position)
        return .plan(EditPlan(selection: offset..<offset, column: target.column))
    }
}
