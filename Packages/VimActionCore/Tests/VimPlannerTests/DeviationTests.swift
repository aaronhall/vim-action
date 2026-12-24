import Foundation
import Testing
import VimEngine
import VimPlanner

/// The differences from Vim that no fixture can show, because Vim is what they differ from. The list is in
/// `Scripts/vim-fixtures.py` (`DEVIATIONS`).

private func caret(
    in text: String, at caret: Int, _ motion: Motion, column: DesiredColumn? = nil
) -> Int? {
    let input = PlannerInput(
        window: text, selection: caret..<caret, action: .move(motion, count: 1), column: column)
    guard case .plan(let plan) = Planner.plan(input) else { return nil }
    return plan.selection.lowerBound
}

@Test(arguments: ["👨‍👩‍👧", "🇫🇷", "👍🏽", "e\u{301}\u{302}"])
func aCombinedCharacterIsOneStep(character: String) {
    let text = "a\(character)b"
    let after = 1 + character.utf16.count
    #expect(caret(in: text, at: 1, .charRight) == after)
    #expect(caret(in: text, at: after, .charLeft) == 1)
}

@Test
func aCaretInsideACharacterStandsOnIt() {
    #expect(caret(in: "a👍b", at: 2, .charRight) == 3)
}

@Test(arguments: ["\n", "\r\n", "\r", "\u{2028}", "\u{2029}"])
func everyKindOfLineBreakEndsALine(lineBreak: String) {
    let text = "ab\(lineBreak)cd"
    let second = 2 + lineBreak.utf16.count
    #expect(caret(in: text, at: 0, .lineEnd) == 1)
    #expect(caret(in: text, at: 0, .lineDown) == second)
    #expect(caret(in: text, at: second, .lineStart) == second)
}

@Test
func aStringContinuedWithABackslashCanPairBracketsUnlikeVim() {
    // Vim refuses `di(` here: it counts the line's odd quote by where the search began.
    let text = "(x\"\")\"\\"
    let input = PlannerInput(
        window: text, selection: 1..<1,
        action: .edit(.delete, .textObject(.pair(.paren, .inner))))
    #expect(Planner.plan(input) == .plan(EditPlan(selection: 1..<4, steps: [.cut])))
}

@Test
func columnsCountCharactersNotCells() {
    // In Vim the second character of the lower line starts in the third cell.
    #expect(caret(in: "abc\n日本語", at: 2, .lineDown) == 6)
    #expect(caret(in: "a\tb\ncdefghijk", at: 2, .lineDown) == 6)
}

@Test
func plannerSourcesHaveNoMacOSImports() throws {
    let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/VimPlanner")
    let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
    #expect(!files.isEmpty)
    for file in files {
        let imports = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n")
            .filter { $0.hasPrefix("import ") }
        #expect(imports.allSatisfy { $0 == "import VimEngine" }, "\(file.lastPathComponent): \(imports)")
    }
}
