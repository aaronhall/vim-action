/// Vim's word motions, following `fwd_word()`, `end_word()` and `bck_word()` in its `search.c`.
///
/// Each returns where the cursor got to, and whether Vim counted it a failure on the way.
extension TextWindow {
    /// `w`. After an operator, the last word stops at its line's end instead of running on to the next.
    func wordForward(from start: Int, count: Int, forOperator: Bool) throws
        -> (position: Int, failed: Bool)
    {
        var position = start
        for step in 0..<count {
            let last = step == count - 1
            let startClass = try wordClass(position)
            guard var next = try stepForward(position) else { return (position, true) }
            position = next.position
            // Reaching the end of the text straight away is a failure.
            if try next.reachedLineEnd && character(at: position) == nil { return (position, true) }
            if (next.crossedLine || next.reachedLineEnd) && forOperator && last {
                return (position, false)
            }
            if startClass != 0 {
                while try wordClass(position) == startClass {
                    guard let following = try stepForward(position) else { return (position, false) }
                    next = following
                    position = next.position
                    if (next.crossedLine || next.reachedLineEnd) && forOperator && last {
                        return (position, false)
                    }
                }
            }
            while try wordClass(position) == 0 {
                // An empty line counts as a word.
                if try isEmptyLine(at: position) { break }
                guard let following = try stepForward(position) else { return (position, false) }
                position = following.position
                if (following.crossedLine || following.reachedLineEnd) && forOperator && last {
                    return (position, false)
                }
            }
        }
        return (position, false)
    }

    /// `e`. `stopAtCursor` stays put at the end of a word, as `cw` does, and `stopAtEmptyLine` is what
    /// `iw` and `aw` need.
    func wordEnd(
        from start: Int, count: Int, stopAtCursor: Bool, stopAtEmptyLine: Bool = false
    ) throws -> (position: Int, failed: Bool) {
        var position = start
        var stop = stopAtCursor
        for _ in 0..<count {
            let startClass = try wordClass(position)
            guard let next = try stepForward(position) else { return (position, true) }
            position = next.position
            if try wordClass(position) == startClass, startClass != 0 {
                // In the middle of a word: go to its end.
                while try wordClass(position) == startClass {
                    guard let following = try stepForward(position) else { return (position, true) }
                    position = following.position
                }
            } else if !stop || startClass == 0 {
                var onEmptyLine = false
                while try wordClass(position) == 0 {
                    if stopAtEmptyLine, try isEmptyLine(at: position) {
                        onEmptyLine = true
                        break
                    }
                    guard let following = try stepForward(position) else { return (position, true) }
                    position = following.position
                }
                if onEmptyLine {
                    stop = false
                    continue
                }
                let wordsClass = try wordClass(position)
                while try wordClass(position) == wordsClass {
                    guard let following = try stepForward(position) else { return (position, true) }
                    position = following.position
                }
            }
            // One past the end: back up.
            position = try stepBackward(position) ?? position
            stop = false
        }
        return (position, false)
    }

    /// `b`.
    func wordBackward(from start: Int, count: Int) throws -> (position: Int, failed: Bool) {
        var position = start
        for _ in 0..<count {
            guard let previous = try stepBackward(position) else { return (position, true) }
            position = previous
            var onEmptyLine = false
            while try wordClass(position) == 0 {
                if try isEmptyLine(at: position) {
                    onEmptyLine = true
                    break
                }
                guard let earlier = try stepBackward(position) else { return (position, false) }
                position = earlier
            }
            if onEmptyLine { continue }
            let wordsClass = try wordClass(position)
            while try wordClass(position) == wordsClass {
                guard let earlier = try stepBackward(position) else { return (position, false) }
                position = earlier
            }
            position += 1
        }
        return (position, false)
    }
}
