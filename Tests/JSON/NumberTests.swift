import Testing

@testable import JSON

// MARK: - Numbers

/// Reads a number straight out of its bytes.
private func number(_ text: String) -> JSON.Number? {
    let bytes = Array(text.utf8)
    return JSON.parseNumber(bytes.span)
}

/// The one-pass parser's result, for the extent tests.
private func prefix(_ text: String) -> (number: JSON.Number, end: Int)? {
    JSON.parseNumberPrefix(Array(text.utf8).span)
}

/// The value spelled out, so a failure names what came out.
private func describe(_ number: JSON.Number?) -> String {
    switch number {
    case .int(let value): "int(\(value))"
    case .uint(let value): "uint(\(value))"
    case .double(let value): "double(\(value))"
    case nil: "nil"
    }
}

@Suite struct NumberTests {
    @Test func integers() {
        #expect(describe(number("0")) == "int(0)")
        #expect(describe(number("1")) == "int(1)")
        #expect(describe(number("42")) == "int(42)")
        #expect(describe(number("-1")) == "int(-1)")
        #expect(describe(number("-0")) == "int(0)")
        #expect(describe(number("5678")) == "int(5678)")
    }

    @Test func fractions() {
        #expect(describe(number("113.05")) == "double(113.05)")
        #expect(describe(number("8.10")) == "double(8.1)")
        #expect(describe(number("29.99")) == "double(29.99)")
        #expect(describe(number("0.1")) == "double(0.1)")
        #expect(describe(number("-2.5")) == "double(-2.5)")
        #expect(describe(number("3.0")) == "double(3.0)")
    }

    /// Zeros on either side of the point move it without adding a digit,
    /// and they are the easiest thing to get wrong.
    @Test func zeros() {
        #expect(describe(number("0")) == "int(0)")
        #expect(describe(number("0.0")) == "double(0.0)")
        #expect(describe(number("0.00")) == "double(0.0)")
        #expect(describe(number("0.001")) == "double(0.001)")
        #expect(describe(number("0.010")) == "double(0.01)")
        #expect(describe(number("00.5")) == "double(0.5)")
        #expect(describe(number("10.0")) == "double(10.0)")
        #expect(describe(number("100")) == "int(100)")
        #expect(describe(number("1.00")) == "double(1.0)")
        #expect(describe(number("0.000000000000000001")) == "double(1e-18)")
    }

    @Test func exponents() {
        #expect(describe(number("1e2")) == "double(100.0)")
        #expect(describe(number("1E2")) == "double(100.0)")
        #expect(describe(number("1e+2")) == "double(100.0)")
        #expect(describe(number("1e-2")) == "double(0.01)")
        #expect(describe(number("1.5e3")) == "double(1500.0)")
        #expect(describe(number("1.5e-3")) == "double(0.0015)")
    }

    @Test func integerBounds() {
        #expect(describe(number("9223372036854775807")) == "int(9223372036854775807)")
        // One past Int.max, but representable as Int.min with the sign.
        #expect(describe(number("-9223372036854775808")) == "int(-9223372036854775808)")
        // Past every signed type, so it is reported unsigned.
        #expect(describe(number("18446744073709551615")) == "uint(18446744073709551615)")
        // Past UInt64 too: the integer path must not wrap, it must go double.
        let huge = number("18446744073709551616")
        #expect(huge == .double(1.8446744073709552e19))
    }

    /// Every value a model can hold has to match what the standard library
    /// says it is. A custom parser is only worth it if it agrees.
    @Test func matchesTheStandardLibrary() {
        for value in -1000...1000 {
            #expect(number("\(value)") == .int(value), "\(value)")
        }

        var fraction = -50.0
        while fraction <= 50.0 {
            #expect(number("\(fraction)") == .double(fraction), "\(fraction)")
            fraction += 0.25
        }

        let awkward = [
            "0.1", "0.2", "0.3", "1.234567890123456789", "3.141592653589793",
            "2.718281828459045", "6.02e23", "1e-7", "1e7",
            "1e308", "1.7976931348623157e308", "2.2250738585072014e-308",
            "1e-320", "123456789012345678901234567890",
        ]
        for text in awkward {
            let got = number(text)
            let want = Double(text)!
            if got != .double(want) {
                Issue.record("got \(describe(got)), want double(\(want))")
            }
        }
    }

    @Test func prefixStopsAtTheNumberEnd() {
        #expect(prefix("1.25]")?.number == .double(1.25))
        #expect(prefix("1.25]")?.end == 4)
        #expect(prefix("42,")?.number == .int(42))
        #expect(prefix("42,")?.end == 2)
        #expect(prefix("1e2 ")?.number == .double(100))
        #expect(prefix("1e2 ")?.end == 3)
    }

    @Test func prefixRejectsBrokenNumbers() {
        #expect(prefix("01")?.number == nil)
        #expect(prefix("1.")?.number == nil)
        #expect(prefix("1e")?.number == nil)
        #expect(prefix("-")?.number == nil)
        #expect(prefix("1e400")?.number == nil)
    }

    /// The one-pass parser must agree with the exact one on every complete
    /// number, including the ones that overflow and take its fallback.
    @Test func prefixAgreesWithExactParse() {
        let samples = [
            "0", "-0", "1", "-1", "113.05", "1.5e3", "1.5e-3",
            "9223372036854775807", "18446744073709551615",
            "18446744073709551616", "1e308", "1e-320",
            "0.000000000000000000001", "123456789.987654321",
        ]
        for text in samples {
            let bytes = Array(text.utf8)
            let exact = JSON.parseNumber(bytes.span)
            #expect(prefix(text)?.number == exact, "\(text)")
            #expect(prefix(text)?.end == bytes.count, "\(text)")
        }
    }

    /// An exponent past the range of a double is zero or infinity, never a
    /// value that only looks finite.
    @Test func exponentRange() {
        #expect(number("1e400") == nil)
        #expect(number("1e-400") == .double(0))
        #expect(number("-1e400") == nil)
    }
}

/// Random bit patterns, printed by the standard library (so the text is the
/// shortest form that round-trips) and read back: every double must come
/// back bit for bit. The exact fast path alone fails this past 2^53 or
/// |exponent| > 22, which is what Eisel-Lemire is for.
@Test func randomDoublesRoundTrip() {
    var state: UInt64 = 0x243F_6A88_85A3_08D3
    var mismatches = 0
    var examples: [String] = []
    for _ in 0..<200_000 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        let value = Double(bitPattern: state)
        guard value.isFinite, value != 0 else { continue }
        let text = "\(value)"
        guard let parsed = prefix(text)?.number else {
            mismatches += 1
            if examples.count < 5 { examples.append("\(text): nil") }
            continue
        }
        guard case .double(let got) = parsed, got == value else {
            mismatches += 1
            if examples.count < 5 { examples.append("\(text): \(describe(parsed)) != \(value)") }
            continue
        }
    }
    #expect(mismatches == 0, "\(mismatches) mismatches, e.g. \(examples)")
}

/// Significands longer than 64 bits: the exact parser must agree with the
/// standard library too, through the fallback it takes when it truncates.
@Test func longSignificandsRoundTrip() {
    var state: UInt64 = 0x1319_8A2E_0370_7344
    var mismatches = 0
    var examples: [String] = []
    for iteration in 0..<20_000 {
        var text = ""
        let digits = 20 + Int(state % 12)
        for position in 0..<digits {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            let digit = UInt8(state % 10)
            if position == 0, digit == 0 {
                text += "1"
            } else if position == digits / 2, iteration % 2 == 0 {
                text += "."
            }
            text.append(Character(UnicodeScalar(0x30 &+ digit)))
        }
        if iteration % 3 == 0 { text += "e-7" }
        let want = Double(text)!
        // An integer that fits is exact and comes back as .int/.uint: that
        // is better than the rounded double, so both count as agreement.
        let got: Double? = switch number(text) {
        case .double(let value): value
        case .int(let value): Double(value)
        case .uint(let value): Double(value)
        case nil: nil
        }
        guard got == want else {
            mismatches += 1
            if examples.count < 5 { examples.append("\(text): \(describe(number(text))) != \(want)") }
            continue
        }
    }
    #expect(mismatches == 0, "\(mismatches) mismatches, e.g. \(examples)")
}
