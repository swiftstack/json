import ASCII

// MARK: - Layout

/// Input bytes per word. One bit per byte: sixty-four input bytes to a
/// `UInt64`, the layout simdjson uses, so every position question is a shift.
let wordSize = 64

/// Word holding byte `offset`.
@inline(always)
func wordIndex(_ offset: Int) -> Int { offset >> 6 }

/// Bit for byte `offset` within its word.
@inline(always)
func wordBit(_ offset: Int) -> UInt64 { 1 &<< UInt64(offset & 63) }

// MARK: - Bit helpers

extension UInt64 {
    /// Broadcasts a byte to every lane.
    @inline(always)
    static func splat(_ byte: UInt8) -> UInt64 {
        UInt64(byte) &* 0x0101_0101_0101_0101
    }

    /// Keeps the high bit of every lane whose byte is zero.
    ///
    /// Borrow-free per lane: clearing bit 7 and adding `0x7f` can never
    /// carry into the neighbouring lane, and any lane that is not zero
    /// ends up with a bit outside `0x7f` after the add.
    @inline(always)
    static func equalZero(_ value: UInt64) -> UInt64 {
        let low = value & 0x7f7f_7f7f_7f7f_7f7f
        let high = value & 0x8080_8080_8080_8080
        return ~((low &+ 0x7f7f_7f7f_7f7f_7f7f) | high)
            & 0x8080_8080_8080_8080
    }

    /// High bit per lane equal to `byte`.
    @inline(always)
    static func equal(_ value: UInt64, _ byte: UInt8) -> UInt64 {
        equalZero(value ^ splat(byte))
    }

    /// One bit per byte equal to `byte`, byte `i` becoming bit `i`.
    ///
    /// The comparison is a single vector instruction. Written with
    /// `unsafeBitCast` rather than a vector built from an array: the array
    /// form allocates, and that alone made an earlier attempt thirteen times
    /// slower than the scalar path.
    @inline(always)
    static func flat(_ value: UInt64, _ byte: UInt8) -> UInt64 {
        let lanes = unsafeBitCast(value, to: SIMD8<UInt8>.self)
        let hits = lanes .== SIMD8<UInt8>(repeating: byte)
        // A true lane is eight one-bits. Keeping the low bit of each byte and
        // then folding the eight bytes into one is simdjson's `to_bitmask`,
        // which narrows the same way with `vpaddq`.
        let masked = unsafeBitCast(hits, to: UInt64.self) & 0x0101_0101_0101_0101
        // With one bit per byte the bytes no longer overlap, so a multiply
        // gathers them into the top byte in one instruction.
        return (masked &* 0x0102_0408_1020_4080) >> 56
    }

    /// Flips every bit at and after each set bit.
    @inline(always)
    static func prefixXOR(_ mask: UInt64) -> UInt64 {
        var result = mask
        result ^= result &<< 1
        result ^= result &<< 2
        result ^= result &<< 4
        result ^= result &<< 8
        result ^= result &<< 16
        result ^= result &<< 32
        return result
    }
}

/// Masks the bytes `0...last` (inclusive) of a word.
@inline(always)
private func prefixMask(_ last: Int) -> UInt64 {
    last >= wordSize - 1
        ? ~0
        : (1 &<< UInt64(last &+ 1)) &- 1
}

/// 64-bit population count. Compiles to `cnt` on ARM, `popcnt` on x86.
@inline(always)
private func popcount(_ bits: UInt64) -> Int32 {
    Int32(bits.nonzeroBitCount)
}

// MARK: - StructuralIndex

extension JSON {
    /// Result of the first pass over the input.
    ///
    /// Every byte of input leaves one structural bit behind: string
    /// delimiters and escapes in one word, container brackets in two more,
    /// plus the running depth. Each word covers eight input bytes and keeps
    /// its own depth, so a lookup never walks a block.
    public struct StructuralIndex: Sendable {
        /// One allocation for every mask.
        ///
        /// simdjson keeps a single flat index buffer and reuses it; the same
        /// idea here: the six masks live one after another in one array
        /// instead of six separate ones, so a document of `n` bytes costs one
        /// allocation per index rather than six.
        var storage: [UInt64]
        /// Number of input bytes covered by the index.
        public let count: Int
        /// Words per mask.
        public private(set) var wordCount: Int
        /// Whether the `shape` and `string` masks were filled.
        ///
        /// Only `StructuralTape` reads them; a document prepared for decoding
        /// uses the lean layout and does not pay for their computation,
        /// stores or storage.
        public let hasShapeMasks: Bool

        /// Offset of one mask inside `storage`.
        private enum Mask {
            /// Delimiters and the bytes a backslash covers, together: what
            /// `stringBounds` needs, since any set bit inside a body is an
            /// escape.
            static let quote = 0
            /// Delimiters only. A shielded quote is not here, so a scan for
            /// the end of a string never stops on one.
            static let delimiter = 1
            static let open = 2
            static let close = 3
            /// First region after the common four in the full layout.
            static let shape = 4
            static let string = 5
        }

        /// Which masks a layout keeps.
        ///
        /// The choice is a generic parameter rather than a runtime flag, so
        /// the fill loop is compiled once per layout with no branch in it.
        private protocol IndexLayout {
            static var regions: Int { get }
            static var storesShape: Bool { get }
            static var storesDepth: Bool { get }
            static var depth: Int { get }
        }

        private enum DecodeLayout: IndexLayout {
            static let regions = 4
            static let storesShape = false
            static let storesDepth = false
            static let depth = 0
        }

        private enum TapeLayout: IndexLayout {
            static let regions = 6
            static let storesShape = true
            static let storesDepth = true
            static let depth = 6
        }

        /// Region of the packed depth checkpoints.
        private var depthRegion: Int {
            hasShapeMasks ? TapeLayout.depth : DecodeLayout.depth
        }

        /// Where mask `mask` starts inside `storage`.
        @inline(always)
        private func offset(_ mask: Int) -> Int {
            mask &* wordCount
        }

        /// One mask word. `depth` holds two checkpoints per `UInt64`.
        @inline(always)
        private func maskWord(_ mask: Int, _ index: Int) -> UInt64 {
            storage[offset(mask) &+ index]
        }

        /// A window onto one mask, so a reader can index it like an array.
        ///
        /// Computed rather than stored: a `Span` may not outlive the value it
        /// borrows, and storing one would force the whole index to stop being
        /// escapable. The slice costs nothing at runtime.
        @_lifetime(borrow self)
        private func mask(_ mask: Int) -> Span<UInt64> {
            let start = offset(mask)
            return storage.span.extracting(start..<(start &+ wordCount))
        }

        /// One bit per byte: string delimiters and escapes inside strings.
        public var quoteWords: Span<UInt64> {
            @_lifetime(borrow self)
            borrowing get { mask(Mask.quote) }
        }

        /// One bit per byte: where the byte opens a container.
        public var openWords: Span<UInt64> {
            @_lifetime(borrow self)
            borrowing get { mask(Mask.open) }
        }

        /// One bit per byte: where the byte closes a container.
        public var closeWords: Span<UInt64> {
            @_lifetime(borrow self)
            borrowing get { mask(Mask.close) }
        }

        /// One bit per byte: shape characters, strings not yet removed.
        public var shapeWords: Span<UInt64> {
            @_lifetime(borrow self)
            borrowing get {
                precondition(hasShapeMasks, "shape masks are tape-only")
                return mask(Mask.shape)
            }
        }

        /// One bit per byte: bytes strictly inside a string.
        public var stringWords: Span<UInt64> {
            @_lifetime(borrow self)
            borrowing get {
                precondition(hasShapeMasks, "string masks are tape-only")
                return mask(Mask.string)
            }
        }

        /// Container depth at the start of `index`.
        public func depthCheckpoint(_ index: Int) -> Int32 {
            precondition(hasShapeMasks, "depth checkpoints are in the full layout")
            let packed = maskWord(depthRegion, index &>> 1)
            let half = index & 1
            return Int32(truncatingIfNeeded: (packed &>> (half &* 32)))
        }

        /// `length` is the number of input bytes, `tail` the last word length.
        ///
        /// Throws `JSON.DecodeError.invalidUTF8` when the bytes are not
        /// well-formed UTF-8: validation runs in the same walk as the masks,
        /// as it does in simdjson's stage 1.
        public init(
            words: Span<UInt64>,
            length: Int,
            tail: Int,
            storingShape: Bool = true
        ) throws {
            // `words` holds eight `UInt64` per sixty-four byte word.
            let wordCount = max(words.count / 8, 1)
            self.count = length
            self.wordCount = wordCount
            self.hasShapeMasks = storingShape
            // Depth needs half a word per entry, so it packs two per `UInt64`,
            // and only the full layout has it.
            let regions = storingShape ? TapeLayout.regions : DecodeLayout.regions
            let depthWords = storingShape ? max((wordCount &+ 1) / 2, 1) : 0
            self.storage = [UInt64](
                repeating: 0,
                count: regions &* wordCount &+ depthWords)
            if storingShape {
                try self.fill(from: words, tail: tail, layout: TapeLayout.self)
            } else {
                try self.fill(from: words, tail: tail, layout: DecodeLayout.self)
            }
        }

        private mutating func fill<L: IndexLayout>(
            from words: Span<UInt64>,
            tail: Int,
            layout: L.Type
        ) throws {
            let wordCount = max(words.count / 8, 1)
            var depth: Int32 = 0
            // Carried between words: a string may still be open, and the first
            // byte may be shielded by a backslash from the previous word.
            var insideBefore: UInt64 = 0
            var firstIsEscaped: UInt64 = 0
            var utf8 = UTF8Scanner()
            let oddBits: UInt64 = 0xAAAA_AAAA_AAAA_AAAA

            for index in 0..<wordCount {
                let isLast = index == wordCount &- 1
                let wordTail = isLast ? tail : wordSize
                let live = prefixMask(wordTail &- 1)

                // Validate the same bytes the masks are built from: one pass
                // over the document, as in simdjson's stage 1.
                for part in 0..<8 {
                    let start = part &* 8
                    guard start < wordTail else { break }
                    if let error = utf8.scan(
                        words[index &* 8 &+ part],
                        count: min(8, wordTail &- start),
                        at: index &* wordSize &+ start
                    ) {
                        throw JSON.DecodeError.invalidUTF8(offset: error)
                    }
                }

                let backslashes = gather(words, index, .backslash) & live
                let quotes = gather(words, index, .quote) & live
                let opens = (gather(words, index, .openBracket)
                    | gather(words, index, .openBrace)) & live
                let closes = (gather(words, index, .closeBracket)
                    | gather(words, index, .closeBrace)) & live


                // Straight port of simdjson's string scanner, no loop. The
                // escape scanner looks at every backslash without asking
                // whether a string is running; a stray backslash in open air
                // is the string decoder's problem, not the index's.
                let potential = backslashes & ~firstIsEscaped & live
                // Adding the odd bits before the subtraction makes the borrow
                // stop at a run boundary, so runs of different length are told
                // apart without a branch.
                let evenSeries = ((potential &<< 1) | oddBits) &- potential
                let codes = evenSeries ^ oddBits
                let escaped = (codes ^ (backslashes | firstIsEscaped)) | backslashes
                firstIsEscaped = (codes & backslashes) >> 63

                // Real quotes, then prefix-xor: it flips on the opening quote
                // and off the closing one, so what stays set is the body.
                let realQuotes = quotes & ~escaped & live
                let spans = (UInt64.prefixXOR(realQuotes) ^ insideBefore) & live

                // simdjson's `string_tail`: prefix-xor flips on the opening
                // quote and off the closing one, so xor-ing the quotes back
                // leaves exactly the bytes between them.
                // simdjson keeps two of these: `string_tail` (everything but the
                // opening quote) decides structure, and `string_content`
                // (inside, quotes dropped) decides what is text. The tape needs
                // the second, so a shielded comma never becomes structural.
                let inside = spans ^ realQuotes

                let quoteBits = (quotes | escaped) & live
                let delimiterBits = realQuotes
                // A shielded byte is inert wherever it sits, so a bracket that
                // a backslash covers does not open or close anything.
                let inert = inside | escaped
                let openBits = opens & ~inert & live
                let closeBits = closes & ~inert & live

                storage[offset(Mask.quote) &+ index] = quoteBits
                storage[offset(Mask.delimiter) &+ index] = delimiterBits
                // Tape-only masks: never computed, never stored, and their
                // storage is not even allocated in the decode layout.
                if L.storesShape {
                    let operators = classifyOperator(words, index) & live
                    storage[offset(Mask.shape) &+ index] = (operators | opens | closes) & live
                    storage[offset(Mask.string) &+ index] = (spans & ~realQuotes) & live
                }
                storage[offset(Mask.open) &+ index] = openBits
                storage[offset(Mask.close) &+ index] = closeBits
                if L.storesDepth {
                    // Two depths share a word, low half first.
                    let depthAt = offset(L.depth) &+ (index &>> 1)
                    let shift = UInt64(index & 1) &* 32
                    storage[depthAt] = (storage[depthAt]
                        & ~(0xFFFF_FFFF &<< shift))
                        | (UInt64(bitPattern: Int64(depth)) &<< shift)
                }
                depth &+= popcount(openBits) &- popcount(closeBits)
                insideBefore = spans & 0x8000_0000_0000_0000 != 0 ? ~0 : 0
                // A trailing backslash shields the first byte of the next
                // word, unless that backslash is itself shielded: `\\` at the
                // end of a word escapes nothing beyond itself. Set above, from
                // the escape characters that really escape.
            }
            if let error = utf8.finish() {
                throw JSON.DecodeError.invalidUTF8(offset: error)
            }
        }

        /// Bit positions of the bytes that hold one of the four brackets.
        static let openBracketBits = UInt64.flat(0x5B5B_5B5B_5B5B_5B5B, .openBracket)
        static let closeBracketBits = UInt64.flat(0x5D5D_5D5D_5D5D_5D5D, .closeBracket)
        static let openBraceBits = UInt64.flat(0x7B7B_7B7B_7B7B_7B7B, .openBrace)
        static let closeBraceBits = UInt64.flat(0x7D7D_7D7D_7D7D_7D7D, .closeBrace)

        /// Brackets, braces, colon and comma, across one sixty-four byte word.
        ///
        /// simdjson does this with a table lookup, having one byte shuffle that
        /// both arm64 and x86 expose. Swift's `simd` overlay exposes the arm64
        /// one only, so the table would need an architecture switch here. The
        /// compares below are the portable form of the same idea and, being
        /// vector compares, no slower.
        @inline(always)
        private func classifyOperator(
            _ words: Span<UInt64>,
            _ index: Int
        ) -> UInt64 {
            let base = index &* 8
            let low = Self.classifyHalf(words, base)
            let high = Self.classifyHalf(words, base &+ 4)
            return low | high &<< 32
        }

        @inline(always)
        private static func classifyHalf(
            _ words: Span<UInt64>,
            _ base: Int
        ) -> UInt64 {
            let first = unsafeBitCast(
                SIMD2<UInt64>(words[base], words[base &+ 1]),
                to: SIMD16<UInt8>.self)
            let second = unsafeBitCast(
                SIMD2<UInt64>(words[base &+ 2], words[base &+ 3]),
                to: SIMD16<UInt8>.self)
            return classifyVector(first) | classifyVector(second) &<< 16
        }

        /// Which of the sixteen bytes are one of the six operators.
        ///
        /// Six compares rather than one table lookup. arm64 has a byte
        /// shuffle that would do this in a single instruction, but the `simd`
        /// overlay exposes it only there, and the same table on x86 would be
        /// `pshufb` behind another arch switch. Six `cmeq` against constant
        /// vectors compile everywhere, stay inside the vector unit, and cost
        /// less than walking the table a byte at a time.
        @inline(always)
        private static func classifyVector(_ v: SIMD16<UInt8>) -> UInt64 {
            let brace = (v .== SIMD16<UInt8>(repeating: .openBrace))
                .| (v .== SIMD16<UInt8>(repeating: .closeBrace))
            let bracket = (v .== SIMD16<UInt8>(repeating: .openBracket))
                .| (v .== SIMD16<UInt8>(repeating: .closeBracket))
            let separator = (v .== SIMD16<UInt8>(repeating: .colon))
                .| (v .== SIMD16<UInt8>(repeating: .comma))
            let hit = brace .| bracket .| separator
            // Pack sixteen boolean lanes into one bit each.
            let low = unsafeBitCast(hit, to: SIMD2<UInt64>.self)
            let gatherConstant: UInt64 = 0x0102_0408_1020_4080
            let m0 = ((low[0] & 0x0101_0101_0101_0101) &* gatherConstant) >> 56
            let m1 = ((low[1] & 0x0101_0101_0101_0101) &* gatherConstant) >> 56
            return m0 | m1 &<< 8
        }

        /// One class of bytes across a whole sixty-four byte word.
        @inline(always)
        private func gather(
            _ words: Span<UInt64>,
            _ index: Int,
            _ byte: UInt8
        ) -> UInt64 {
            var mask: UInt64 = 0
            for part in 0..<8 {
                mask |= UInt64.flat(words[index &* 8 &+ part], byte) &<< UInt64(part &* 8)
            }
            return mask
        }


        /// True if the byte at `index` is a string delimiter or part of an
        /// escape sequence.
        public func isQuote(_ index: Int) -> Bool {
            quoteWords[wordIndex(index)] & wordBit(index) != 0
        }

        /// First string delimiter at or after `index`, and whether the body
        /// before it holds an escape.
        ///
        /// One walk over the two masks answers both questions. Asked
        /// separately, the end scan and the escape scan each read every word
        /// of the body. The delimiter mask holds real delimiters only: the
        /// quote inside `\"` is a body byte, and stopping on it would end the
        /// string early. The quote mask holds delimiters and escaped bytes, so
        /// any bit of it strictly inside the body is an escape.
        public func stringBounds(from index: Int) -> (end: Int, hasEscape: Bool)? {
            guard index < count, index >= 0 else { return nil }
            let delimiters = mask(Mask.delimiter)
            let quotes = mask(Mask.quote)
            var word = wordIndex(index)
            var first = index & 63
            var hasEscape = false
            while word < wordCount {
                var wordDelimiters = delimiters[word]
                var wordQuotes = quotes[word]
                if first != 0 {
                    let keep = ~((1 &<< UInt64(first)) &- 1)
                    wordDelimiters &= keep
                    wordQuotes &= keep
                }
                if wordDelimiters != 0 {
                    let lane = wordDelimiters.trailingZeroBitCount
                    let before = lane == 0
                        ? 0
                        : (1 &<< UInt64(lane)) &- 1
                    hasEscape = hasEscape || wordQuotes & before != 0
                    let end = word &* wordSize &+ lane
                    return end < count ? (end, hasEscape) : nil
                }
                hasEscape = hasEscape || wordQuotes != 0
                word &+= 1
                first = 0
            }
            return nil
        }

        /// True if the byte at `index` opens a container.
        public func isOpen(_ index: Int) -> Bool {
            openWords[wordIndex(index)] & wordBit(index) != 0
        }

        /// Offset just past the container that closes once `depth` open
        /// containers are shut, walking from `index`.
        ///
        /// The opener itself is not seen: `depth` says how many containers
        /// are already open at `index`. Finishing an object from its cursor
        /// costs the rest of the object, not the whole object again.
        public func containerEnd(from index: Int, depth: Int32) -> Int? {
            guard index >= 0, index < count, depth > 0 else { return nil }
            var depth = depth
            var word = wordIndex(index)
            var first = index & 63
            while word < wordCount {
                var opens = openWords[word]
                var closes = closeWords[word]
                if first != 0 {
                    let keep = ~((1 &<< UInt64(first)) &- 1)
                    opens &= keep
                    closes &= keep
                }
                let opened = popcount(opens)
                let closed = popcount(closes)
                if closed < depth {
                    depth &+= opened &- closed
                    word &+= 1
                    first = 0
                    continue
                }
                var bits = opens | closes
                while bits != 0 {
                    let lane = bits.trailingZeroBitCount
                    let offset = word &* wordSize &+ lane
                    let mask = 1 &<< UInt64(lane)
                    depth &+= opens & mask != 0 ? 1 : -1
                    if depth == 0 { return offset &+ 1 }
                    bits &= ~mask
                }
                word &+= 1
                first = 0
            }
            return nil
        }

        /// Offset just past the container that starts at `index`.
        ///
        /// Walks the two bracket masks only, so an ignored object costs the
        /// number of brackets in it rather than the number of bytes, and the
        /// walk stays inside the word masks rather than touching the input.
        /// A whole word is skipped by popcount unless its closers could bring
        /// the depth to zero, so the per-bracket walk only runs where the
        /// container can actually end.
        public func containerEnd(from index: Int) -> Int? {
            guard isOpen(index) else { return nil }
            var depth: Int32 = 1
            var word = wordIndex(index)
            let first = word

            while word < wordCount {
                var opens = openWords[word]
                var closes = closeWords[word]
                if word == first {
                    // Start just after the byte at `index`: the opener itself
                    // is already counted in `depth`.
                    let lane = index & 63
                    let keep = lane >= 63 ? 0 : ~((1 &<< UInt64(lane &+ 1)) &- 1)
                    opens &= keep
                    closes &= keep
                }
                let opened = popcount(opens)
                let closed = popcount(closes)

                // Even if every closer came first, the depth stays above
                // zero, so the matching close is not in this word.
                if closed < depth {
                    depth &+= opened &- closed
                    word &+= 1
                    continue
                }

                // It may end here: walk the bits of this word.
                var bits = opens | closes
                while bits != 0 {
                    let lane = bits.trailingZeroBitCount
                    let offset = word &* wordSize &+ lane
                    let mask = 1 &<< UInt64(lane)
                    depth &+= opens & mask != 0 ? 1 : -1
                    if depth == 0 { return offset &+ 1 }
                    bits &= ~mask
                }
                word &+= 1
            }
            return nil
        }

        /// Container depth right after the byte at `index`.
        public func depthValue(after index: Int) -> Int32 {
            let word = wordIndex(index)
            let lanes = prefixMask(index & 63)
            return depthCheckpoint(word)
                &+ popcount(openWords[word] & lanes)
                &- popcount(closeWords[word] & lanes)
        }
    }
}

// MARK: - Entry point

extension JSON {
    /// First pass: validates UTF-8 and builds the structural index of the
    /// whole input.
    ///
    /// Both happen in the same walk over the bytes, as in simdjson's stage 1.
    /// Throws `JSON.DecodeError.invalidUTF8` when the input is not well-formed.
    public static func index(
        _ input: Span<UInt8>,
        storingShape: Bool = true
    ) throws -> JSON.StructuralIndex {
        let wordCount = max((input.count &+ (wordSize - 1)) / wordSize, 1)
        let used = input.count == 0 ? 0 : input.count &- (wordCount &- 1) &* wordSize
        let tail = used == 0 ? wordSize : used
        let total = wordCount &* wordSize

        // A zero padded copy of the input, so the hot loop never looks past
        // the end. The temporary is a `UniqueArray` sized exactly once: the
        // input is copied in bulk, then the tail is zeroed through its
        // output span.
        var padded = UniqueArray<UInt8>(capacity: total, copying: input)
        padded.append(addingCount: total &- input.count) { output in
            output.append(repeating: 0, count: output.freeCapacity)
        }

        return try padded.span.withUnsafeBytes { raw in
            let words = raw.bindMemory(to: UInt64.self)
            return try JSON.StructuralIndex(
                words: Span(_unsafeElements: words),
                length: input.count,
                tail: tail,
                storingShape: storingShape)
        }
    }
}
