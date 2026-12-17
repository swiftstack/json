// MARK: - Scanner

/// Validates UTF-8 while the first pass walks the input.
///
/// simdjson validates in stage 1 for the same reason: the bytes are already
/// loaded for the structural masks, so a separate validation pass only
/// re-reads the same cache lines. Here the scanner consumes the same `UInt64`
/// words the index is built from, and carries a partial sequence from one
/// word to the next.
///
/// The state machine is the usual one: a lead byte says how many continuations
/// follow, and the first continuation is bounded so overlong forms, surrogates
/// and code points past U+10FFFF are rejected. The ASCII fast path is a single
/// mask test per eight bytes, and it is the only path an ASCII document takes.
struct UTF8Scanner {
    /// Continuation bytes still expected by the open sequence.
    private var expected = 0
    /// Range the next continuation byte must fall in. It is `80...bf` except
    /// right after a lead that narrows it.
    private var lower: UInt8 = 0x80
    private var upper: UInt8 = 0xbf
    /// Offset of the lead byte of the open sequence, reported when it is
    /// truncated or carries a bad continuation.
    private var lead = 0

    /// Validates `count` bytes of `word`, starting at `base`.
    ///
    /// Returns the offset of the first invalid byte, or `nil`.
    mutating func scan(_ word: UInt64, count: Int, at base: Int) -> Int? {
        // All eight bytes ASCII and nothing pending: nothing to look at.
        guard expected != 0 || word & 0x8080_8080_8080_8080 != 0 else {
            return nil
        }
        var remaining = word
        for lane in 0..<count {
            if let error = consume(
                UInt8(truncatingIfNeeded: remaining),
                at: base &+ lane
            ) {
                return error
            }
            remaining &>>= 8
        }
        return nil
    }

    /// The offset of a sequence left open at the end of the input, if any.
    func finish() -> Int? {
        return expected == 0 ? nil : lead
    }

    private mutating func consume(_ byte: UInt8, at offset: Int) -> Int? {
        if expected != 0 {
            // Not a continuation at all: the byte itself is the error. A
            // continuation outside the allowed range is an overlong, a
            // surrogate or a value past U+10FFFF, reported at its lead.
            guard byte & 0xc0 == 0x80 else { return offset }
            guard byte >= lower, byte <= upper else { return lead }
            lower = 0x80
            upper = 0xbf
            expected &-= 1
            return nil
        }
        switch byte {
        case 0x00...0x7f: return nil
        case 0xc2...0xdf: expected = 1
        case 0xe0...0xef:
            expected = 2
            if byte == 0xe0 { lower = 0xa0 }
            if byte == 0xed { upper = 0x9f }
        case 0xf0...0xf4:
            expected = 3
            if byte == 0xf0 { lower = 0x90 }
            if byte == 0xf4 { upper = 0x8f }
        default: return offset
        }
        lead = offset
        return nil
    }
}
