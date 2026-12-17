import Testing

@testable import JSON

// MARK: - Helpers

private func text<T: JSON.Encodable & ~Copyable>(
    _ value: borrowing T
) throws -> String {
    let bytes = collected(try JSON.encode(value))
    return String(decoding: bytes, as: UTF8.self)
}

// MARK: - Models

private struct Pair: JSON.Encodable {
    var x: Int
    var y: Int

    func encode(to encoder: inout JSON.Encoder) throws {
        encoder.beginObject()
        encoder.encode(key: "x")
        try encoder.encode(x)
        encoder.encode(key: "y")
        try encoder.encode(y)
        encoder.endObject()
    }
}

private struct Point: JSON.Codable, Equatable {
    var x: Int
    var y: Int

    func encode(to encoder: inout JSON.Encoder) throws {
        encoder.beginObject()
        encoder.encode(key: "x")
        try encoder.encode(x)
        encoder.encode(key: "y")
        try encoder.encode(y)
        encoder.endObject()
    }

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self(x: 0, y: 0)
        try decoder.object { object in
            value.x = try object.require(Int.self, "x")
            value.y = try object.require(Int.self, "y")
        }
        return value
    }
}

// MARK: - Tests

struct EncoderTests {
    @Test("An object writes its keys")
    func object() throws {
        #expect(try text(Pair(x: 1, y: 2)) == #"{"x":1,"y":2}"#)
    }

    @Test("Nested containers separate their values")
    func nested() throws {
        struct Nested: JSON.Encodable {
            func encode(to encoder: inout JSON.Encoder) throws {
                encoder.beginArray()
                try encoder.encode(Pair(x: 1, y: 2))
                try encoder.encode(Pair(x: 3, y: 4))
                encoder.endArray()
            }
        }
        let expected = #"[{"x":1,"y":2},{"x":3,"y":4}]"#
        #expect(try text(Nested()) == expected)
    }

    @Test("Strings are escaped")
    func escaping() throws {
        let input = "a\"b\\c\n\t\u{01}"
        #expect(try text(input) == #""a\"b\\c\n\t\u0001""#)
    }

    @Test("Empty containers stay empty")
    func empty() throws {
        struct EmptyObject: JSON.Encodable {
            func encode(to encoder: inout JSON.Encoder) throws {
                encoder.beginObject()
                encoder.endObject()
            }
        }
        struct EmptyArray: JSON.Encodable {
            func encode(to encoder: inout JSON.Encoder) throws {
                encoder.beginArray()
                encoder.endArray()
            }
        }
        #expect(try text(EmptyObject()) == "{}")
        #expect(try text(EmptyArray()) == "[]")
    }

    @Test("Arrays keep their order")
    func array() throws {
        #expect(try text([1, 2, 3]) == "[1,2,3]")
    }

    @Test("Nil is null")
    func nilValue() throws {
        #expect(try text(Optional<String>.none) == "null")
    }

    @Test("The encoded document decodes back")
    func roundTrip() throws {
        let point = Point(x: 3, y: 4)
        let encoded = try JSON.encode(point)
        let decoded = try JSON.decode(Point.self, from: encoded.span)
        #expect(decoded == point)
    }

    @Test("The closure form lends the document")
    func closureForm() throws {
        let copy = try JSON.encode(42) { span in
            UniqueArray(copying: span)
        }
        #expect(try JSON.decode(Int.self, from: copy.span) == 42)
    }

    @Test("A non-finite number is rejected")
    func invalidNumber() {
        #expect(throws: JSON.EncodeError.invalidNumber) {
            _ = try JSON.encode(Double.infinity)
        }
    }
}
