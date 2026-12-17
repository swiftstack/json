// Reference implementation of the parser's early stages.
//
// Written as plainly as possible, with no bit tricks, so it can serve as an
// oracle for the optimised one. The two must agree on every input.

// MARK: - Structural index reference

struct StructuralReference: Sendable {
    /// Set on `"` delimiters and on backslash escape sequences in strings.
    var isStructural: [Bool]
    /// Set on every byte strictly inside a string, delimiters excluded.
    var isStringBody: [Bool]
    /// True if the string is still open after the last byte.
    var endsInsideString: Bool
    /// Set on an opener: `[` or `{`.
    var isOpen: [Bool]
    /// Set on a closer: `]` or `}`.
    var isClose: [Bool]
    /// Container depth right after the byte.
    var depth: [Int]

    init(_ input: [UInt8]) {
        let count = input.count
        isStructural = [Bool](repeating: false, count: count)
        isStringBody = [Bool](repeating: false, count: count)
        isOpen = [Bool](repeating: false, count: count)
        isClose = [Bool](repeating: false, count: count)
        depth = [Int](repeating: 0, count: count)

        var inString = false
        var escaping = false
        var current = 0

        // Escapes are read off the backslash mask alone, the way simdjson's
        // stage one does it, so a backslash in open air shields the byte after
        // it whether or not a string is running. That is softer than the JSON
        // grammar on purpose: a document with a stray backslash is rejected by
        // the string decoder, which validates escape sequences, so the index
        // does not have to. `Tests/Support` keeps the softer oracle because it
        // is the one the index is actually built to match.
        for (i, byte) in input.enumerated() {
            if escaping {
                isStructural[i] = true
                isStringBody[i] = inString
                escaping = false
            } else if byte == 0x5c {
                isStructural[i] = true
                isStringBody[i] = inString
                escaping = true
            } else if inString {
                if byte == 0x22 {
                    isStructural[i] = true
                    inString = false
                } else {
                    isStringBody[i] = true
                }
            } else if byte == 0x22 {
                isStructural[i] = true
                inString = true
            } else {
                switch byte {
                case 0x5b, 0x7b:
                    isOpen[i] = true
                    current += 1
                case 0x5d, 0x7d:
                    isClose[i] = true
                    current -= 1
                default:
                    break
                }
            }
            depth[i] = current
        }
        endsInsideString = inString
    }
}

// MARK: - Deterministic generator

/// A tiny SplitMix64, so a failing fuzz case can be reproduced from its seed
/// without pulling in any dependency.
struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// The bytes worth fuzzing with: JSON shape, escapes, digits, whitespace and
/// a couple of high-bit bytes so non-ASCII is exercised too.
enum Alphabet {
    static let json: [UInt8] = Array(#"ab{}[]:,"\ 0129.eE-+ /*"#.utf8)
        + [0x7f, 0x80, 0xc3, 0xa9, 0xed, 0xff]
    /// The same without the bytes that cannot appear in a UTF-8 document:
    /// structure is fuzzed through the index, which validates UTF-8 first, so
    /// random high-bit bytes would be rejected before the masks are compared.
    static let asciiJSON: [UInt8] = Array(#"ab{}[]:,"\ 0129.eE-+ /*"#.utf8)
        + [0x7f]
}

func fuzzInput(
    using generator: inout SeededGenerator,
    maxLength: Int = 200,
    alphabet: [UInt8] = Alphabet.json
) -> [UInt8] {
    let length = Int.random(in: 0...maxLength, using: &generator)
    return (0..<length).map { _ in
        alphabet.randomElement(using: &generator)!
    }
}
