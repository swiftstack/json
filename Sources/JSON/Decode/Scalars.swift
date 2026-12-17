import ASCII
import UniqueString

// MARK: - Scalars as models
//
// `JSON.Decodable` says "read one value from the cursor", and the scalar
// readers already do exactly that: a string, a number, a literal.
//
// Declaring the conformances here makes `[T]` one path for every `T`, the way
// `Vec<T>` is one path in serde. `requireArray(of: String.self, "tags")` then
// works without any reader knowing that its element is a scalar.

extension String: JSON.Decodable {
    public static func decode(from decoder: inout JSON.Decoder) throws -> String {
        let text = try decoder.decodeString()
        // Fill the String's own UTF-8 buffer from the decoded code units: no
        // intermediate array, and no `String(decoding:)` second scan. The
        // capacity is exactly known, and the document was already validated.
        return text.withUTF8Span { source in
            String(unsafeUninitializedCapacity: source.count) { buffer in
                var position = 0
                for byte in source {
                    buffer[position] = byte
                    position &+= 1
                }
                return source.count
            }
        }
    }
}

// A string read as `UniqueString`: the model keeps it and never builds a
// `String`, so `[text]` works through the same `[T]` path.
extension UniqueString: JSON.Decodable {
    public static func decode(
        from decoder: inout JSON.Decoder
    ) throws -> UniqueString {
        return try decoder.decodeString()
    }
}

extension Bool: JSON.Decodable {
    public static func decode(from decoder: inout JSON.Decoder) throws -> Bool {
        if decoder.consumeLiteral(.trueValue) { return true }
        if decoder.consumeLiteral(.falseValue) { return false }
        throw JSON.DecodeError.unexpectedToken(offset: decoder.offset)
    }
}

// MARK: - Numbers
//
// Every number goes through `decodeNumber`, which already returns the
// narrowest exact form, so the three conformances differ only in which case
// they accept. A value that does not narrow is reported as a type mismatch at
// the offset of the number; there is no key here, because the element of an
// array has none.

extension Int: JSON.Decodable {
    public static func decode(from decoder: inout JSON.Decoder) throws -> Int {
        let start = decoder.offset
        switch try decoder.decodeNumber() {
        case .int(let value):
            return value
        case .uint(let value) where value <= UInt(Int.max):
            return Int(value)
        default:
            decoder.offset = start
            throw JSON.DecodeError.typeMismatch(key: "", offset: start)
        }
    }
}

extension UInt: JSON.Decodable {
    public static func decode(from decoder: inout JSON.Decoder) throws -> UInt {
        let start = decoder.offset
        switch try decoder.decodeNumber() {
        case .uint(let value):
            return value
        case .int(let value) where value >= 0:
            return UInt(value)
        default:
            decoder.offset = start
            throw JSON.DecodeError.typeMismatch(key: "", offset: start)
        }
    }
}

extension Double: JSON.Decodable {
    public static func decode(from decoder: inout JSON.Decoder) throws -> Double {
        switch try decoder.decodeNumber() {
        case .double(let value):
            return value
        case .int(let value):
            return Double(value)
        case .uint(let value):
            return Double(value)
        }
    }
}
