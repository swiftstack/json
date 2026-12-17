// MARK: - Eisel-Lemire

/// Correctly rounded decimal-to-binary conversion.
///
/// `w * 10^q` is `w * 5^q * 2^q`, and the powers of two are exact in binary:
/// only `5^q` needs a wide approximation. Multiplying `w` by a cached 128-bit
/// power of five keeps enough bits to decide the rounding in one step, which a
/// `Double` power of ten cannot: it is already rounded, so the product rounds
/// twice and lands one unit in the last place off.
///
/// This is the algorithm of fast_float (Eisel-Lemire). The fast path for
/// exactly representable cases stays in `parseNumberPrefix`; this handles the
/// rest, and reports when even it cannot decide (`power2 < 0`), for the
/// caller to finish with the standard library.

extension JSON {
    struct AdjustedMantissa {
        var mantissa: UInt64 = 0
        /// Biased binary exponent, already in IEEE form.
        var power2: Int32 = 0
    }

    /// `w * 10^q`, as an IEEE mantissa and biased exponent.
    ///
    /// A negative `power2` means the rounding could not be decided from the
    /// 128-bit product: the value is the one the caller must recompute.
    static func computeFloat(_ q: Int, _ w: UInt64) -> AdjustedMantissa {
        var answer = AdjustedMantissa()
        guard w != 0, q >= smallestPowerOfFive else {
            return answer // zero
        }
        guard q <= 308 else {
            return .init(mantissa: 0, power2: 0x7FF) // infinity
        }

        let lz = w.leadingZeroBitCount
        let w = w << lz
        let product = computeProductApproximation(q, w)

        let upperbit = Int(product.high >> 63)
        let shift = upperbit + 64 - 52 - 3
        answer.mantissa = product.high >> UInt64(shift)
        answer.power2 = binaryExponent(q) + Int32(upperbit) - Int32(lz) + 1023

        if answer.power2 <= 0 {
            // A subnormal, or zero.
            guard -answer.power2 + 1 < 64 else {
                return .init(mantissa: 0, power2: 0)
            }
            answer.mantissa >>= UInt64(-answer.power2 + 1)
            answer.mantissa += answer.mantissa & 1
            answer.mantissa >>= 1
            answer.power2 = answer.mantissa < (1 << 52) ? 0 : 1
            return answer
        }

        // Halfway between two values with an even basis rounds down. Only
        // possible while 5^q fits one word, which is why the range is narrow.
        if product.low <= 1,
           q >= -4, q <= 23,
           answer.mantissa & 3 == 1 {
            if answer.mantissa << UInt64(shift) == product.high {
                answer.mantissa &= ~1
            }
        }

        answer.mantissa += answer.mantissa & 1
        answer.mantissa >>= 1
        if answer.mantissa >= (2 << 52) {
            answer.mantissa = 1 << 52
            answer.power2 += 1
        }
        answer.mantissa &= ~(UInt64(1) << 52)
        if answer.power2 >= 0x7FF {
            return .init(mantissa: 0, power2: 0x7FF)
        }
        return answer
    }

    /// The 128-bit product of `w` and 5^q, refined when its top bits are all
    /// ones (the case where truncation could change the rounding).
    static func computeProductApproximation(
        _ q: Int,
        _ w: UInt64
    ) -> (high: UInt64, low: UInt64) {
        let index = 2 &* (q &- smallestPowerOfFive)
        var first = w.multipliedFullWidth(by: powersOfFive[index])
        // 52 explicit bits + implicit + 2 for rounding, as in fast_float.
        let precisionMask: UInt64 = .max >> 55
        if first.high & precisionMask == precisionMask {
            let second = w.multipliedFullWidth(by: powersOfFive[index &+ 1])
            first.low &+= second.high
            if second.high > first.low {
                first.high &+= 1
            }
        }
        return (first.high, first.low)
    }

    /// floor(q * log2(5)) + q + 63, without a logarithm.
    ///
    /// `152170 / 65536` is log2(5) to within the fixed point's precision; the
    /// bias keeps the shift non-negative for negative `q`.
    @inline(always)
    static func binaryExponent(_ q: Int) -> Int32 {
        Int32(((152170 + 65536) &* q + (2048 * 65536)) >> 16) - 2048 + 63
    }

    /// The double for mantissa `w` and decimal exponent `q`.
    ///
    /// The exact range of Clinger's fast path keeps its single multiply or
    /// divide; everything else goes through Eisel-Lemire, and the rare
    /// undecidable case returns nil for the caller to finish.
    static func double(
        _ w: UInt64,
        exponent q: Int,
        negative: Bool
    ) -> Double? {
        if w <= (1 << 53), q >= -22, q <= 22 {
            let power = powerOfTen(q >= 0 ? q : -q)
            let value = q >= 0 ? Double(w) * power : Double(w) / power
            return negative ? -value : value
        }
        let am = computeFloat(q, w)
        guard am.power2 >= 0 else { return nil }
        var bits = am.mantissa | UInt64(am.power2) << 52
        if negative { bits |= 1 << 63 }
        return Double(bitPattern: bits)
    }
}
