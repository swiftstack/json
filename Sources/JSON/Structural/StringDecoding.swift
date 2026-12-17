import ASCII
import UniqueString

// MARK: - Result

extension JSON {
    /// Outcome of decoding the bytes between two string delimiters.
    ///
    /// Whatever comes out is valid UTF-8: the document was validated in the
    /// first pass, and escapes expand to whole scalar values. The raw span
    /// cannot stand in for the result anyway: `\u00e9` is six ASCII bytes and
    /// two bytes of output.
    public enum StringDecoding: ~Copyable, Sendable {
        /// Decoded content, and whether any escape sequence was expanded.
        ///
        /// The text is a `UniqueString`: short values stay inline, long ones
        /// own their bytes, and no `String` is materialized unless the caller
        /// asks for one.
        case valid(bytes: UniqueString, hadEscapes: Bool)
        /// The body is malformed at `offset`, counted from the body start.
        case invalid(offset: Int)
    }
}

// MARK: - Decoder

extension JSON {
    /// Decodes the bytes of a string body, that is everything between the two
    /// quotes.
    ///
    /// The document was validated as UTF-8 in the first pass, so the body is
    /// not validated again here: this decodes escape syntax only, as
    /// simdjson's stage 2 does. A body without a backslash is its own content.
    public static func decodeStringBody(_ body: Span<UInt8>) -> JSON.StringDecoding {
        // Span is not a Collection, so no `contains`: index it directly.
        var hasBackslash = false
        for i in 0..<body.count {
            if body[i] == .backslash {
                hasBackslash = true
                break
            }
        }
        if !hasBackslash {
            return .valid(bytes: UniqueString(copying: body), hadEscapes: false)
        }

        // The decoded body is never longer than the input, so one exact
        // allocation is enough and the appends below never grow it.
        var output = UniqueArray<UInt8>(capacity: body.count)

        var index = 0
        while index < body.count {
            let byte = body[index]
            guard byte == .backslash else {
                output.append(byte)
                index &+= 1
                continue
            }

            // A trailing backslash has nothing to escape.
            guard index &+ 1 < body.count else {
                return .invalid(offset: index)
            }
            switch body[index &+ 1] {
            case .quote: output.append(.quote)
            case .backslash: output.append(.backslash)
            case .slash: output.append(.slash)
            case .b: output.append(.bs)
            case .f: output.append(.ff)
            case .n: output.append(.lf)
            case .r: output.append(.cr)
            case .t: output.append(.ht)
            case .u:
                guard let (scalar, width) = decodeUnicodeEscape(body, at: index &+ 2) else {
                    return .invalid(offset: index)
                }
                appendUTF8(scalar, to: &output)
                index &+= width
                continue
            default:
                return .invalid(offset: index &+ 1)
            }
            index &+= 2
        }

        return .valid(bytes: UniqueString(taking: output), hadEscapes: true)
    }
}

// MARK: - Unicode escapes

extension JSON {
    /// Reads `\uXXXX` at `start` (already past the `u`) and returns the scalar
    /// plus how many bytes the escape consumed.
    ///
    /// A high surrogate must be followed by `\uXXXX` low surrogate; anything
    /// else is rejected, which is what RFC 8259 demands.
    private static func decodeUnicodeEscape(
        _ body: Span<UInt8>,
        at start: Int
    ) -> (scalar: UInt32, width: Int)? {
        guard let high = hexQuad(body, at: start) else { return nil }

        if high < 0xd800 || high > 0xdfff {
            return (high, 6)
        }
        // a lone low surrogate cannot start a pair
        guard high <= 0xdbff else { return nil }
        guard start &+ 6 < body.count,
              body[start &+ 4] == .backslash,
              body[start &+ 5] == .u,
              let low = hexQuad(body, at: start &+ 6),
              low >= 0xdc00, low <= 0xdfff
        else {
            return nil
        }
        let scalar = 0x10000
            &+ (high &- 0xd800) &<< 10
            &+ (low &- 0xdc00)
        return (scalar, 12)
    }

    /// Four hex digits at `start` as a code unit.
    private static func hexQuad(_ body: Span<UInt8>, at start: Int) -> UInt32? {
        guard start &+ 3 < body.count else { return nil }
        var value: UInt32 = 0
        for index in start...start &+ 3 {
            guard let digit = hexDigit(body[index]) else { return nil }
            value = value &<< 4 &+ UInt32(digit)
        }
        return value
    }

    @inline(always)
    private static func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case .zero...(.nine): return byte &- .zero
        case .a...(.f): return byte &- .a &+ 10
        case .A...(.F): return byte &- .A &+ 10
        default: return nil
        }
    }

    /// Writes the UTF-8 form of `scalar`, which the caller has already
    /// checked to be a valid scalar value.
    @inline(always)
    private static func appendUTF8(_ scalar: UInt32, to output: inout UniqueArray<UInt8>) {
        switch scalar {
        case 0x0000...0x007f:
            output.append(UInt8(truncatingIfNeeded: scalar))
        case 0x0080...0x07ff:
            output.append(UInt8(truncatingIfNeeded: 0xc0 | scalar >> 6))
            output.append(UInt8(truncatingIfNeeded: 0x80 | scalar & 0x3f))
        case 0x0800...0xffff:
            output.append(UInt8(truncatingIfNeeded: 0xe0 | scalar >> 12))
            output.append(UInt8(truncatingIfNeeded: 0x80 | (scalar >> 6) & 0x3f))
            output.append(UInt8(truncatingIfNeeded: 0x80 | scalar & 0x3f))
        default:
            output.append(UInt8(truncatingIfNeeded: 0xf0 | scalar >> 18))
            output.append(UInt8(truncatingIfNeeded: 0x80 | (scalar >> 12) & 0x3f))
            output.append(UInt8(truncatingIfNeeded: 0x80 | (scalar >> 6) & 0x3f))
            output.append(UInt8(truncatingIfNeeded: 0x80 | scalar & 0x3f))
        }
    }
}

