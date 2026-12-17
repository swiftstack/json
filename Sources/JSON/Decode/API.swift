extension JSON {
    /// A document prepared for decoding: validated and indexed once.
    ///
    /// The first pass is over, so a caller that decodes the same bytes
    /// repeatedly pays for it once. Everything that follows a `Parsed` is a
    /// walk over the bytes and the masks, with no further validation and no
    /// further indexing.
    public struct Parsed: ~Copyable {
        /// The bytes, already known to be well-formed UTF-8.
        ///
        /// Owned, because the prepared document outlives the call that
        /// prepared it; the caller's bytes are only borrowed by `init`.
        public let input: UniqueArray<UInt8>
        /// Structural masks over the same bytes.
        public let index: JSON.StructuralIndex

        /// Validates and indexes `input`, in one pass.
        public init(_ input: Span<UInt8>) throws {
            // Index first, from the caller's bytes: reading `self.input.span`
            // here would be an accessor capturing `self` before `index` is
            // initialized.
            self.index = try JSON.index(input, storingShape: false)
            self.input = UniqueArray(copying: input)
        }

        /// Decodes the prepared bytes into `T`.
        ///
        /// `borrowing`: the masks stay in the prepared document, so a second
        /// decode of the same bytes costs no pass and copies nothing.
        public borrowing func decode<T: JSON.Decodable & ~Copyable>(
            _ type: T.Type = T.self,
            limits: JSON.DecodeLimits = .default
        ) throws -> T {
            try withDecoder(limits: limits) { decoder in
                let value = try T.decode(from: &decoder)
                try decoder.finish()
                return value
            }
        }

        /// Runs `body` with a decoder over this document, without its own
        /// `finish`: a caller that reads several values decides where one
        /// ends.
        public borrowing func withDecoder<R: ~Copyable>(
            limits: JSON.DecodeLimits,
            _ body: (inout JSON.Decoder) throws -> R
        ) throws -> R {
            // The masks and the bytes are the ones this document was prepared
            // with, lent to the decoder for the length of the call. Nothing
            // here copies an index, so a second decode is a walk only.
            try JSON.withDecoder(
                input: self.input.span,
                index: self.index,
                limits: limits,
                body)
        }
    }

    /// Decodes a document straight into a model.
    ///
    /// There is no intermediate representation: the first pass builds the
    /// byte masks, then the model's `decode(from:)` pulls out the fields it
    /// declared. Everything else is skipped by asking the masks where it ends,
    /// so a document with a thousand ignored keys costs little more than one
    /// with three.
    public static func decode<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type = T.self,
        from input: Span<UInt8>,
        limits: JSON.DecodeLimits = .default
    ) throws -> T {
        // One-shot: the index is built from the caller's bytes and both are
        // lent to the decoder for this call. Owning them (as `Parsed` does)
        // is only needed when the document outlives it.
        let index = try JSON.index(input, storingShape: false)
        return try withDecoder(
            input: input,
            index: index,
            limits: limits
        ) { decoder in
            let value = try T.decode(from: &decoder)
            try decoder.finish()
            return value
        }
    }

    /// Decodes a stream of documents separated by newlines.
    ///
    /// One index for the whole buffer, then a walk per value: the pass is
    /// paid once no matter how many documents it holds.
    /// Returns every value in order.
    public static func decodeAll<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type = T.self,
        from input: Span<UInt8>,
        limits: JSON.DecodeLimits = .default
    ) throws -> UniqueArray<T> {
        let index = try JSON.index(input, storingShape: false)
        return try withDecoder(
            input: input,
            index: index,
            limits: limits
        ) { decoder -> UniqueArray<T> in
            var result = UniqueArray<T>()
            while true {
                decoder.skipWhitespace()
                guard decoder.offset < decoder.input.count else { break }
                result.append(try T.decode(from: &decoder))
            }
            return result
        }
    }

    /// Runs `body` with a decoder over borrowed bytes.
    ///
    /// The index must be built from the same bytes and outlive the call; the
    /// decoder never escapes, so nothing is copied.
    static func withDecoder<R: ~Copyable>(
        input: Span<UInt8>,
        index: borrowing JSON.StructuralIndex,
        limits: JSON.DecodeLimits,
        _ body: (inout JSON.Decoder) throws -> R
    ) throws -> R {
        var decoder = Decoder(
            input: input,
            index: Ref(index),
            limits: limits)
        return try body(&decoder)
    }
}

// MARK: - Whole-document validation

extension JSON.Decoder {
    /// Checks that nothing but whitespace follows the decoded value.
    ///
    /// The model reads only what it declared, so this is what catches a
    /// truncated document or two values pasted together.
    public mutating func finish() throws {
        skipWhitespace()
        guard offset >= input.count else {
            throw JSON.DecodeError.trailingContent(offset: offset)
        }
    }
}
