import Testing

@testable import JSON

// Arrays separate elements with commas, and JSON puts no constraint on the
// whitespace around one. A reader for the element must therefore find the
// cursor on the element, not on the space before it — which is what failed for
// literals, whose comparison looks at the byte it is handed.

private func bytes(_ string: String) -> [UInt8] {
    Array(string.utf8)
}

private struct Flags: JSON.Decodable {
    var values: [Bool] = []

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        var reader = try decoder.beginObject()
        defer { reader.endObject() }
        value.values = collected(try reader.requireArray(of: Bool.self, "values"))
        return value
    }
}

private struct Names: JSON.Decodable {
    var values: [String] = []

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        var reader = try decoder.beginObject()
        defer { reader.endObject() }
        value.values = collected(try reader.requireArray(of: String.self, "values"))
        return value
    }
}

private struct Amounts: JSON.Decodable {
    var values: [Int] = []

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        var reader = try decoder.beginObject()
        defer { reader.endObject() }
        value.values = collected(try reader.requireArray(of: Int.self, "values"))
        return value
    }
}

struct ArrayWhitespaceTests {
    @Test("Whitespace around a comma does not disturb the next element")
    func whitespaceAroundComma() throws {
        // Every combination of whitespace before and after the comma, so a
        // reader that expects the element at the cursor is caught whichever
        // side the space is on.
        for space in ["", " ", "\n", "\t", "\r\n", "  "] {
            let separator = "\(space),\(space)"

            let flags = try JSON.decode(
                Flags.self,
                from: bytes(#"{"values":[true\#(separator)false]}"#))
            #expect(flags.values == [true, false], "space \(space.debugDescription)")

            let names = try JSON.decode(
                Names.self,
                from: bytes(#"{"values":["a"\#(separator)"b"]}"#))
            #expect(names.values == ["a", "b"], "space \(space.debugDescription)")

            let amounts = try JSON.decode(
                Amounts.self,
                from: bytes(#"{"values":[1\#(separator)2]}"#))
            #expect(amounts.values == [1, 2], "space \(space.debugDescription)")
        }
    }

    @Test("A literal in an array reads with or without a space after the comma")
    func literalElements() throws {
        for document in [
            #"{"values":[true,false,true]}"#,
            #"{"values":[true, false, true]}"#,
            #"{"values":[true ,false ,true]}"#,
            #"{"values":[true , false , true]}"#,
        ] {
            let flags = try JSON.decode(Flags.self, from: bytes(document))
            #expect(flags.values == [true, false, true], "\(document)")
        }
    }
}
