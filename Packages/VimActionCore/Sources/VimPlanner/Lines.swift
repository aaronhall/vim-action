/// Vim's view of the text: lines, blanks, word classes and single steps through them.
extension TextWindow {
    static func isLineBreak(_ character: Character) -> Bool {
        switch character {
        case "\n", "\r\n", "\r", "\u{2028}", "\u{2029}": return true
        default: return false
        }
    }

    /// Vim's white space: a space or a tab.
    static func isBlank(_ character: Character) -> Bool { character == " " || character == "\t" }

    /// Whether a position is on a line's break or at the end of the text: Vim's NUL.
    func isLineEnd(_ position: Int) throws -> Bool {
        guard let character = try character(at: position) else { return true }
        return Self.isLineBreak(character)
    }

    func isBlank(at position: Int) throws -> Bool {
        guard let character = try character(at: position) else { return false }
        return Self.isBlank(character)
    }

    func isLineStart(_ position: Int) throws -> Bool {
        guard let previous = try self.position(before: position) else { return true }
        return Self.isLineBreak(try character(at: previous)!)
    }

    func isEmptyLine(at position: Int) throws -> Bool {
        let start = try isLineStart(position)
        let end = try isLineEnd(position)
        return start && end
    }

    func lineStart(_ position: Int) throws -> Int {
        var position = position
        while try !isLineStart(position) { position -= 1 }
        return position
    }

    func lineEnd(_ position: Int) throws -> Int {
        var position = position
        while try !isLineEnd(position) { position += 1 }
        return position
    }

    /// The start of the next line, or `nil` on the last one.
    func nextLineStart(_ position: Int) throws -> Int? {
        let end = try lineEnd(position)
        return try character(at: end) == nil ? nil : end + 1
    }

    /// The start of the previous line, or `nil` on the first one.
    func previousLineStart(_ position: Int) throws -> Int? {
        let start = try lineStart(position)
        guard let previousEnd = try self.position(before: start) else { return nil }
        return try lineStart(previousEnd)
    }

    /// Where Vim's cursor is for a caret here, or where it ends up: on a character, unless the line is
    /// empty.
    func onCharacter(_ position: Int) throws -> Int {
        let end = try isLineEnd(position)
        guard end, try !isLineStart(position) else { return position }
        return position - 1
    }

    func cursor(at offset: Int) throws -> Int {
        try onCharacter(try position(containing: offset))
    }

    /// The first character of the line that isn't blank. On a line of only blanks, the last one when
    /// `onCharacter`, and otherwise the line's end.
    func firstNonBlank(_ position: Int, onCharacter: Bool) throws -> Int {
        var position = try lineStart(position)
        while try isBlank(at: position) {
            if onCharacter, try isLineEnd(position + 1) { break }
            position += 1
        }
        return position
    }

    // MARK: Words

    /// Vim's `cls()`: 0 for blanks and line ends, then a number for each kind of word character, so that a
    /// word is a run of one number.
    func wordClass(_ position: Int) throws -> Int {
        guard let character = try character(at: position), !Self.isLineBreak(character),
            !Self.isBlank(character)
        else { return 0 }
        return VimCharacterClasses.wordClass(of: character)
    }

    /// Vim's `inc()`: one step forward, counting each line's end as a position. `nil` at the end of the
    /// text.
    func stepForward(_ position: Int) throws -> (position: Int, crossedLine: Bool, reachedLineEnd: Bool)?
    {
        if try !isLineEnd(position) {
            let end = try isLineEnd(position + 1)
            return (position + 1, false, end)
        }
        guard try character(at: position) != nil else { return nil }
        return (position + 1, true, false)
    }

    /// Vim's `dec()`. `nil` at the start of the text.
    func stepBackward(_ position: Int) throws -> Int? {
        try self.position(before: position)
    }
}
