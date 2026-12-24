import Foundation
import Testing
import VimEngine
import VimPlanner

/// One command run through real Vim by `Scripts/vim-fixtures.py`: what was there and what Vim did.
struct Fixture: Decodable, CustomTestStringConvertible {
    var input = ""
    var at: Int
    var keys: String
    var clipboard: String?
    var linewise: Bool?
    var column: Column?
    /// The text afterwards, if it changed.
    var text: String?
    /// The caret afterwards, unless Vim refused.
    var to: Int?
    var refused: Bool?
    /// What Vim put in its register, if anything.
    var register: String?
    var lines: Bool?
    var wants: Column?

    private enum CodingKeys: String, CodingKey {
        case at, keys, clipboard, linewise, column, text, to, refused, register, lines, wants
    }

    var testDescription: String { "\(input.debugDescription) at \(at): \(keys)" }

    /// A column, or `"end"` for the end of every line.
    struct Column: Decodable {
        var value: DesiredColumn

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let index = try? container.decode(Int.self) {
                value = .at(index)
            } else {
                value = .lineEnd
            }
        }
    }
}

private struct FixtureGroup: Decodable {
    var input: String
    var cases: [Fixture]
}

/// The committed fixtures, or those in `VIM_PLANNER_FIXTURES` when set (for random cases).
func fixtures(named name: String? = nil) throws -> [Fixture] {
    let directory: URL
    if let path = ProcessInfo.processInfo.environment["VIM_PLANNER_FIXTURES"] {
        directory = URL(fileURLWithPath: path)
    } else {
        directory = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    }
    let files =
        try name.map { [directory.appendingPathComponent($0 + ".json")] }
        ?? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.path < $1.path }
    return try files.flatMap { file in
        let groups = try JSONDecoder().decode([FixtureGroup].self, from: Data(contentsOf: file))
        return groups.flatMap { group in
            group.cases.map { fixture in
                var fixture = fixture
                fixture.input = group.input
                return fixture
            }
        }
    }
}

/// What the engine makes of the keys, typed in Normal mode.
func action(for keys: String) throws -> VimAction {
    // The engine sends `I` as `^` until it can emit the motion of its own (VimEngine.swift).
    if keys == "I" { return .move(.lineFirstNonBlankForInsert, count: 1) }
    var engine = VimEngine()
    _ = engine.handle(.escape)
    var output = EngineOutput.swallow
    for character in keys {
        output = engine.handle(.char(character))
    }
    guard case .perform(let action) = output else {
        struct NotACommand: Error { var keys: String }
        throw NotACommand(keys: keys)
    }
    return action
}

extension Fixture {
    func plannerInput() throws -> PlannerInput {
        PlannerInput(
            window: input, selection: at..<at, action: try action(for: keys), column: column?.value,
            clipboard: clipboard.map { Clipboard(text: $0, isLinewise: linewise) })
    }
}

/// A text field that does what a plan says, the way an app would.
struct FakeField {
    var units: [UInt16]
    var selection: Range<Int>
    var clipboard: String?
    /// Anything a plan asked for that it never should.
    var violations: [String] = []

    init(_ text: String, caret: Int, clipboard: String? = nil) {
        units = Array(text.utf16)
        selection = caret..<caret
        self.clipboard = clipboard
    }

    var text: String { String(decoding: units, as: UTF16.self) }

    mutating func apply(_ plan: EditPlan) {
        var boundaries: Set<Int> = [0]
        var offset = 0
        for character in text {
            offset += character.utf16.count
            boundaries.insert(offset)
        }
        if !boundaries.isSuperset(of: [plan.selection.lowerBound, plan.selection.upperBound]) {
            violations.append("selection \(plan.selection) splits a character or leaves the text")
            return
        }
        selection = plan.selection
        for step in plan.steps {
            switch step {
            case .cut, .copy:
                if selection.isEmpty { violations.append("\(step) with nothing selected") }
                clipboard = String(decoding: units[selection], as: UTF16.self)
                if step == .cut { replaceSelection(with: "") }
            case .paste:
                replaceSelection(with: clipboard ?? "")
            case .newLine:
                replaceSelection(with: "\n")
            case .deleteBackward:
                if selection.isEmpty {
                    let before = String(decoding: units[..<selection.lowerBound], as: UTF16.self)
                    let length = before.last?.utf16.count ?? 0
                    selection = selection.lowerBound - length..<selection.lowerBound
                }
                replaceSelection(with: "")
            }
        }
        if let caret = plan.caret {
            selection = caret..<caret
        }
    }

    private mutating func replaceSelection(with string: String) {
        units.replaceSubrange(selection, with: string.utf16)
        let end = selection.lowerBound + string.utf16.count
        selection = end..<end
    }
}
