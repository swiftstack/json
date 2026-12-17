// MARK: - Structural character

extension JSON {
    /// The characters that carry the document's shape.
    ///
    /// Whitespace and values are not structural: the parser locates them by
    /// the span between two structural characters, the way simdjson does.
    public enum StructuralCharacter: UInt8, Sendable {
        case objectStart = 0x7b   // {
        case objectEnd = 0x7d     // }
        case arrayStart = 0x5b    // [
        case arrayEnd = 0x5d      // ]
        case colon = 0x3a         // :
        case comma = 0x2c         // ,

        /// The byte this character is written as.
        public var byte: UInt8 { rawValue }

        /// True for `{`, `[` — a character that opens a container.
        public var isOpen: Bool {
            self == .objectStart || self == .arrayStart
        }

        /// True for `}`, `]` — a character that closes a container.
        public var isClose: Bool {
            self == .objectEnd || self == .arrayEnd
        }
    }
}

// MARK: - Structural tape

extension JSON {
    /// One structural character, located in the input.
    ///
    /// The three fields are what every later stage needs and nothing else,
    /// and they fit in twelve bytes, so a whole tape stays cache friendly.
    public struct StructuralEntry: Sendable {
        /// Byte offset of the character in the input.
        public let offset: Int32
        /// The character itself.
        public let character: JSON.StructuralCharacter
        /// Container depth the character sits at: closers report the depth
        /// they close, every other character the depth it opens into.
        public let depth: Int32
    }

    /// The document's shape, one entry per structural character.
    ///
    /// Offsets only grow, so everything between two entries — whitespace,
    /// numbers, literals, string bodies — is found by slicing the input
    /// rather than by re-scanning bits.
    public struct StructuralTape: ~Copyable, Sendable {
        /// Structural characters in input order.
        ///
        /// A `UniqueArray`: the tape is built once and read afterwards, and it
        /// is already non-copyable, so the buffer costs no metadata lookup on
        /// growth and no retain when it is handed to a reader.
        public private(set) var entries: UniqueArray<JSON.StructuralEntry>

        /// Number of structural characters found.
        public var count: Int { entries.count }

        /// Builds a tape from the first pass and the input it came from.
        public init(
            _ input: Span<UInt8>,
            borrowing index: borrowing JSON.StructuralIndex
        ) {
            precondition(
                index.hasShapeMasks,
                "the tape needs an index built with shape masks")
            self.entries = .init()
            self.entries.reserveCapacity(index.count / 2 &+ 1)
            self.fill(from: index, input: input)
        }

        /// Walks the structural bits word by word and emits an entry per hit.
        ///
        /// Masking the string interiors out first is what makes this a pure
        /// flatten: every surviving lane is a character of the shape.
        private mutating func fill(
            from index: borrowing JSON.StructuralIndex,
            input: Span<UInt8>
        ) {
            var depth: Int32 = 0
            for word in 0..<index.wordCount {
                let shape = index.shapeWords[word] & ~index.stringWords[word]
                var bits = shape
                while bits != 0 {
                    let lane = bits.trailingZeroBitCount
                    let offset = word &* wordSize &+ lane
                    bits &= ~(1 &<< UInt64(lane))

                    guard offset < index.count else { break }

                    // `shape` only ever marks the six characters above, so
                    // this lookup cannot fail; the optional is handled rather
                    // than unwrapped so a malformed mask can never trap.
                    guard let character = JSON.StructuralCharacter(
                        rawValue: input[offset]
                    ) else { continue }

                    if character.isClose {
                        depth &-= 1
                    }
                    entries.append(.init(
                        offset: Int32(offset),
                        character: character,
                        depth: depth))
                    if character.isOpen {
                        depth &+= 1
                    }
                }
            }
        }
    }
}

// MARK: - Stage 2 entry point

extension JSON {
    /// Second pass: flattens the structural bits into a walkable tape.
    public static func structure(
        _ input: Span<UInt8>,
        borrowing index: borrowing JSON.StructuralIndex
    ) -> JSON.StructuralTape {
        JSON.StructuralTape(input, borrowing: index)
    }
}
