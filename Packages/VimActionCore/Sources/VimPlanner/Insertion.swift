/// `o`, `O`, `p` and `P`.
///
/// A new line is assumed to add one unit, a line feed.
extension TextWindow {
    func planOpenLine(above: Bool, from cursor: Int) throws -> PlanResult {
        let position = offset(try above ? lineStart(cursor) : lineEnd(cursor))
        return .plan(
            EditPlan(
                selection: position..<position, steps: [.newLine], caret: above ? position : nil))
    }

    func planPaste(_ clipboard: Clipboard, before: Bool, count: Int, from cursor: Int) throws
        -> PlanResult
    {
        if clipboard.text.isEmpty {
            let position = offset(cursor)
            return .plan(EditPlan(selection: position..<position))
        }
        return try clipboard.isLinewise
            ? planLinePaste(clipboard.text, before: before, count: count, from: cursor)
            : planCharacterPaste(clipboard.text, before: before, count: count, from: cursor)
    }

    private func planCharacterPaste(_ text: String, before: Bool, count: Int, from cursor: Int) throws
        -> PlanResult
    {
        // `p` goes after the character under the cursor, if the line has one.
        let position = try before || isLineEnd(cursor) ? cursor : cursor + 1
        let start = offset(position)
        // The cursor ends on the last character pasted, or on the first if that was more than one line.
        var caret = start + count * text.utf16.count - text.last!.utf16.count
        if text.contains(where: Self.isLineBreak) {
            caret = start
            // It can't rest on the end of the line it pasted a break onto.
            if Self.isLineBreak(text.first!), try !isLineStart(position) {
                caret = offset(position - 1)
            }
        }
        return .plan(
            EditPlan(
                selection: start..<start, steps: Array(repeating: .paste, count: count), caret: caret))
    }

    /// Whole lines go above or below the cursor's line. The clipboard may or may not end in a line break,
    /// and so may the text.
    private func planLinePaste(_ text: String, before: Bool, count: Int, from cursor: Int) throws
        -> PlanResult
    {
        let isTerminated = Self.isLineBreak(text.last!)
        let position: Int
        var steps: [EditPlan.Step]
        // Where the first pasted line starts, after the steps.
        let line: Int

        if before {
            position = try lineStart(cursor)
            line = offset(position)
            let copy: [EditPlan.Step] = isTerminated ? [.paste] : [.paste, .newLine]
            steps = Array([[EditPlan.Step]](repeating: copy, count: count).joined())
        } else if isTerminated, let next = try nextLineStart(cursor) {
            position = next
            line = offset(position)
            steps = Array(repeating: .paste, count: count)
        } else {
            // From the end of this line, each copy needs a line break before it.
            position = try lineEnd(cursor)
            line = offset(position) + 1
            if isTerminated {
                // Only the first one: the others follow the break that the copy before brought, and the
                // last copy's break is one too many.
                steps = [.newLine] + Array(repeating: .paste, count: count) + [.deleteBackward]
            } else {
                steps = Array([[EditPlan.Step]](repeating: [.newLine, .paste], count: count).joined())
            }
        }

        let start = offset(position)
        return .plan(
            EditPlan(selection: start..<start, steps: steps, caret: line + Self.indentation(of: text)))
    }

    /// How far into the first line of `text` its first non-blank is, or its last blank if it has no other.
    private static func indentation(of text: String) -> Int {
        let line = text.prefix { !isLineBreak($0) }
        let blanks = line.prefix(while: isBlank).count
        return blanks == line.count ? max(blanks - 1, 0) : blanks
    }
}
