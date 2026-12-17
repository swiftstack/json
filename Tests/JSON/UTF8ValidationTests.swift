import Testing

@testable import JSON

// MARK: - Oracle
//
// `String(validating:as:)` is a mature UTF-8 implementation and refuses
// invalid input outright, so it makes the ideal differential oracle for the
// hand-rolled validator. It is only ever used from tests: the parser itself
// validates inline, over the bytes it already has.

/// True if `bytes` is well-formed UTF-8, according to the standard library.
private func isValidUTF8(_ bytes: [UInt8]) -> Bool {
    String(validating: bytes, as: UTF8.self) != nil
}

// MARK: - The subject under test

/// Indexes `bytes` and reports the offset of the first invalid sequence, or
/// `nil` when the whole span is valid.
///
/// Validation now lives in the first pass, so this drives `JSON.index`: the
/// error it throws is the only thing under test here.
private func invalidOffset(_ bytes: [UInt8]) -> Int? {
    do {
        _ = try JSON.index(bytes)
        return nil
    } catch JSON.DecodeError.invalidUTF8(let offset) {
        return offset
    } catch {
        return nil
    }
}

// MARK: - Samples

/// Each entry is a name plus the bytes it describes, so a failure names the
/// exact shape that broke.
private let validSamples: [(String, [UInt8])] = [
    ("empty", []),
    ("ascii", Array("hello".utf8)),
    ("two-byte", [0xc3, 0xa9]),                      // é
    ("three-byte", [0xe2, 0x82, 0xac]),              // €
    ("four-byte", [0xf0, 0x9f, 0x98, 0x80]),         // 😀
    ("mixed", Array("aé€😀z".utf8)),
    ("boundary-edge", [0xed, 0x9f, 0xbf]),           // U+D7FF, last before surrogates
    ("top", [0xf4, 0x8f, 0xbf, 0xbf]),               // U+10FFFF
    ("repeat", Array(String(repeating: "é", count: 40).utf8)),
]

private let invalidSamples: [(String, [UInt8])] = [
    ("lone-continuation", [0x80]),
    ("truncated-two-byte", [0xc3]),
    ("truncated-three-byte", [0xe2, 0x82]),
    ("truncated-four-byte", [0xf0, 0x9f, 0x98]),
    ("overlong-two", [0xc0, 0x80]),
    ("overlong-three", [0xe0, 0x80, 0x80]),
    ("overlong-four", [0xf0, 0x80, 0x80, 0x80]),
    ("surrogate-low", [0xed, 0xa0, 0x80]),
    ("surrogate-high", [0xed, 0xbf, 0xbf]),
    ("beyond-max", [0xf4, 0x90, 0x80, 0x80]),
    ("invalid-lead", [0xff]),
    ("invalid-lead-f5", [0xf5, 0x80, 0x80, 0x80]),
    ("bad-continuation", [0xc3, 0x28]),
    ("ascii-then-broken", Array("ok".utf8) + [0xe2, 0x82]),
]

// MARK: - Tests

@Suite("Stage 1 · UTF-8 validation")
struct UTF8ValidationTests {
    @Test("Valid sequences are accepted", arguments: validSamples)
    func valid(_ sample: (String, [UInt8])) {
        #expect(invalidOffset(sample.1) == nil, "\(sample.0)")
    }

    @Test("Invalid sequences are rejected", arguments: invalidSamples)
    func invalid(_ sample: (String, [UInt8])) {
        #expect(invalidOffset(sample.1) != nil, "\(sample.0)")
    }

    @Test("The reported offset is the first bad byte")
    func offset() {
        let input = Array("ab".utf8) + [0xe2, 0x82]
        #expect(invalidOffset(input) == 2)
    }

    @Test("A bad continuation points at the offending byte")
    func badContinuation() {
        // E2 starts a three-byte sequence, 28 is not a continuation
        let input: [UInt8] = [0x61, 0xe2, 0x82, 0x28]
        #expect(invalidOffset(input) == 3)
    }

    @Test("A truncated sequence points at its lead byte")
    func truncated() {
        // E2 needs two continuations but the input ends after one
        let input: [UInt8] = [0x61, 0xe2, 0x82]
        #expect(invalidOffset(input) == 1)
    }

    @Test("Acceptance matches the standard library")
    func matchesOracle() {
        var generator = SeededGenerator(seed: 0xffff_8)
        var failure: String?
        for round in 0..<20_000 {
            let length = Int.random(in: 0...12, using: &generator)
            let input = (0..<length).map { _ in
                UInt8.random(in: 0...255, using: &generator)
            }
            let expected = isValidUTF8(input)
            let actual = invalidOffset(input) == nil
            if expected != actual {
                failure = "round \(round): \(input) is "
                    + (actual ? "accepted" : "rejected")
                    + ", expected " + (expected ? "accepted" : "rejected")
                break
            }
        }
        #expect(failure == nil, "\(failure ?? "")")
    }

    @Test("Generated well-formed sequences are accepted")
    func generatedValid() {
        var generator = SeededGenerator(seed: 0xffff_9)
        var failure: String?
        for round in 0..<5_000 {
            var input: [UInt8] = []
            let scalars = Int.random(in: 0...7, using: &generator)
            for _ in 0..<scalars {
                let value = UInt32.random(in: 0...0x10ffff, using: &generator)
                guard let scalar = Unicode.Scalar(value),
                      scalar.value < 0xd800 || scalar.value > 0xdfff
                else { continue }
                input.append(contentsOf: Array(String(scalar).utf8))
            }
            if invalidOffset(input) != nil {
                failure = "round \(round): rejected valid \(input)"
                break
            }
        }
        #expect(failure == nil, "\(failure ?? "")")
    }
}
