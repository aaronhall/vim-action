import VimEngine

/// Text objects, following `textobject.c` in Vim. Each returns what an operator takes, or `nil` if Vim
/// refuses.
extension TextWindow {
    func span(of object: VimAction.TextObject, from cursor: Int) throws -> Span? {
        switch object {
        case .word(let scope):
            return try wordSpan(from: cursor, around: scope == .around)
        case .quote(let quote, let scope):
            let character: Character
            switch quote {
            case .double: character = "\""
            case .single: character = "'"
            case .backtick: character = "`"
            }
            return try quoteSpan(character, from: cursor, around: scope == .around)
        case .pair(let pair, let scope):
            let open: Character
            let close: Character
            switch pair {
            case .paren: (open, close) = ("(", ")")
            case .bracket: (open, close) = ("[", "]")
            case .brace: (open, close) = ("{", "}")
            case .angle: (open, close) = ("<", ">")
            }
            return try blockSpan(open, close, from: cursor, around: scope == .around)
        }
    }

    // MARK: Words

    /// `iw` and `aw`: `current_word()`.
    private func wordSpan(from cursor: Int, around: Bool) throws -> Span? {
        var start = try runStart(cursor)
        var end: Int
        var trailingBlanksWanted = false
        if try (wordClass(start) == 0) == around {
            let (last, failed) = try wordEnd(
                from: start, count: 1, stopAtCursor: true, stopAtEmptyLine: true)
            if failed { return nil }
            end = last
        } else {
            (end, _) = try wordForward(from: start, count: 1, forOperator: true)
            end = try isLineStart(end) ? previousCharacter(end) : end - 1
            trailingBlanksWanted = around
        }
        // `aw` that found no blanks after the word takes those before it, unless they are the indent.
        if try trailingBlanksWanted && wordClass(end) != 0, try !isLineStart(start) {
            let blanks = try runStart(start - 1)
            if try wordClass(blanks) == 0, try !isLineStart(blanks) { start = blanks }
        }
        return Span(from: start, to: end, inclusive: true)
    }

    /// Where the run of one word class holding `position` begins on its line: `back_in_line()`.
    private func runStart(_ position: Int) throws -> Int {
        var position = position
        let runClass = try wordClass(position)
        while try !isLineStart(position), try wordClass(position - 1) == runClass { position -= 1 }
        return position
    }

    // MARK: Quotes

    /// `i"`, `a'` and the like, within one line: `current_quote()`.
    private func quoteSpan(_ quote: Character, from cursor: Int, around: Bool) throws -> Span? {
        var open: Int
        var close: Int
        if try character(at: cursor) == quote {
            // It may open or close a string: pair them up from the start of the line.
            var from = try lineStart(cursor)
            while true {
                guard let next = try nextQuote(quote, from: from, escapes: false), next <= cursor,
                    let after = try nextQuote(quote, from: next + 1, escapes: true)
                else { return nil }
                (open, close) = (next, after)
                if cursor <= close { break }
                from = close + 1
            }
        } else {
            open = try previousQuote(quote, before: cursor)
            if try character(at: open) != quote {
                guard let next = try nextQuote(quote, from: open, escapes: false) else { return nil }
                open = next
            }
            guard let after = try nextQuote(quote, from: open + 1, escapes: true) else { return nil }
            close = after
        }

        guard around else { return Span(from: open + 1, to: close) }
        // The blanks after the string, or else those before it.
        if try isBlank(at: close + 1) {
            while try isBlank(at: close + 1) { close += 1 }
        } else {
            while try !isLineStart(open), try isBlank(at: open - 1) { open -= 1 }
        }
        return Span(from: open, to: close + 1)
    }

    private func nextQuote(_ quote: Character, from: Int, escapes: Bool) throws -> Int? {
        var position = from
        while try !isLineEnd(position) {
            let character = try character(at: position)
            if escapes, character == "\\" {
                position += 1
                if try isLineEnd(position) { return nil }
            } else if character == quote {
                return position
            }
            position += 1
        }
        return nil
    }

    /// The closest unescaped quote before `position`, or the start of the line if there is none.
    private func previousQuote(_ quote: Character, before: Int) throws -> Int {
        var position = before
        while try !isLineStart(position) {
            position -= 1
            let escapes = try backslashes(before: position)
            if escapes % 2 == 1 {
                position -= escapes
            } else if try character(at: position) == quote {
                break
            }
        }
        return position
    }

    private func backslashes(before position: Int) throws -> Int {
        var count = 0
        while try !isLineStart(position - count), try character(at: position - count - 1) == "\\" {
            count += 1
        }
        return count
    }

    // MARK: Brackets

    /// `i(`, `a{` and the like, across lines: `current_block()`.
    private func blockSpan(
        _ open: Character, _ close: Character, from cursor: Int, around: Bool
    ) throws -> Span? {
        var position = cursor
        // In the indent before a `{`, start from the text.
        if open == "{" {
            while try isIndent(position), let next = try stepForward(position) {
                position = next.position
                if next.crossedLine || next.reachedLineEnd { break }
            }
        }
        if try character(at: position) == open { position += 1 }

        // The block around the cursor, or else the next one. Vim looks for where it opens without regard
        // to quotes, and for where it closes with them.
        guard
            let start = try unclosed(open, against: close, before: position)
                ?? unopened(open, against: close, after: position, seeingQuotes: false),
            let end = try unopened(close, against: open, after: start, seeingQuotes: true)
        else { return nil }
        if around { return Span(from: start, to: end, inclusive: true) }

        let first = try following(start)
        var startsLine = try isLineStart(end)
        var last = try previousCharacter(end)
        // A closing bracket with only the indent before it: the block ends with the line before.
        while try isIndent(last) {
            startsLine = true
            guard try stepBackward(last) != nil else { break }
            last = try previousCharacter(last)
            // It came to an empty line.
            if try isLineEnd(last) { break }
        }
        if startsLine { return Span(from: first, to: try following(last)) }
        if first <= last { return Span(from: first, to: last, inclusive: true) }
        return Span(from: first, to: first)
    }

    /// Whether a position is on a blank with only blanks before it.
    private func isIndent(_ position: Int) throws -> Bool {
        guard try isBlank(at: position) else { return false }
        var earlier = position
        while try !isLineStart(earlier) {
            earlier -= 1
            if try !isBlank(at: earlier) { return false }
        }
        return true
    }

    /// One step forward, passing over the end of a line that isn't empty: `incl()`.
    private func following(_ position: Int) throws -> Int {
        guard let next = try stepForward(position) else { return position }
        if next.reachedLineEnd, let after = try stepForward(next.position) { return after.position }
        return next.position
    }

    /// One step back, passing over the end of a line that isn't empty: `decl()`.
    private func previousCharacter(_ position: Int) throws -> Int {
        guard let previous = try stepBackward(position) else { return position }
        if try isLineEnd(previous), try !isLineStart(previous) { return previous - 1 }
        return previous
    }

    // Both searches are `findmatchlimit()`. As there, a bracket after an odd number of backslashes
    // doesn't count.

    /// The closest `open` before `position` that no `close` pairs with.
    private func unclosed(_ open: Character, against close: Character, before: Int) throws -> Int? {
        var position = before
        var depth = 0
        while let previous = try stepBackward(position) {
            position = previous
            if try isLineEnd(position) { continue }
            let character = try character(at: position)
            guard character == open || character == close,
                try backslashes(before: position) % 2 == 0
            else { continue }
            if character == close {
                depth += 1
            } else if depth == 0 {
                return position
            } else {
                depth -= 1
            }
        }
        return nil
    }

    /// The first `target` after `from` that no `nesting` pairs with.
    ///
    /// With `seeingQuotes`, it steps over `'x'`, and on a line whose double quotes pair up, a bracket
    /// inside a string doesn't count. A search that starts inside a string takes only brackets inside
    /// strings, until the next line. A backslash at the end of a line carries all of that on to the
    /// next, whose quotes then count even if they don't pair up (`continuedState`).
    private func unopened(
        _ target: Character, against nesting: Character, after from: Int, seeingQuotes: Bool
    ) throws -> Int? {
        var position = from
        var depth = 0
        var isFirstLine = true
        var line: QuoteState?
        var previous: QuoteState?
        while let next = try stepForward(position) {
            position = next.position
            if next.crossedLine { (previous, line) = (line, nil) }

            var state: QuoteState
            if let line {
                state = line
            } else if !seeingQuotes {
                state = QuoteState(counts: false, inside: false, startedInside: false)
            } else {
                state = try quoteState(at: position, isFirstLine: isFirstLine && !next.crossedLine)
                if let previous, next.crossedLine, try endsInBackslash(position - 1) {
                    state = continuedState(state, after: previous)
                }
            }
            isFirstLine = false
            defer { line = state }

            if try isLineEnd(position) { continue }
            let character = try character(at: position)
            if character == "\"" {
                if try state.counts && backslashes(before: position) % 2 == 0 { state.inside.toggle() }
                continue
            }
            if seeingQuotes, character == "'", let last = try endOfCharacterLiteral(position) {
                position = last
                continue
            }
            guard character == target || character == nesting, state.inside == state.startedInside,
                try backslashes(before: position) % 2 == 0
            else { continue }
            if character == nesting {
                depth += 1
            } else if depth == 0 {
                return position
            } else {
                depth -= 1
            }
        }
        return nil
    }

    /// Where a bracket search stands with the double quotes of the line it is on.
    private struct QuoteState {
        /// Whether the line has an even number of quotes, so that they count.
        var counts: Bool
        var inside: Bool
        /// Whether the search began inside a string on this line.
        var startedInside: Bool
    }

    /// The state at the start of a line that a backslash has carried a string on to. A search that
    /// didn't start inside one takes an odd number of quotes to mean that the line begins inside it.
    private func continuedState(_ line: QuoteState, after previous: QuoteState) -> QuoteState {
        QuoteState(
            counts: true, inside: !line.counts && !previous.startedInside,
            startedInside: previous.startedInside)
    }

    private func endsInBackslash(_ lineEnd: Int) throws -> Bool {
        try !isLineStart(lineEnd) && character(at: lineEnd - 1) == "\\"
    }

    private func quoteState(at position: Int, isFirstLine: Bool) throws -> QuoteState {
        var current = try lineStart(position)
        var quotes = 0
        var oddBefore = false
        while try !isLineEnd(current) {
            if current == position { oddBefore = quotes % 2 == 1 }
            let character = try character(at: current)
            // A `'"'` is a character, not the start of a string.
            if character == "\"",
                try isLineStart(current) || self.character(at: current - 1) != "'"
                    || self.character(at: current + 1) != "'"
            {
                quotes += 1
            }
            if character == "\\", try !isLineEnd(current + 1) { current += 1 }
            current += 1
        }
        let counts = quotes % 2 == 0
        let inside = counts && isFirstLine && oddBefore
        return QuoteState(counts: counts, inside: inside, startedInside: inside)
    }

    /// The closing quote of the `'x'` or `'\x'` that starts here, if one does.
    private func endOfCharacterLiteral(_ position: Int) throws -> Int? {
        guard try !isLineEnd(position + 1) else { return nil }
        if try character(at: position + 1) == "\\", try !isLineEnd(position + 2),
            try character(at: position + 3) == "'"
        {
            return position + 3
        }
        if try !isLineEnd(position + 2), try character(at: position + 2) == "'" { return position + 2 }
        return nil
    }
}
