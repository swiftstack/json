import Testing

@testable import JSON

// MARK: - Models

private struct KPrice: JSON.Decodable, Equatable {
    var price: Double = 0
    var note: String?

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.price = try object.requireDouble("price")
            value.note = try object.optional(String.self, "note")
        })
        return value
    }
}

private struct KItem: JSON.Decodable, Equatable {
    var id: String = ""
    var quantity: Int = 0

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.id = try object.require(String.self, "id")
            value.quantity = try object.requireInt("quantity")
        })
        return value
    }
}

private struct KBasket: JSON.Decodable, Equatable {
    var items: [KItem] = []
    var owner: String = ""

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.items = collected(try object.requireArray(of: KItem.self, "items"))
            value.owner = try object.require(String.self, "owner")
        })
        return value
    }
}

private func bytes(_ string: String) -> [UInt8] {
    Array(string.utf8)
}

// MARK: - Tests

@Suite("reader")
struct ReaderTests {
    @Test("Keys are read in the order the model asks")
    func modelOrder() throws {
        let model = try JSON.decode(KPrice.self, from: bytes(#"{"price":29.99}"#))
        #expect(model.price == 29.99)
    }

    @Test("Document order does not matter", arguments: [
        #"{"a":1,"b":"x","c":2.5}"#,
        #"{"c":2.5,"b":"x","a":1}"#,
        #"{"b":"x","c":2.5,"a":1}"#,
        #"{"c":2.5,"a":1,"b":"x"}"#,
        #"{"b":"x","a":1,"c":2.5}"#,
    ])
    func orderIndependence(_ document: String) throws {
        struct Model: JSON.Decodable {
            var a = 0, c = 0.0, b = ""

            init() {}

            static func decode(from decoder: inout JSON.Decoder) throws -> Self {
                var value = Self()
                try decoder.object({ object in
                    value.a = try object.requireInt("a")
                    value.b = try object.require(String.self, "b")
                    value.c = try object.requireDouble("c")
                })
                return value
            }
        }
        let model = try JSON.decode(Model.self, from: bytes(document))
        #expect(model.a == 1)
        #expect(model.b == "x")
        #expect(model.c == 2.5)
    }

    @Test("An escaped key matches the key it decodes to")
    func escapedKey() throws {
        let model = try JSON.decode(
            KPrice.self, from: bytes(#"{"\u0070rice":5}"#))
        #expect(model.price == 5)
    }

    @Test("A missing required key fails, regardless of order")
    func missingRequired() throws {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(KPrice.self, from: bytes(#"{"note":"x"}"#))
        }
    }

    @Test("An optional key is absent without failing")
    func optionalAbsent() throws {
        let model = try JSON.decode(KPrice.self, from: bytes(#"{"price":1}"#))
        #expect(model.note == nil)
    }

    @Test("An optional key reads when present")
    func optionalPresent() throws {
        let model = try JSON.decode(KPrice.self, from: bytes(#"{"note":"hi","price":1}"#))
        #expect(model.note == "hi")
    }

    @Test("`null` reads as absent for an optional key")
    func optionalNull() throws {
        let model = try JSON.decode(KPrice.self, from: bytes(#"{"price":1,"note":null}"#))
        #expect(model.note == nil)
    }

    @Test("Nested models read through the reader")
    func nested() throws {
        let document = #"{"items":[{"quantity":2,"id":"a"},{"id":"b","quantity":3}],"owner":"me"}"#
        let basket = try JSON.decode(KBasket.self, from: bytes(document))
        #expect(basket.owner == "me")
        #expect(basket.items.map(\.id) == ["a", "b"])
        #expect(basket.items.map(\.quantity) == [2, 3])
    }

    @Test("Empty array and empty object")
    func empty() throws {
        let document = #"{"items":[],"owner":""}"#
        let basket = try JSON.decode(KBasket.self, from: bytes(document))
        #expect(basket.items.isEmpty)
    }

    @Test("Ignored keys are not interpreted")
    func ignoresExtra() throws {
        let document = #"{"junk":{"deep":[1,2,3]},"price":5,"more":[{"x":1}]}"#
        let model = try JSON.decode(KPrice.self, from: bytes(document))
        #expect(model.price == 5)
    }

    @Test("Duplicate keys resolve to the first, because the walk stops there")
    func duplicates() throws {
        // Deliberate difference from the keyed reader: this one stops at the
        // first match, which is what keeps the in-order case to one pass.
        let model = try JSON.decode(KPrice.self, from: bytes(#"{"price":1,"price":2}"#))
        #expect(model.price == 1)
    }

    @Test("A wrong type under a key is an error")
    func wrongType() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(KPrice.self, from: bytes(#"{"price":"x"}"#))
        }
    }

    @Test("The cursor continues past the object")
    func continuesAfterObject() throws {
        // array of objects: each reader must leave the cursor correctly
        struct List: JSON.Decodable {
            var items: [KPrice] = []
            init() {}
            static func decode(from decoder: inout JSON.Decoder) throws -> Self {
                var value = Self()
                try decoder.readArray { _, decoder in
                    value.items.append(try KPrice.decode(from: &decoder))
                    return true
                }
                return value
            }
        }
        let document = #"[{"price":1},{"note":"x","price":2},{"price":3}]"#
        let list = try JSON.decode(List.self, from: bytes(document))
        #expect(list.items.map(\.price) == [1, 2, 3])
    }
}
