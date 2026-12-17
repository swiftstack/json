import Testing

@testable import JSON

// MARK: - The input bytes every case is built from

private func bytes(_ string: String) -> [UInt8] {
    Array(string.utf8)
}

/// The index of a sample, which is always well-formed UTF-8.
private func indexed(_ input: [UInt8]) -> JSON.StructuralIndex {
    try! JSON.index(input)
}

/// The first disagreement between the index and the reference, if any.
///
/// Returned rather than asserted so the `@testable` accessors stay out of
/// `#expect`: `StructuralIndex` is `~Copyable` and the macro cannot capture it.
/// Invalid UTF-8 has no index to compare, so it is skipped.
private func firstMismatch(_ input: [UInt8]) -> String? {
    let expected = StructuralReference(input)
    guard let index = try? JSON.index(input) else { return nil }

    guard index.count == input.count else {
        return "count \(index.count) != \(input.count)"
    }
    for i in 0..<input.count {
        guard index.isQuote(i) == expected.isStructural[i] else {
            return "structural mismatch at byte \(i) of \(input)"
        }
        guard index.depthValue(after: i) == Int32(expected.depth[i]) else {
            return "depth mismatch at byte \(i) of \(input)"
        }
    }
    return nil
}

private func expectMatchesReference(
    _ input: [UInt8],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(firstMismatch(input) == nil, sourceLocation: sourceLocation)
}

private let shapeSamples: [String] = [
    "",
    "null",
    "true",
    "123",
    "\"hello\"",
    "{}",
    "[]",
    "[[[[[]]]]]",
    #"{"a":[1,2],"b":{"c":null}}"#,
    "{\n\t\"a\":\n[]\n}",
    #""aé€😀z""#,
    // a two-byte sequence spanning the sixty-four byte boundary
    String(repeating: "a", count: 63) + "é",
]

private let lengthSamples: [String] = [
    "",
    "a",
    "null",
    "{}",
    "\"hello\"",
    String(repeating: "x", count: 63),
    String(repeating: "x", count: 64),
    String(repeating: "x", count: 65),
]

private let escapedBackslashSamples: [String] = [
    #""\\""#,
    #""\\\"""#,
    #""a\\\\b""#,
]

private let inertBackslashSamples: [String] = [
    #"\""#,
    #"a\b"#,
    #"{"a":"b"} \""#,
]

private let acrossWordsSamples: [String] = [
    String(repeating: "a", count: 7) + #""abcdefgh""#,
    String(repeating: "a", count: 63) + #""abcdefgh""#,
    String(repeating: "a", count: 64) + #""abcdefgh""#,
    #"{"aaaaaaaaaaaaaaa":"bbbbbbbbbbbbbbbb"}"#,
]

/// A string whose backslash sits in the last lane of a word, so the byte it
/// escapes lands in the next word: `"aaaaaa\"` shifted by whole words.
///
/// The padding keeps the backslash at index `7 + 8 * word`, that is lane 7.
private let escapeAcrossWordsSamples: [String] = [0, 1, 2, 7, 8].map {
    String(repeating: " ", count: $0 * 8) + #""aaaaaa\""#
}

private let escapeRunLengths = [63, 64, 65, 127, 128, 129]
private let repeatCounts = [1, 7, 8, 31, 32]

@Suite("Stage 1 · structural index")
struct StructuralIndexTests {
    @Test("Empty input")
    func empty() {
        let index = indexed([])
        #expect(index.count == 0)
    }

    @Test("Count is the input length", arguments: lengthSamples)
    func count(_ input: String) {
        func indexedCount() -> Int { indexed(bytes(input)).count }
        #expect(indexedCount() == input.utf8.count)
    }

    @Test("Plain JSON shapes", arguments: shapeSamples)
    func shapes(_ input: String) {
        expectMatchesReference(bytes(input))
    }

    @Test("Quotes are marked, literals are not")
    func quoteMarking() {
        let input = bytes("\"hello\"")
        func marks() -> [Bool] {
            let index = indexed(input)
            return (0..<input.count).map { index.isQuote($0) }
        }
        #expect(marks() == [true, false, false, false, false, false, true])
    }

    @Test("Quoted brackets do not move the depth")
    func quotedBrackets() {
        let input = bytes(#"{"k":"{not structural}"}"#)
        func result() -> (depth: Int32, firstIsOpen: Bool, innerIsOpen: Bool) {
            let index = indexed(input)
            return (
                index.depthValue(after: input.count - 1),
                index.isOpen(0),
                index.isOpen(6))
        }
        let value = result()
        // only the outer object contributes depth
        #expect(value.depth == 0)
        #expect(value.firstIsOpen)
        #expect(!value.innerIsOpen)
    }

    @Test("A brace inside a string is not an opener")
    func braceInString() {
        let input = bytes(#""{""#)
        func result() -> (isOpen: Bool, depth: Int32) {
            let index = indexed(input)
            return (index.isOpen(1), index.depthValue(after: 1))
        }
        let value = result()
        #expect(!value.isOpen)
        #expect(value.depth == 0)
    }

    @Test("Escaped quote does not end the string")
    func escapedQuote() {
        let input = bytes(#""a\"b""#)
        func marks() -> [Bool] {
            let index = indexed(input)
            return (0..<input.count).map { index.isQuote($0) }
        }
        // the backslash and the escaped quote are structural, and so are the
        // two delimiters; the letters in between are not
        #expect(marks() == [true, false, true, true, false, true])
    }

    @Test("Escaped backslash pair escapes nothing", arguments: escapedBackslashSamples)
    func escapedBackslashes(_ input: String) {
        expectMatchesReference(bytes(input))
    }

    @Test("Backslash outside a string is inert", arguments: inertBackslashSamples)
    func inertBackslash(_ input: String) {
        expectMatchesReference(bytes(input))
    }

    @Test("A string may span a word boundary", arguments: acrossWordsSamples)
    func stringAcrossWords(_ input: String) {
        expectMatchesReference(bytes(input))
    }

    @Test("An escape may span a word boundary", arguments: escapeAcrossWordsSamples)
    func escapeAcrossWords(_ input: String) {
        expectMatchesReference(bytes(input))
    }

    @Test("An escape at the last lane keeps the string open")
    func escapeAtWordEnd() {
        // Note: the index exposes bits and depth only, so this case cannot
        // tell an escaped quote from an opening one. The fuzz tests are what
        // actually pin the cross-word escape state; this one documents it.
        // the backslash sits in lane 7, so the quote it escapes opens the
        // next word: the string must still be open afterwards
        let input = bytes(String(repeating: " ", count: 8) + #""aaaaaa\""#)
        #expect(StructuralReference(input).endsInsideString)

        func trailing() -> (structural: Bool, depth: Int32) {
            let index = indexed(input)
            return (index.isQuote(input.count - 1), index.depthValue(after: input.count - 1))
        }
        let value = trailing()
        #expect(value.structural)
        #expect(value.depth == 0)
    }

    @Test("Depth counts containers and ignores strings")
    func depth() {
        let input = bytes(#"{"a":[1,{"b":[]}]}"#)
        func depths() -> [Int32] {
            let index = indexed(input)
            return (0..<input.count).map { index.depthValue(after: $0) }
        }
        let value = depths()
        #expect(value[0] == 1)                       // after {
        #expect(value[5] == 2)                       // after [
        #expect(value[8] == 3)                       // after inner {
        #expect(value[input.count - 1] == 0)         // balanced again
    }

    @Test("Long runs of escapes", arguments: escapeRunLengths)
    func escapeRuns(_ count: Int) {
        expectMatchesReference(bytes(String(repeating: "\\", count: count)))
    }

    @Test("Repeated strings", arguments: repeatCounts)
    func repeated(_ count: Int) {
        expectMatchesReference(bytes(String(repeating: #""a\"b","#, count: count)))
    }

    @Test("Fuzz against the reference")
    func fuzz() {
        var generator = SeededGenerator(seed: 0x5eed_1)
        var failure: String?
        for round in 0..<2_000 {
            let input = fuzzInput(using: &generator, alphabet: Alphabet.asciiJSON)
            if let mismatch = firstMismatch(input) {
                failure = "round \(round), seed 0x5eed1: \(mismatch)"
                break
            }
        }
        #expect(failure == nil, "\(failure ?? "")")
    }
}
