import UniqueString

// MARK: - Text

extension JSON {
    /// A string value: a slice of the document when nothing needs decoding,
    /// owned bytes when escapes do.
    ///
    /// Most strings are copied only to be handed back unchanged. A range costs
    /// two integers, and the document is already owned by the prepared value,
    /// so an unescaped string needs no allocation at all. Escaped strings, the
    /// exception, keep their decoded bytes.
    public struct Text: ~Copyable {
        enum Storage: ~Copyable {
            /// Half-open range of the document. It holds no escapes.
            case borrowed(Range<Int>)
            /// Decoded bytes of a body that had escapes.
            case owned(UniqueString)
        }

        var storage: Storage

        init(borrowed range: Range<Int>) {
            self.storage = .borrowed(range)
        }

        init(owned text: consuming UniqueString) {
            self.storage = .owned(text)
        }

        /// Calls `body` with the UTF-8 bytes.
        ///
        /// `document` is the input the value was decoded from. It is read only
        /// for a borrowed value, and the span handed to `body` never outlives
        /// the call.
        public borrowing func withUTF8<R, E: Error>(
            in document: Span<UInt8>,
            _ body: (Span<UInt8>) throws(E) -> R
        ) throws(E) -> R {
            switch storage {
            case .borrowed(let range):
                return try body(document.extracting(range))
            case .owned(let text):
                return try text.withUTF8Span(body)
            }
        }
    }
}

// A text value as a model, so `[text]` works through the same `[T]` path.
extension JSON.Text: JSON.Decodable {
    public static func decode(
        from decoder: inout JSON.Decoder
    ) throws -> JSON.Text {
        return try decoder.decodeText()
    }
}
