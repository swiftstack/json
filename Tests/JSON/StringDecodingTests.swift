import Testing
import UniqueString

@testable import JSON

// MARK: - Oracle
//
// The escape decoder has to agree with what `JSONSerialization`-free code
// would produce, but the standard library will not parse a JSON string for
// us. Instead the expectations below are written out by hand from RFC 8259,
// and the UTF-8 of every result is cross-checked against `String`.

private func decode(_ body: [UInt8]) -> JSON.StringDecoding {
    JSON.decodeStringBody(body.span)
}

/// The decoded text, or `nil` for a rejection.
private func text(_ body: String) -> String? {
    guard case .valid(let bytes, _) = decode(Array(body.utf8)) else { return nil }
    return bytes.withUTF8 { String(validating: $0, as: UTF8.self) }
}

private func rejected(_ body: String) -> Bool {
    if case .invalid = decode(Array(body.utf8)) { return true }
    return false
}

/// Whether decoding `body` expanded at least one escape.
private func escaped(_ body: String) -> Bool {
    switch decode(Array(body.utf8)) {
    case .valid(_, let hadEscapes): return hadEscapes
    case .invalid: return false
    }
}

// MARK: - Tests

@Suite("Stage 3 · string body decoding")
struct StringDecodingTests {
    @Test("Plain ASCII passes through")
    func ascii() {
        #expect(text("hello") == "hello")
    }

    @Test("An empty body is an empty string")
    func empty() {
        #expect(text("") == "")
    }

    @Test("Non-ASCII UTF-8 passes through")
    func utf8() {
        #expect(text("héllo€😀") == "héllo€😀")
    }

    @Test("The simple escapes", arguments: [
        (#"\""#, "\""),
        (#"\\"#, "\\"),
        (#"\/"#, "/"),
        (#"\b"#, "\u{8}"),
        (#"\f"#, "\u{c}"),
        (#"\n"#, "\n"),
        (#"\r"#, "\r"),
        (#"\t"#, "\t"),
    ])
    func simpleEscapes(_ sample: (String, String)) {
        #expect(text(sample.0) == sample.1)
    }

    @Test("Basic multilingual plane escapes", arguments: [
        (#"\u0041"#, "A"),
        (#"\u00e9"#, "é"),
        (#"\u20ac"#, "€"),
        (#"\u0000"#, "\u{0}"),
        (#"\u007f"#, "\u{7f}"),
        (#"\u07ff"#, "\u{7ff}"),
        (#"\u0800"#, "\u{800}"),
        (#"\uffff"#, "\u{ffff}"),
    ])
    func bmpEscapes(_ sample: (String, String)) {
        #expect(text(sample.0) == sample.1)
    }

    @Test("Surrogate pairs", arguments: [
        (#"\ud83d\ude00"#, "😀"),
        (#"\uD83D\uDE00"#, "😀"),
        (#"\ud834\udd1e"#, "\u{1d11e}"),
        (#"\udbff\udfff"#, "\u{10ffff}"),
        (#"\ud800\udc00"#, "\u{10000}"),
    ])
    func surrogatePairs(_ sample: (String, String)) {
        #expect(text(sample.0) == sample.1)
    }

    @Test("Mixed content")
    func mixed() {
        #expect(text(#"a\nb\u00e9c\\d"#) == "a\nbéc\\d")
    }

    @Test("Lone surrogates are rejected", arguments: [
        #"\ud800"#,
        #"\udfff"#,
        #"\ud800a"#,
        #"\ud800\u0041"#,
        #"\udc00\ud800"#,
    ])
    func loneSurrogates(_ body: String) {
        #expect(rejected(body), "\(body)")
    }

    @Test("Malformed escapes are rejected", arguments: [
        #"\"#,
        #"\x"#,
        #"\u12"#,
        #"\u12g4"#,
        #"\u"#,
    ])
    func malformedEscapes(_ body: String) {
        #expect(rejected(body), "\(body)")
    }

    @Test("Escape syntax is still rejected without UTF-8 validation")
    func invalidEscapeSyntax() {
        // The body is not UTF-8 checked any more: the document is, once, before
        // indexing. What stays here is escape syntax, which is not UTF-8.
        #expect(rejected(#"\"#))
        #expect(rejected(#"\x"#))
    }

    @Test("Decoding reports whether escapes were present")
    func escapePresence() {
        #expect(!escaped("plain"))
        #expect(escaped(#"a\nb"#))
    }

    @Test("A decoded body round-trips through String")
    func roundTrip() {
        let bodies = [#"a\u00e9b"#, #"\ud83d\ude00x"#, "plano", #"\\\""#]
        for body in bodies {
            guard case .valid(let bytes, _) = decode(Array(body.utf8)) else {
                Issue.record("rejected \(body)")
                continue
            }
            let valid = bytes.withUTF8 {
                String(validating: $0, as: UTF8.self) != nil
            }
            #expect(valid, "\(body)")
        }
    }

    @Test("Escape decoding fuzz stays consistent with String")
    func fuzz() {
        var generator = SeededGenerator(seed: 0xeee1)
        var failure: String?
        for round in 0..<5_000 {
            let length = Int.random(in: 0...10, using: &generator)
            let body = (0..<length).map { _ in
                Array(#"ab\u0129fD"#.utf8).randomElement(using: &generator)!
            }
            switch decode(body) {
            case .valid(let bytes, _):
                let invalid = bytes.withUTF8 {
                    String(validating: $0, as: UTF8.self) == nil
                }
                if invalid {
                    failure = "round \(round): produced invalid UTF-8 from \(body)"
                }
            case .invalid:
                break
            }
            if failure != nil { break }
        }
        #expect(failure == nil, "\(failure ?? "")")
    }
}
