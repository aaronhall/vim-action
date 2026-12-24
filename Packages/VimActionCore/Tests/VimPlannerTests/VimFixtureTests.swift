import Testing
import VimEngine
import VimPlanner

/// Every fixture, planned and carried out on a fake text field, against what Vim did. The differences
/// allowed here are the ones listed in `Scripts/vim-fixtures.py` (`DEVIATIONS`).
@Test
func plansDoWhatVimDoes() throws {
    let all = try fixtures()
    var failures: [String] = []
    for fixture in all {
        if let failure = try difference(from: fixture) {
            failures.append("\(fixture.testDescription): \(failure)")
        }
    }
    #expect(!all.isEmpty)
    #expect(
        failures.isEmpty,
        "\(failures.count) of \(all.count) differ:\n\(failures.prefix(30).joined(separator: "\n"))")
}

private func difference(from fixture: Fixture) throws -> String? {
    let result = Planner.plan(try fixture.plannerInput())
    if fixture.refused == true {
        return result == .nothingToDo ? nil : "Vim refuses, got \(result)"
    }
    guard case .plan(let plan) = result else { return "got \(result)" }

    var field = FakeField(fixture.input, caret: fixture.at, clipboard: fixture.clipboard)
    field.apply(plan)
    let text = fixture.text ?? fixture.input
    if !field.violations.isEmpty { return "\(field.violations) in \(plan)" }
    if field.text != text { return "text \(field.text.debugDescription) for \(text.debugDescription)" }
    if field.selection != fixture.to!..<fixture.to! {
        return "caret \(field.selection) for \(fixture.to!) in \(plan)"
    }
    if let wants = fixture.wants?.value, plan.column != wants {
        return "column \(String(describing: plan.column)) for \(wants)"
    }
    if fixture.clipboard != nil, field.clipboard != fixture.clipboard {
        return "pasting changed the clipboard"
    }
    if fixture.clipboard == nil, let failure = registerDifference(plan, field, from: fixture) {
        return failure
    }
    return nil
}

private func registerDifference(
    _ plan: EditPlan, _ field: FakeField, from fixture: Fixture
) -> String? {
    let wrote = plan.steps.contains(.cut) || plan.steps.contains(.copy)
    let isChange = fixture.keys.contains { "cCsS".contains($0) }
    guard let register = fixture.register else {
        return wrote ? "wrote the clipboard, Vim left its register alone" : nil
    }
    let lines = fixture.lines == true
    guard wrote else {
        // "empty-register": there is no text to take, not even a newline.
        let emptyLine = register == "\n" && lines && (isChange || fixture.input.isEmpty)
        return register.isEmpty || emptyLine
            ? nil : "left the clipboard alone, Vim has \(register.debugDescription)"
    }
    if plan.isLinewise != lines { return "isLinewise \(plan.isLinewise), Vim says \(lines)" }
    let clipboard = field.clipboard ?? ""
    if clipboard == register { return nil }
    // "register-newline".
    let rest = Array(fixture.input.utf16)[plan.selection.upperBound...]
    let atLineEnd = rest.isEmpty || (isChange && rest.first == 0x0A)
    if lines, atLineEnd, clipboard + "\n" == register { return nil }
    return "clipboard \(clipboard.debugDescription) for \(register.debugDescription)"
}
