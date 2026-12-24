import VimEngine

/// Operators on whole lines.
///
/// The last line has no line break to take along, so removing it also needs the break before it gone:
/// by cutting that when the line is empty, and otherwise with a Backspace after the cut.
extension TextWindow {
    /// The lines holding `start` and `end`, and all between.
    func planLines(_ op: VimAction.Operator, start: Int, end: Int) throws -> PlanResult {
        let first = try lineStart(start)
        let last = try lineEnd(end)
        let content = offset(first)..<offset(last)
        let isLastLine = try character(at: last) == nil
        let previousEnd = try position(before: first)

        if op == .change {
            // The lines become one empty line, where typing goes.
            return .plan(
                EditPlan(selection: content, steps: content.isEmpty ? [] : [.cut], isLinewise: true))
        }

        // What to select to copy or remove the lines, break included.
        var selection = content
        var isBreakBefore = false
        if !isLastLine {
            selection = offset(first)..<offset(last + 1)
        } else if content.isEmpty, let previousEnd {
            selection = offset(previousEnd)..<offset(first)
            isBreakBefore = true
        }

        if op == .yank {
            // The cursor goes to the start of what was taken, keeping its column.
            let caret = offset(try onCharacter(start))
            if selection.isEmpty {
                return .plan(EditPlan(selection: caret..<caret))
            }
            return .plan(
                EditPlan(selection: selection, steps: [.copy], caret: caret, isLinewise: true))
        }

        var steps: [EditPlan.Step] = selection.isEmpty ? [] : [.cut]
        // The cursor goes to the first non-blank of the line that takes this one's place.
        let caret: Int
        if !isLastLine {
            let next = last + 1
            caret = offset(first) + offset(try firstNonBlank(next, onCharacter: true)) - offset(next)
        } else if let previousEnd {
            if !isBreakBefore { steps.append(.deleteBackward) }
            caret = offset(try firstNonBlank(previousEnd, onCharacter: true))
        } else {
            caret = offset(first)
        }
        return .plan(EditPlan(selection: selection, steps: steps, caret: caret, isLinewise: true))
    }
}
