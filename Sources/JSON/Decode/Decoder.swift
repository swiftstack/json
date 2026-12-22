import ASCII
import Number
import UniqueString

// MARK: - Decoder

extension JSON {
    /// Reads values straight out of the input bytes.
    ///
    /// The decoder never builds a tree and never materialises a structural
    /// tape. It holds the document, the byte masks from the first pass, and a
    /// plain byte cursor. Every accessor consumes exactly the bytes of one
    /// value, and anything the model does not ask for is skipped by jumping to
    /// the matching closer in the masks — so an ignored field costs its
    /// brackets, not its bytes.
    ///
    /// `offset` is the only cursor. When the byte at `offset` is structural,
    /// it is found by asking the masks, which is a word lookup, not a scan.
    /// A cursor over one prepared document.
    ///
    /// This is simdjson's `document`: a cursor that owns nothing. The masks
    /// live in the prepared document, as a `parser` holds its buffers, and the
    /// decoder reaches them through a reference for the length of one decode.
    /// The reference makes the decoder non-escapable, so the compiler keeps
    /// it inside that decode without a manual lifetime convention.
    public struct Decoder: ~Escapable {
        /// The whole document, lent by the prepared document.
        ///
        /// A cursor is copied all the time (`Reader` makes one per lookup),
        /// so it cannot own the bytes: the owner is `JSON.Parsed`, which holds
        /// them in a `UniqueArray`, and this is the view onto them for the
        /// length of one decode.
        let input: Span<UInt8>
        /// Structural masks over the same bytes, borrowed from the prepared
        /// document.
        let index: Ref<JSON.StructuralIndex>
        /// Bounds the nesting the model may descend into.
        let limits: JSON.DecodeLimits

        var offset = 0
        /// Containers entered and not yet left at the cursor.
        ///
        /// Counted here rather than read from the index: the depth checkpoint
        /// is the tape's layout, and the decoder does not pay for it.
        var depth: Int32 = 0

        @_lifetime(copy input, copy index)
        init(
            input: Span<UInt8>,
            index: Ref<JSON.StructuralIndex>,
            limits: JSON.DecodeLimits
        ) {
            self.input = input
            self.index = index
            self.limits = limits
        }

        @_lifetime(copy input, copy index)
        init(
            input: Span<UInt8>,
            index: Ref<JSON.StructuralIndex>,
            limits: JSON.DecodeLimits,
            offset: Int,
            depth: Int32 = 0
        ) {
            self.input = input
            self.index = index
            self.limits = limits
            self.offset = offset
            self.depth = depth
        }

        /// Runs `body` with a decoder on the same document at `offset`.
        ///
        /// Taking the decoder apart to read at another offset and putting it
        /// back is what a copy would have done, written out: the masks cannot
        /// be duplicated, and a cursor at another byte is the same document.
        mutating func withDecoder<R>(
            at offset: Int,
            _ body: (inout JSON.Decoder) -> R
        ) -> R {
            let saved = self.offset
            self.offset = offset
            defer { self.offset = saved }
            return body(&self)
        }

        // MARK: Positioning

        /// Enters one container, failing when it nests past the limit.
        mutating func enterContainer() throws {
            guard depth < limits.maxDepth else {
                throw JSON.DecodeError.tooDeep(offset: offset)
            }
            depth &+= 1
        }

        /// Moves past whitespace.
        mutating func skipWhitespace() {
            while offset < input.count {
                switch byte(at: offset) {
                case .space, .ht, .lf, .cr: offset &+= 1
                default: return
                }
            }
        }

        /// Byte at the cursor, if any.
        var currentByte: UInt8? {
            offset < input.count ? byte(at: offset) : nil
        }

        /// Reads a byte the caller has already bounds-checked.
        ///
        /// The unchecked subscript keeps the safe span view as fast as a raw
        /// buffer; every call site checks `offset < input.count` (or an
        /// equivalent range bound) first.
        @inline(always)
        func byte(at offset: Int) -> UInt8 {
            input[unchecked: offset]
        }

        // MARK: Strings

        /// Reads a string value including its quotes, as decoded text.
        ///
        /// No `String` is built: the document was already validated as UTF-8
        /// in the first pass, so a caller that only stores or compares the
        /// text can keep the `UniqueString` and skip a second UTF-8 scan.
        /// `String` is one call away in `String.decode(from:)`.
        public mutating func decodeString() throws -> UniqueString {
            skipWhitespace()
            guard offset < input.count, byte(at: offset) == .quote else {
                throw JSON.DecodeError.unexpectedToken(offset: offset)
            }
            let bodyStart = offset &+ 1
            guard let bounds = self.index.value.stringBounds(from: bodyStart)
            else {
                throw JSON.DecodeError.unexpectedEnd(offset: input.count)
            }
            let bodyEnd = bounds.end
            offset = bodyEnd &+ 1
            // No escape means the bytes are already the content: one copy
            // into the string, no intermediate array. The same mask walk
            // found the end and the escape, so asking costs nothing.
            if !bounds.hasEscape {
                return UniqueString(
                    copying: input.extracting(bodyStart..<bodyEnd))
            }

            let body = input.extracting(bodyStart..<bodyEnd)
            switch JSON.decodeStringBody(body) {
            case .invalid(let inner):
                throw JSON.DecodeError.invalidString(offset: bodyStart &+ inner)
            case .valid(let bytes, _):
                return bytes
            }
        }

        /// Reads a string value as `JSON.Text`.
        ///
        /// An unescaped body is not copied: the value is the range of the
        /// document. Only an escaped body is decoded into owned bytes.
        public mutating func decodeText() throws -> JSON.Text {
            skipWhitespace()
            guard offset < input.count, byte(at: offset) == .quote else {
                throw JSON.DecodeError.unexpectedToken(offset: offset)
            }
            let bodyStart = offset &+ 1
            guard let bounds = self.index.value.stringBounds(from: bodyStart)
            else {
                throw JSON.DecodeError.unexpectedEnd(offset: input.count)
            }
            offset = bounds.end &+ 1
            if !bounds.hasEscape {
                return JSON.Text(borrowed: bodyStart..<bounds.end)
            }
            let body = input.extracting(bodyStart..<bounds.end)
            switch JSON.decodeStringBody(body) {
            case .invalid(let inner):
                throw JSON.DecodeError.invalidString(offset: bodyStart &+ inner)
            case .valid(let text, _):
                return JSON.Text(owned: text)
            }
        }

        /// Reads a string and reports whether it equals `expected`, without
        /// building a `String` for the key.
        ///
        /// A key is compared far more often than it is stored: every lookup
        /// walks names it does not want. Materialising each one costs a
        /// string copy, an escape expansion and a UTF-8 check, so the common
        /// case here compares the raw span directly and only falls back to
        /// decoding when the bytes cannot match or contain escapes.
        ///
        /// Advances past the string whether or not it matched, so the caller
        /// can keep walking from the same place either way.
        public mutating func stringEquals(_ expected: Span<UInt8>) -> Bool {
            skipWhitespace()
            guard offset < input.count, byte(at: offset) == .quote else {
                return false
            }
            let bodyStart = offset &+ 1
            guard let bounds = self.index.value.stringBounds(from: bodyStart)
            else {
                return false
            }
            let bodyEnd = bounds.end

            // An escaped body decodes to different bytes than it shows, so it
            // cannot be compared in place; those are rare, so they decode.

            // Whichever way it goes, the cursor ends up past the closing
            // quote: a mismatch is not an error, it is a key to walk over.
            offset = bodyEnd &+ 1

            if !bounds.hasEscape {
                guard bodyEnd &- bodyStart == expected.count else {
                    return false
                }
                return bytesEqual(
                    from: bodyStart,
                    to: bodyEnd,
                    expected)
            }

            // An escaped key cannot be compared in place: decode this one
            // and compare the two UTF-8 strings.
            var nested = JSON.Decoder(
                input: input,
                index: index,
                limits: limits,
                offset: bodyStart &- 1)
            guard let decoded = try? nested.decodeString() else {
                return false
            }
            return decoded.withUTF8Span { actual in
                spansEqual(actual, expected)
            }
        }

        /// True when `start..<end` of the document equals `expected`.
        ///
        /// Compares `start..<end` of the document with `expected`.
        ///
        /// Both sides are contiguous byte spans; the caller guarantees the
        /// range is inside the document and has the same length as `expected`.
        @inline(always)
        func bytesEqual(
            from start: Int,
            to end: Int,
            _ expected: Span<UInt8>
        ) -> Bool {
            let count = end &- start
            guard count >= 8 else {
                return bytesEqualTail(
                    from: start,
                    to: end,
                    expected)
            }
            // One buffer access for the whole compare, then a word at a
            // time: the per-byte loop paid a bounds check and an index
            // calculation per byte, and a key compare is on every field.
            return input.withUnsafeBufferPointer { input in
                expected.withUnsafeBufferPointer { expected in
                    guard let inputBase = input.baseAddress,
                          let expectedBase = expected.baseAddress else {
                        return false
                    }
                    let inputRaw = UnsafeRawPointer(inputBase)
                    let expectedRaw = UnsafeRawPointer(expectedBase)
                    var position = 0
                    while position &+ 8 <= count {
                        let lhs = inputRaw
                            .advanced(by: start &+ position)
                            .loadUnaligned(as: UInt64.self)
                        let rhs = expectedRaw
                            .advanced(by: position)
                            .loadUnaligned(as: UInt64.self)
                        guard lhs == rhs else { return false }
                        position &+= 8
                    }
                    while position < count {
                        guard inputBase[start &+ position]
                            == expectedBase[position] else {
                            return false
                        }
                        position &+= 1
                    }
                    return true
                }
            }
        }

        /// The byte-at-a-time compare for a body shorter than one word.
        @inline(always)
        private func bytesEqualTail(
            from start: Int,
            to end: Int,
            _ expected: Span<UInt8>
        ) -> Bool {
            let count = end &- start
            var position = 0
            while position < count {
                guard byte(at: start &+ position)
                    == expected[unchecked: position] else {
                    return false
                }
                position &+= 1
            }
            return true
        }

        // MARK: Numbers

        /// Reads a number, keeping integers exact when they fit.
        public mutating func decodeNumber() throws -> Number.Value {
            skipWhitespace()
            let start = offset
            // One pass: the value and the extent come from the same scan.
            guard let parsed = Number.parsePrefix(
                input.extracting(start..<input.count))
            else {
                throw JSON.DecodeError.invalidNumber(offset: start)
            }
            offset = start &+ parsed.end
            return parsed.value
        }

        /// Advances past a number without converting it.
        ///
        /// Accepts exactly the syntax `decodeNumber` accepts, but never adds
        /// up the digits and never builds a `Double`: a value too large to
        /// represent is still skipped correctly. The cursor must be on the
        /// first byte of the number.
        mutating func skipNumber() throws {
            let start = offset
            var position = start
            if position < input.count, byte(at: position) == .hyphenMinus {
                position &+= 1
            }
            guard position < input.count, isDigit(byte(at: position)) else {
                throw JSON.DecodeError.invalidNumber(offset: start)
            }
            if byte(at: position) == .zero {
                position &+= 1
            } else {
                while position < input.count, isDigit(byte(at: position)) { position &+= 1 }
            }

            if position < input.count, byte(at: position) == .period {
                position &+= 1
                guard position < input.count, isDigit(byte(at: position)) else {
                    throw JSON.DecodeError.invalidNumber(offset: start)
                }
                while position < input.count, isDigit(byte(at: position)) { position &+= 1 }
            }
            if position < input.count,
               byte(at: position) == .e || byte(at: position) == .E {
                position &+= 1
                if position < input.count,
                   byte(at: position) == .plus || byte(at: position) == .hyphenMinus {
                    position &+= 1
                }
                guard position < input.count, isDigit(byte(at: position)) else {
                    throw JSON.DecodeError.invalidNumber(offset: start)
                }
                while position < input.count, isDigit(byte(at: position)) { position &+= 1 }
            }

            offset = position
        }

        /// Consumes `literal` if the cursor is on it.
        ///
        /// Four bytes are read as one word and compared at once, the way
        /// simdjson's `str4ncmp` does, so a literal costs one compare and
        /// allocates nothing. A five-byte literal is compared from its second
        /// byte, which keeps it within one word; the first byte is already
        /// implied by the byte that selected this branch.
        ///
        /// The byte after the literal must end it — simdjson's
        /// `is_not_structural_or_whitespace`. Without that check `truex`
        /// starts with `true` and passes as `true`.
        enum Literal {
            case trueValue
            case falseValue
            case nullValue

            var count: Int {
                switch self {
                case .trueValue, .nullValue: 4
                case .falseValue: 5
                }
            }

            var firstByte: UInt8 {
                switch self {
                case .trueValue: 0x74
                case .falseValue: 0x66
                case .nullValue: 0x6e
                }
            }

            /// The word compared at the cursor, after the first byte when the
            /// literal is five bytes long.
            var word: UInt32 {
                switch self {
                case .trueValue: 0x65757274
                case .falseValue: 0x65736c61
                case .nullValue: 0x6c6c756e
                }
            }
        }

        mutating func consumeLiteral(_ literal: Literal) -> Bool {
            let start = offset
            let count = literal.count
            let end = start &+ count
            guard end <= input.count else { return false }
            guard byte(at: start) == literal.firstByte else { return false }
            let skipped = count == 5 ? 1 : 0
            let word = UInt32(byte(at: start &+ skipped))
                | UInt32(byte(at: start &+ skipped &+ 1)) &<< 8
                | UInt32(byte(at: start &+ skipped &+ 2)) &<< 16
                | UInt32(byte(at: start &+ skipped &+ 3)) &<< 24
            guard word == literal.word else { return false }
            guard end == input.count || Self.isDelimiter(byte(at: end)) else {
                return false
            }
            offset = end
            return true
        }

        /// True for the bytes that may follow a value.
        ///
        /// A literal is only a literal if it ends: the space, the control
        /// whitespace JSON allows, and the structural characters. Anything
        /// else means the token ran on, and the literal was its prefix.
        @inline(always)
        static func isDelimiter(_ byte: UInt8) -> Bool {
            switch byte {
            case .space, .ht, .lf, .cr, .comma, .colon,
                 .openBrace, .closeBrace, .openBracket, .closeBracket:
                return true
            default:
                return false
            }
        }

        @inline(always)
        func isDigit(_ byte: UInt8) -> Bool {
            byte >= .zero && byte <= .nine
        }

        // MARK: Skipping

        /// Advances past the value at the cursor without decoding it.
        ///
        /// A container is skipped by asking the masks where it ends, so the
        /// cost depends on how many brackets it holds, never on its contents.
        public mutating func skipValue() throws {
            skipWhitespace()
            guard offset < input.count else {
                throw JSON.DecodeError.unexpectedEnd(offset: input.count)
            }
            switch byte(at: offset) {
            case .openBrace:
                guard let end = self.index.value.containerEnd(from: offset) else {
                    throw JSON.DecodeError.unexpectedEnd(offset: input.count)
                }
                offset = end
            case .openBracket:
                guard let end = self.index.value.containerEnd(from: offset) else {
                    throw JSON.DecodeError.unexpectedEnd(offset: input.count)
                }
                offset = end
            case .quote:
                let bodyStart = offset &+ 1
                guard let end = self.index.value.stringBounds(from: bodyStart)?.end
                else {
                    throw JSON.DecodeError.unexpectedEnd(offset: input.count)
                }
                offset = end &+ 1
            case .t:
                guard consumeLiteral(.trueValue) else {
                    throw JSON.DecodeError.unexpectedToken(offset: offset)
                }
            case .f:
                guard consumeLiteral(.falseValue) else {
                    throw JSON.DecodeError.unexpectedToken(offset: offset)
                }
            case .n:
                guard consumeLiteral(.nullValue) else {
                    throw JSON.DecodeError.unexpectedToken(offset: offset)
                }
            default:
                // Only the end of the number matters here: no digits are
                // added up and no double is built for a value nobody reads.
                try skipNumber()
            }
        }
    }
}

@inline(always)
private func spansEqual(_ lhs: Span<UInt8>, _ rhs: Span<UInt8>) -> Bool {
    guard lhs.count == rhs.count else { return false }
    var position = 0
    while position < lhs.count {
        guard lhs[unchecked: position] == rhs[unchecked: position] else {
            return false
        }
        position &+= 1
    }
    return true
}
