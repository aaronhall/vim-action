/// Thrown when the answer depends on text outside the window.
struct NeedsMoreText: Error {}

/// The window as a list of characters, addressed by position.
///
/// A position is an index of a character, or one past the last. A line's end position, on its line break
/// or at the end of the text, is where Vim has the line's closing NUL, so Vim's rules carry over directly.
///
/// Every read goes through `character(at:)` or `position(before:)`, which throw instead of answering from
/// beyond what the window shows for certain. That is what keeps the planner from guessing at an edge.
struct TextWindow {
    private let characters: [Character]
    /// The UTF-16 offset of each position in the whole text.
    private let offsets: [Int]
    /// The first and last positions whose place between characters is certain.
    private let lower: Int
    private let upper: Int
    private let totalLength: Int

    init(_ input: PlannerInput) throws {
        let characters = Array(input.window)
        var offsets = [input.windowStart]
        offsets.reserveCapacity(characters.count + 1)
        for character in characters {
            offsets.append(offsets[offsets.count - 1] + character.utf16.count)
        }
        let end = offsets[characters.count]
        guard input.windowStart >= 0, end <= input.totalLength else { throw NeedsMoreText() }

        // Where the window cuts the text, its outermost characters may be parts of longer ones: half a
        // surrogate pair, a letter without its accent, half a flag. Trust only what lies inside a
        // character that can't be such a part.
        var lower = 0
        if input.windowStart > 0 {
            guard let first = characters.firstIndex(where: Self.isSurelyWhole) else {
                throw NeedsMoreText()
            }
            lower = first + 1
        }
        var upper = characters.count
        if end < input.totalLength {
            guard let last = characters.lastIndex(where: Self.isSurelyWhole) else {
                throw NeedsMoreText()
            }
            upper = last
        }
        guard lower <= upper else { throw NeedsMoreText() }

        self.characters = characters
        self.offsets = offsets
        self.lower = lower
        self.upper = upper
        self.totalLength = input.totalLength
    }

    private static func isSurelyWhole(_ character: Character) -> Bool {
        if character == "\r\n" { return true }
        let scalars = character.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first else { return false }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return false
        default: break
        }
        // The replacement character is what half a surrogate pair turns into.
        return scalar != "\u{200D}" && scalar != "\u{FFFD}" && !scalar.properties.isGraphemeExtend
            && !(0x1F1E6...0x1F1FF).contains(scalar.value)
    }

    // MARK: Reading

    /// The character at a position, or `nil` at the end of the text.
    func character(at position: Int) throws -> Character? {
        guard position >= lower else { throw NeedsMoreText() }
        if position < upper { return characters[position] }
        // At or past the trusted end: only the real end of the text is known.
        guard upper == characters.count, offsets[upper] == totalLength else { throw NeedsMoreText() }
        return nil
    }

    /// The position before this one, or `nil` at the start of the text.
    func position(before position: Int) throws -> Int? {
        if position > lower { return position - 1 }
        guard position == 0 else { throw NeedsMoreText() }
        return nil
    }

    func offset(_ position: Int) -> Int { offsets[position] }

    /// The position of the character that contains this offset.
    func position(containing offset: Int) throws -> Int {
        guard offset >= offsets[lower], offset <= offsets[upper] else { throw NeedsMoreText() }
        var low = lower
        var high = upper
        while low < high {
            let middle = (low + high + 1) / 2
            if offsets[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
