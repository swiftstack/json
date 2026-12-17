import ASCII

#if _endian(big)
#error("SWAR digit parsing assumes little-endian byte order")
#endif

// MARK: - Numbers

extension JSON {
    /// Turns the bytes of one JSON number into a value.
    ///
    /// The span is already known to be a well-formed number: an optional minus,
    /// digits, at most one dot, an optional exponent. All this has to do is add
    /// up.
    ///
    /// Parsing the bytes rather than building a `String` and handing it to
    /// `Double.init` saves the string, the copying, and a trip through
    /// `strtod`, which the standard library routes through the C locale and
    /// which shows up as `_swift_stdlib_strtod_clocale` in a profile. The
    /// digits are right there.
    static func parseNumber(_ bytes: Span<UInt8>) -> JSON.Number? {
        @inline(always)
        func isDigit(_ byte: UInt8) -> Bool {
            byte >= .zero && byte <= .nine
        }

        var position = 0
        let count = bytes.count
        let negative = count > 0 && bytes[0] == .hyphenMinus
        if negative { position &+= 1 }

        // Integers are the common case and the only one that can overflow, so
        // they are added up in an integer and reported as one.
        var magnitude: UInt64 = 0
        var overflowed = false
        // Zeros before the first non-zero digit carry no value, only position.
        var leadingZeros = 0
        var started = false
        while position < count, isDigit(bytes[position]) {
            let digit = UInt64(bytes[position] &- .zero)
            if digit == 0, !started {
                leadingZeros &+= 1
            } else {
                started = true
            }
            let (multiplied, multiplyOverflow) = magnitude.multipliedReportingOverflow(by: 10)
            let (added, addOverflow) = multiplied.addingReportingOverflow(digit)
            if multiplyOverflow || addOverflow {
                overflowed = true
            } else {
                magnitude = added
            }
            position &+= 1
        }
        let integerDigits = position &- (negative ? 1 : 0)

        if position == count, !overflowed {
            if negative {
                // -2^63 is representable, one past Int.max
                if magnitude == UInt64(Int.max) &+ 1 { return .int(.min) }
                guard magnitude <= UInt64(Int.max) else { return .double(-Double(magnitude)) }
                return .int(-Int(magnitude))
            }
            return magnitude <= UInt64(Int.max) ? .int(Int(magnitude)) : .uint(UInt(magnitude))
        }

        // Whatever follows the integer digits, in one pass. A fraction or an
        // exponent makes the value a double, and its digits go into a
        // sixty-four bit significand rather than into a double: `value * 10 +
        // digit` in floating point loses a bit on every step past the
        // seventeenth digit, while converting once at the end rounds once.
        // The loop below starts where the integer part ended, so the
        // significand starts out holding that part. An integer too large for
        // the accumulator kept nothing, so its digits are read again below
        // rather than trusted.
        var digits = overflowed ? 0 : magnitude
        var taken = overflowed ? 0 : integerDigits &- leadingZeros
        if overflowed { position = negative ? 1 : 0 }
        // Zeros after the point that precede the first significant digit.
        var fractionZeros = 0
        var exponentValue = 0
        var exponentNegative = false
        /// A digit past the nineteenth was dropped, so the value below is
        /// not the whole number and must not be rounded here.
        var truncated = overflowed

        while position < count {
            let byte = bytes[position]
            position &+= 1

            if byte == .period { continue }

            if byte == .e || byte == .E {
                if position < count,
                   bytes[position] == .plus || bytes[position] == .hyphenMinus {
                    exponentNegative = bytes[position] == .hyphenMinus
                    position &+= 1
                }
                while position < count, isDigit(bytes[position]) {
                    // Clamping keeps a malicious exponent from spinning: four
                    // digits already underflow or overflow a double.
                    if exponentValue < 10000 {
                        exponentValue = exponentValue &* 10
                            &+ Int(bytes[position] &- .zero)
                    }
                    position &+= 1
                }
                break
            }

            guard isDigit(byte) else { continue }
            let digit = UInt64(byte &- .zero)
            if taken == 0, digit == 0 {
                fractionZeros &+= 1
                continue
            }
            guard taken < 19 else {
                truncated = true
                continue
            }
            digits = digits &* 10 &+ digit
            taken &+= 1
        }

        // `digits` reads as an integer, so its point sits after its last
        // digit. Where the value's point really is depends on how many
        // significant digits stood before it: `3141` of `3.141` puts it after
        // the first, so the result needs scaling down by fifteen. Zeros that
        // were skipped, before or after the point, moved the point without
        // adding a digit, so they come off the count as well.
        let significantBeforePoint = integerDigits &- leadingZeros
        var exponent = significantBeforePoint &- taken &- fractionZeros
        exponent &+= exponentNegative ? -exponentValue : exponentValue

        // A truncated significand is not the number: hand the whole text to
        // the standard library, which rounds it correctly.
        guard !truncated, let value = JSON.double(
            digits,
            exponent: exponent,
            negative: negative
        ) else {
            return JSON.parseDouble(bytes)
        }
        guard value.isFinite else { return nil }
        return .double(value)
    }

    /// Reads the double from the whole text, correctly rounded.
    ///
    /// The fallback for numbers Eisel-Lemire cannot decide (and for
    /// significands longer than 64 bits): rare, and the standard library's
    /// parser is the exact answer.
    static func parseDouble(_ bytes: Span<UInt8>) -> JSON.Number? {
        let text = bytes.withUnsafeBufferPointer { buffer in
            String(decoding: buffer, as: UTF8.self)
        }
        guard let value = Double(text), value.isFinite else { return nil }
        return .double(value)
    }

    /// Parses the number at the start of `bytes` and reports how many bytes it
    /// used.
    ///
    /// The grammar scan and the digit accumulation are one pass: finding the
    /// extent first and parsing it afterwards walks the same bytes twice.
    /// Long digit runs are converted eight at a time (SWAR, as in
    /// fast_float), and overflow is decided from the digit count: past
    /// nineteen digits the exact parser finishes the job on the extent found.
    static func parseNumberPrefix(
        _ bytes: Span<UInt8>
    ) -> (number: JSON.Number, end: Int)? {
        @inline(always)
        func isDigit(_ byte: UInt8) -> Bool {
            byte >= .zero && byte <= .nine
        }

        let count = bytes.count
        guard count > 0 else { return nil }
        var position = 0
        let negative = bytes[0] == .hyphenMinus
        if negative { position &+= 1 }
        guard position < count, isDigit(bytes[position]) else { return nil }

        // The integer part, accumulated unchecked: the digit count decides
        // afterwards whether the value could have overflowed.
        let integerStart = position
        var magnitude: UInt64 = 0
        while position < count, isDigit(bytes[position]) {
            magnitude = magnitude &* 10 &+ UInt64(bytes[position] &- .zero)
            position &+= 1
        }
        let integerDigits = position &- integerStart
        // JSON: "0" alone, or a nonzero digit followed by digits.
        if integerDigits > 1, bytes[integerStart] == .zero { return nil }

        var exponent = 0
        var fractionDigits = 0
        var isFloat = false

        if position < count, bytes[position] == .period {
            isFloat = true
            position &+= 1
            guard position < count, isDigit(bytes[position]) else { return nil }
            // Eight digits at a time: the fraction of a printed double is the
            // longest digit run in a document.
            while position &+ 8 <= count {
                let word = loadWord(bytes, at: position)
                guard allDigits(word) else { break }
                magnitude = magnitude &* 100_000_000 &+ UInt64(eightDigits(word))
                position &+= 8
                exponent &-= 8
                fractionDigits &+= 8
            }
            while position < count, isDigit(bytes[position]) {
                magnitude = magnitude &* 10 &+ UInt64(bytes[position] &- .zero)
                position &+= 1
                exponent &-= 1
                fractionDigits &+= 1
            }
        }

        if position < count, bytes[position] == .e || bytes[position] == .E {
            isFloat = true
            position &+= 1
            var negativeExponent = false
            if position < count,
               bytes[position] == .plus || bytes[position] == .hyphenMinus {
                negativeExponent = bytes[position] == .hyphenMinus
                position &+= 1
            }
            guard position < count, isDigit(bytes[position]) else { return nil }
            var exponentValue = 0
            while position < count, isDigit(bytes[position]) {
                // Clamping keeps a malicious exponent from spinning: four
                // digits already underflow or overflow a double.
                if exponentValue < 10000 {
                    exponentValue = exponentValue &* 10
                        &+ Int(bytes[position] &- .zero)
                }
                position &+= 1
            }
            exponent &+= negativeExponent ? -exponentValue : exponentValue
        }

        let end = position

        // More digits than a 64-bit significand holds: the exact parser
        // finishes, on the extent just found. It is rare, and it already knows
        // how to truncate and how to round.
        if integerDigits &+ fractionDigits > 19 {
            guard let number = parseNumber(bytes.extracting(0..<end)) else {
                return nil
            }
            return (number, end)
        }

        if !isFloat {
            if negative {
                // -2^63 is representable, one past Int.max.
                if magnitude == UInt64(Int.max) &+ 1 { return (.int(.min), end) }
                if magnitude <= UInt64(Int.max) {
                    return (.int(-Int(magnitude)), end)
                }
                return (.double(-Double(magnitude)), end)
            }
            let number: JSON.Number = magnitude <= UInt64(Int.max)
                ? .int(Int(magnitude))
                : .uint(UInt(magnitude))
            return (number, end)
        }

        guard let value = JSON.double(
            magnitude,
            exponent: exponent,
            negative: negative
        ) else {
            guard let number = JSON.parseDouble(bytes.extracting(0..<end)) else {
                return nil
            }
            return (number, end)
        }
        guard value.isFinite else { return nil }
        return (.double(value), end)
    }

    /// Eight bytes at `position` as one little-endian word.
    @inline(always)
    private static func loadWord(
        _ bytes: Span<UInt8>,
        at position: Int
    ) -> UInt64 {
        bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return 0 }
            return UnsafeRawPointer(base.advanced(by: position))
                .loadUnaligned(as: UInt64.self)
        }
    }

    /// True when all eight bytes are ASCII digits.
    @inline(always)
    private static func allDigits(_ word: UInt64) -> Bool {
        ((word &+ 0x4646_4646_4646_4646) | (word &- 0x3030_3030_3030_3030))
            & 0x8080_8080_8080_8080 == 0
    }

    /// The value of eight ASCII digit bytes.
    @inline(always)
    private static func eightDigits(_ word: UInt64) -> UInt32 {
        var value = word &- 0x3030_3030_3030_3030
        value = (value &* 10) &+ (value >> 8)
        let mask: UInt64 = 0x0000_00FF_0000_00FF
        let high: UInt64 = 0x000F_4240_0000_0064
        let low: UInt64 = 0x0000_2710_0000_0001
        value = (((value & mask) &* high)
            &+ (((value >> 16) & mask) &* low)) >> 32
        return UInt32(truncatingIfNeeded: value)
    }

    /// Ten to the `exponent`, exactly as the standard library would round it.
    ///
    /// Spelled out rather than computed: multiplying ten to the twenty-second
    /// into itself rounds at each step, which leaves `1e308` one unit in the
    /// last place away from what `strtod` produces. A written literal is
    /// rounded by the compiler, so one multiply is enough.
    ///
    /// Twenty-three per line keeps this readable. Every entry past 22 is the
    /// rounding the compiler chose for that literal, which is why the values
    /// cannot be derived from each other.
    private static let powersOfTen: [Double] = [
        1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
        1e23, 1e24, 1e25, 1e26, 1e27, 1e28, 1e29, 1e30, 1e31, 1e32, 1e33, 1e34, 1e35, 1e36, 1e37, 1e38, 1e39, 1e40, 1e41, 1e42, 1e43, 1e44, 1e45,
        1e46, 1e47, 1e48, 1e49, 1e50, 1e51, 1e52, 1e53, 1e54, 1e55, 1e56, 1e57, 1e58, 1e59, 1e60, 1e61, 1e62, 1e63, 1e64, 1e65, 1e66, 1e67, 1e68,
        1e69, 1e70, 1e71, 1e72, 1e73, 1e74, 1e75, 1e76, 1e77, 1e78, 1e79, 1e80, 1e81, 1e82, 1e83, 1e84, 1e85, 1e86, 1e87, 1e88, 1e89, 1e90, 1e91,
        1e92, 1e93, 1e94, 1e95, 1e96, 1e97, 1e98, 1e99, 1e100, 1e101, 1e102, 1e103, 1e104, 1e105, 1e106, 1e107, 1e108, 1e109, 1e110, 1e111, 1e112, 1e113, 1e114,
        1e115, 1e116, 1e117, 1e118, 1e119, 1e120, 1e121, 1e122, 1e123, 1e124, 1e125, 1e126, 1e127, 1e128, 1e129, 1e130, 1e131, 1e132, 1e133, 1e134, 1e135, 1e136, 1e137,
        1e138, 1e139, 1e140, 1e141, 1e142, 1e143, 1e144, 1e145, 1e146, 1e147, 1e148, 1e149, 1e150, 1e151, 1e152, 1e153, 1e154, 1e155, 1e156, 1e157, 1e158, 1e159, 1e160,
        1e161, 1e162, 1e163, 1e164, 1e165, 1e166, 1e167, 1e168, 1e169, 1e170, 1e171, 1e172, 1e173, 1e174, 1e175, 1e176, 1e177, 1e178, 1e179, 1e180, 1e181, 1e182, 1e183,
        1e184, 1e185, 1e186, 1e187, 1e188, 1e189, 1e190, 1e191, 1e192, 1e193, 1e194, 1e195, 1e196, 1e197, 1e198, 1e199, 1e200, 1e201, 1e202, 1e203, 1e204, 1e205, 1e206,
        1e207, 1e208, 1e209, 1e210, 1e211, 1e212, 1e213, 1e214, 1e215, 1e216, 1e217, 1e218, 1e219, 1e220, 1e221, 1e222, 1e223, 1e224, 1e225, 1e226, 1e227, 1e228, 1e229,
        1e230, 1e231, 1e232, 1e233, 1e234, 1e235, 1e236, 1e237, 1e238, 1e239, 1e240, 1e241, 1e242, 1e243, 1e244, 1e245, 1e246, 1e247, 1e248, 1e249, 1e250, 1e251, 1e252,
        1e253, 1e254, 1e255, 1e256, 1e257, 1e258, 1e259, 1e260, 1e261, 1e262, 1e263, 1e264, 1e265, 1e266, 1e267, 1e268, 1e269, 1e270, 1e271, 1e272, 1e273, 1e274, 1e275,
        1e276, 1e277, 1e278, 1e279, 1e280, 1e281, 1e282, 1e283, 1e284, 1e285, 1e286, 1e287, 1e288, 1e289, 1e290, 1e291, 1e292, 1e293, 1e294, 1e295, 1e296, 1e297, 1e298,
        1e299, 1e300, 1e301, 1e302, 1e303, 1e304, 1e305, 1e306, 1e307, 1e308,
    ]

    @inline(always)
    static func powerOfTen(_ exponent: Int) -> Double {
        exponent < powersOfTen.count ? powersOfTen[exponent] : 0
    }
}
