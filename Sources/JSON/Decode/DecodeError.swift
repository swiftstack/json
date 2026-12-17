// MARK: - Errors

extension JSON {
    /// Why a document could not be decoded.
    public enum DecodeError: Swift.Error, Sendable, Equatable {
        /// The input is not valid UTF-8.
        case invalidUTF8(offset: Int)
        /// A string body could not be decoded.
        case invalidString(offset: Int)
        /// The byte at `offset` cannot start a value.
        case unexpectedToken(offset: Int)
        /// A number is malformed or out of range.
        case invalidNumber(offset: Int)
        /// A required key is missing from an object.
        case missingKey(String, offset: Int)
        /// A value had the wrong kind for the field.
        case typeMismatch(key: String, offset: Int)
        /// Input ended inside a value.
        case unexpectedEnd(offset: Int)
        /// Containers closed more often than they opened.
        case unbalanced(offset: Int)
        /// Bytes remain after the document.
        case trailingContent(offset: Int)
        /// Nesting went past the configured limit.
        case tooDeep(offset: Int)
    }
}

extension Span where Element == UInt8 {
    /// Expands a key into a `String` for an error payload.
    ///
    /// Only failures pay for the conversion; matching keys compares the
    /// span in place.
    var decodedString: String {
        withUnsafeBufferPointer { String(decoding: $0, as: UTF8.self) }
    }
}

// MARK: - Limits

extension JSON {
    /// Bounds the decoder enforces, so hostile input cannot exhaust the stack.
    public struct DecodeLimits: Sendable {
        /// Maximum container nesting.
        public var maxDepth: Int

        /// Deeper than any real document, and safe for a recursive model
        /// even on a small task stack.
        public static let `default` = DecodeLimits(maxDepth: 64)

        public init(maxDepth: Int) {
            self.maxDepth = maxDepth
        }
    }
}

// MARK: - Protocol

extension JSON {
    /// A type that can be built straight from JSON bytes.
    ///
    /// There is no intermediate tree: `decode(from:)` reads the fields it
    /// wants out of the input and everything else is skipped by jumping over
    /// it in the structural masks.
    public protocol Decodable: ~Copyable {
        static func decode(from decoder: inout JSON.Decoder) throws -> Self
    }
}

// MARK: - Number

extension JSON {
    /// A JSON number in the narrowest exact form.
    ///
    /// `Double` alone would lose integers past 2^53, so a number written
    /// without a fraction or exponent keeps its integer form.
    public enum Number: Sendable, Equatable {
        case int(Int)
        case uint(UInt)
        case double(Double)
    }
}
