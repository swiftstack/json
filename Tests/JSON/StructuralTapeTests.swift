import Testing

@testable import JSON

// MARK: - Helpers

private func bytes(_ string: String) -> [UInt8] {
    Array(string.utf8)
}

/// The tape as plain tuples, so the assertions read like the reference.
private func entries(_ input: [UInt8]) -> [(Int, UInt8, Int)] {
    let index = try! JSON.index(input)
    let tape = JSON.structure(input, borrowing: index)
    return (0..<tape.count).map {
        let entry = tape.entries[$0]
        return (Int(entry.offset), entry.character.byte, Int(entry.depth))
    }
}

private func referenceEntries(_ input: [UInt8]) -> [(Int, UInt8, Int)] {
    tapeReference(input).map { ($0.offset, $0.character, $0.depth) }
}

private func firstMismatch(_ input: [UInt8]) -> String? {
    let expected = referenceEntries(input)
    let actual = entries(input)
    guard actual.count == expected.count else {
        return "count \(actual.count) != \(expected.count) for \(input)"
    }
    for i in 0..<expected.count where actual[i] != expected[i] {
        return "entry \(i) is \(actual[i]), expected \(expected[i]) for \(input)"
    }
    return nil
}

// MARK: - Samples

private let tapeSamples: [String] = [
    "",
    "null",
    "{}",
    "[]",
    "[[[[[]]]]]",
    #"{"a":[1,2],"b":{"c":null}}"#,
    #"{"k":"{not structural}"}"#,
    #"[1, 2, {"x": [true, false]}]"#,
    "{\n\t\"a\":\n[]\n}",
    #"{"esc\"aped": "a\"]b"}"#,
    #"{"utf8": "aé€😀z"}"#,
]

private let repeatedSamples: [String] = [
    String(repeating: #"{"x":[1,2,3]},"#, count: 20),
    String(repeating: #""}{][:,"#, count: 40),
    String(repeating: "{}", count: 64),
]

// MARK: - Tests

@Suite("Stage 2 · structural tape")
struct StructuralTapeTests {
    @Test("Empty input has no entries")
    func empty() {
        #expect(entries([]).isEmpty)
    }

    @Test("Shapes match the reference", arguments: tapeSamples)
    func shapes(_ input: String) {
        #expect(firstMismatch(bytes(input)) == nil)
    }

    @Test("Long inputs match the reference", arguments: repeatedSamples)
    func repeated(_ input: String) {
        #expect(firstMismatch(bytes(input)) == nil)
    }

    @Test("An empty object is two entries")
    func emptyObject() {
        #expect(entries(bytes("{}")).map(\.1) == [0x7b, 0x7d])
    }

    @Test("Offsets point at the character in the input")
    func offsets() {
        let input = bytes("  {}  ")
        let tape = entries(input)
        #expect(tape.map(\.0) == [2, 3])
        #expect(tape.allSatisfy { input[$0.0] == $0.1 })
    }

    @Test("Depth of openers and closers")
    func depth() {
        // the only shape characters are { [ , ] } — digits are not structural
        let input = bytes("{[1,2]}")
        #expect(entries(input).map(\.1) == [0x7b, 0x5b, 0x2c, 0x5d, 0x7d])
        #expect(entries(input).map(\.2) == [0, 1, 2, 1, 0])
    }

    @Test("The separator is colon and comma only")
    func separators() {
        let input = bytes(#"{"a":1,"b":2}"#)
        let kinds = entries(input).map(\.1)
        #expect(kinds == [0x7b, 0x3a, 0x2c, 0x3a, 0x7d])
    }

    @Test("String content never reaches the tape")
    func stringsAreOpaque() {
        let input = bytes(#"["{,}[]:"]"#)
        #expect(entries(input).map(\.1) == [0x5b, 0x5d])
    }

    @Test("An escaped quote does not split a string")
    func escapedQuote() {
        let input = bytes(#"["a\"b"]"#)
        #expect(entries(input).map(\.1) == [0x5b, 0x5d])
    }

    @Test("Deep nesting keeps a consistent depth")
    func deepNesting() {
        let depth = 500
        let input = bytes(
            String(repeating: "[", count: depth)
            + String(repeating: "]", count: depth))
        let tape = entries(input)
        #expect(tape.count == depth * 2)
        #expect(tape.first?.2 == 0)
        #expect(tape[depth - 1].2 == depth - 1)
        #expect(tape.last?.2 == 0)
    }

    @Test("Malformed input still yields a tape")
    func malformed() {
        // one closer too many: depth goes negative but nothing traps
        let tape = entries(bytes("]]"))
        #expect(tape.map(\.2) == [-1, -2])
    }

    @Test("Fuzz against the reference")
    func fuzz() {
        var generator = SeededGenerator(seed: 0xbeef_2)
        var failure: String?
        for round in 0..<2_000 {
            let input = fuzzInput(using: &generator, alphabet: Alphabet.asciiJSON)
            if let mismatch = firstMismatch(input) {
                failure = "round \(round), seed 0xbeef2: \(mismatch)"
                break
            }
        }
        #expect(failure == nil, "\(failure ?? "")")
    }
}

// MARK: - Structural character

@Suite("Stage 2 · structural character")
struct StructuralCharacterTests {
    @Test("Raw values are the ASCII bytes")
    func rawValues() {
        #expect(JSON.StructuralCharacter.objectStart.byte == 0x7b)
        #expect(JSON.StructuralCharacter.objectEnd.byte == 0x7d)
        #expect(JSON.StructuralCharacter.arrayStart.byte == 0x5b)
        #expect(JSON.StructuralCharacter.arrayEnd.byte == 0x5d)
        #expect(JSON.StructuralCharacter.colon.byte == 0x3a)
        #expect(JSON.StructuralCharacter.comma.byte == 0x2c)
    }

    @Test("Openers and closers")
    func classification() {
        #expect(JSON.StructuralCharacter.objectStart.isOpen)
        #expect(JSON.StructuralCharacter.arrayStart.isOpen)
        #expect(JSON.StructuralCharacter.objectEnd.isClose)
        #expect(JSON.StructuralCharacter.arrayEnd.isClose)
        #expect(!JSON.StructuralCharacter.colon.isOpen)
        #expect(!JSON.StructuralCharacter.comma.isClose)
    }

    @Test("Entry layout stays small")
    func layout() {
        #expect(MemoryLayout<JSON.StructuralEntry>.size == 12)
    }
}
