import Testing
import VimEngine
import VimPlanner

/// A window of the text as macOS would hand it out: a UTF-16 range, which may cut a character in half.
private func window(_ input: PlannerInput, from start: Int, to end: Int) -> PlannerInput {
    var smaller = input
    let units = Array(input.window.utf16)
    smaller.window = String(decoding: units[start..<end], as: UTF16.self)
    smaller.windowStart = start
    smaller.totalLength = units.count
    return smaller
}

/// Every window around the caret gives the full text's answer or asks for more. It never gives another.
private func differences(for input: PlannerInput, of name: String) -> [String] {
    let whole = Planner.plan(input)
    let length = input.window.utf16.count
    var failures: [String] = []
    for start in 0...input.selection.lowerBound {
        for end in input.selection.lowerBound...length {
            let result = Planner.plan(window(input, from: start, to: end))
            if result != whole, result != .needsMoreText {
                failures.append("\(name), window \(start)..<\(end): \(result) for \(whole)")
            }
        }
    }
    return failures
}

@Test
func smallerWindowsNeverChangeTheAnswer() throws {
    // Every seventh fixture: enough to meet each command at many places, and still quick.
    let sample = try fixtures().enumerated().filter { $0.offset % 7 == 0 }.map(\.element)
    let failures = try sample.flatMap {
        differences(for: try $0.plannerInput(), of: $0.testDescription)
    }
    #expect(failures.isEmpty, "\(failures.prefix(20).joined(separator: "\n"))")
}

/// Text whose characters a window edge can cut apart.
@Test(arguments: [
    "ab 👨‍👩‍👧 cd\ne\u{301}f 🇫🇷🇩🇪 g",
    "👍🏽👍🏽 x\r\ny 한\u{1100}\u{1161}\u{11A8} z",
    "क्षत्रिय x\n\u{600}1 a",
])
func splitCharactersNeverChangeTheAnswer(text: String) {
    let boundaries = text.indices.map { text.utf16.distance(from: text.startIndex, to: $0) }
    let motions: [Motion] = Motion.allCases
    var failures: [String] = []
    for caret in boundaries + [text.utf16.count] {
        for motion in motions {
            let input = PlannerInput(
                window: text, selection: caret..<caret, action: .move(motion, count: 2))
            failures += differences(for: input, of: "\(motion) at \(caret)")
        }
    }
    #expect(failures.isEmpty, "\(failures.prefix(20).joined(separator: "\n"))")
}

@Test
func windowThatEndsAtTheAnswerAsksForMore() {
    // The word at the caret may go on past the window.
    let input = PlannerInput(
        window: "foo ba", totalLength: 20, selection: 4..<4, action: .move(.wordEndForward, count: 1))
    #expect(Planner.plan(input) == .needsMoreText)
}

@Test
func windowThatDoesNotHoldTheCaretAsksForMore() {
    let input = PlannerInput(
        window: "foo", windowStart: 10, totalLength: 20, selection: 2..<2,
        action: .move(.charRight, count: 1))
    #expect(Planner.plan(input) == .needsMoreText)
}
