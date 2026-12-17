import ASCII
import UniqueString

// MARK: - Encodable
//
// The symmetric half of `JSON.Decodable`: a type writes itself into the
// encoder's byte buffer, one token at a time. There is no intermediate tree
// and no `Swift.Encoder` existential, so the path stays Embedded-friendly.

extension JSON {
    /// A type that can write itself as JSON text.
    public protocol Encodable: ~Copyable {
        func encode(to encoder: inout JSON.Encoder) throws
    }

    /// A value that cannot be written as JSON.
    public enum EncodeError: Swift.Error, Equatable {
        /// A floating-point value is infinite or NaN.
        case invalidNumber
    }
}

// MARK: - Encoder

extension JSON {
    /// Writes JSON text into a byte buffer.
    ///
    /// The buffer is owned while encoding and appended to in place; `finish`
    /// hands it over. Containers track their own separators, so a model only
    /// writes keys and values.
    public struct Encoder: ~Copyable {
        struct Frame {
            enum Kind { case object, array }
            var kind: Kind
            var count = 0
        }

        private var output: UniqueArray<UInt8>
        private var stack: UniqueArray<Frame>

        public init() {
            self.output = UniqueArray()
            self.stack = UniqueArray()
        }

        public init(capacity: Int) {
            self.output = UniqueArray(capacity: capacity)
            self.stack = UniqueArray()
        }

        /// The bytes written so far.
        public var bytes: Span<UInt8> {
            @_lifetime(borrow self)
            borrowing get { output.span }
        }

        /// Ends the document and hands the bytes over.
        public consuming func finish() -> UniqueArray<UInt8> {
            output
        }

        // MARK: Containers

        public mutating func beginObject() {
            beginValue()
            output.append(.openBrace)
            stack.append(Frame(kind: .object))
        }

        public mutating func endObject() {
            output.append(.closeBrace)
            stack.removeLast()
            endValue()
        }

        public mutating func beginArray() {
            beginValue()
            output.append(.openBracket)
            stack.append(Frame(kind: .array))
        }

        public mutating func endArray() {
            output.append(.closeBracket)
            stack.removeLast()
            endValue()
        }

        /// Writes an object key; the next value belongs to it.
        public mutating func encode(key: Span<UInt8>) {
            precondition(!stack.isEmpty, "a key needs an object")
            let last = stack.count &- 1
            precondition(stack[last].kind == .object, "a key needs an object")
            if stack[last].count > 0 {
                output.append(.comma)
            }
            write(stringValue: key)
            output.append(.colon)
        }

        // MARK: Values

        /// Writes any `JSON.Encodable` value.
        ///
        /// The value writes exactly one JSON token itself, so this adds no
        /// separators of its own.
        public mutating func encode<T: JSON.Encodable & ~Copyable>(
            _ value: borrowing T
        ) throws {
            try value.encode(to: &self)
        }

        public mutating func writeNull() {
            beginValue()
            write("null")
            endValue()
        }

        public mutating func write(_ value: Bool) {
            beginValue()
            write(value ? "true" : "false")
            endValue()
        }

        public mutating func write<T: FixedWidthInteger>(_ value: T) {
            beginValue()
            write(String(describing: value))
            endValue()
        }

        public mutating func write(_ value: Double) throws {
            guard value.isFinite else {
                throw JSON.EncodeError.invalidNumber
            }
            beginValue()
            write(String(describing: value))
            endValue()
        }

        public mutating func write(_ value: Float) throws {
            guard value.isFinite else {
                throw JSON.EncodeError.invalidNumber
            }
            beginValue()
            write(String(describing: value))
            endValue()
        }

        public mutating func write(string: String) {
            beginValue()
            write(stringValue: string)
            endValue()
        }

        public mutating func write(string: borrowing UniqueString) {
            beginValue()
            string.withUTF8Span { bytes in
                write(stringValue: bytes)
            }
            endValue()
        }

        // MARK: State

        private mutating func beginValue() {
            guard !stack.isEmpty else { return }
            let last = stack.count &- 1
            if stack[last].kind == .array, stack[last].count > 0 {
                output.append(.comma)
            }
        }

        private mutating func endValue() {
            guard !stack.isEmpty else { return }
            stack[stack.count &- 1].count &+= 1
        }

        // MARK: Writing

        private mutating func write(_ text: String) {
            for byte in text.utf8 {
                output.append(byte)
            }
        }

        private mutating func write(stringValue text: String) {
            output.append(.quote)
            for byte in text.utf8 {
                write(escaped: byte)
            }
            output.append(.quote)
        }

        private mutating func write(stringValue bytes: Span<UInt8>) {
            output.append(.quote)
            for index in 0..<bytes.count {
                write(escaped: bytes[index])
            }
            output.append(.quote)
        }

        private mutating func write(escaped byte: UInt8) {
            switch byte {
            case .quote: escape(.quote)
            case .backslash: escape(.backslash)
            case .bs: escape(.b)
            case .ff: escape(.f)
            case .lf: escape(.n)
            case .cr: escape(.r)
            case .ht: escape(.t)
            case 0..<0x20: write(unicode: byte)
            default: output.append(byte)
            }
        }

        private mutating func escape(_ byte: UInt8) {
            output.append(.backslash)
            output.append(byte)
        }

        private mutating func write(unicode byte: UInt8) {
            output.append(.backslash)
            output.append(.u)
            output.append(.zero)
            output.append(.zero)
            output.append(hex(byte >> 4))
            output.append(hex(byte & 0x0f))
        }

        private func hex(_ value: UInt8) -> UInt8 {
            value < 10 ? .zero &+ value : .a &+ (value &- 10)
        }
    }
}

// MARK: - Convenience

extension JSON {
    /// Encodes `value` as a JSON document.
    public static func encode<T: JSON.Encodable & ~Copyable>(
        _ value: borrowing T
    ) throws -> UniqueArray<UInt8> {
        var encoder = Encoder()
        try value.encode(to: &encoder)
        return encoder.finish()
    }

    /// Encodes `value` and lends the document to `body`.
    public static func encode<T: JSON.Encodable & ~Copyable, R: ~Copyable>(
        _ value: borrowing T,
        body: (Span<UInt8>) throws -> R
    ) throws -> R {
        let output = try encode(value)
        return try body(output.span)
    }
}

// MARK: - Standard conformances

extension String: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(string: self)
    }
}

extension UniqueString: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(string: self)
    }
}

extension Bool: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension Double: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        try encoder.write(self)
    }
}

extension Float: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        try encoder.write(self)
    }
}

extension Int: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension Int8: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension Int16: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension Int32: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension Int64: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension UInt: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension UInt8: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension UInt16: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension UInt32: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension UInt64: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.write(self)
    }
}

extension Optional: JSON.Encodable where Wrapped: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        switch self {
        case .some(let value): try encoder.encode(value)
        case .none: encoder.writeNull()
        }
    }
}

extension Array: JSON.Encodable where Element: JSON.Encodable {
    public func encode(to encoder: inout JSON.Encoder) throws {
        encoder.beginArray()
        for element in self {
            try encoder.encode(element)
        }
        encoder.endArray()
    }
}
