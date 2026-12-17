import Testing

@testable import JSON

// MARK: - Models

// Two keys with the same FNV-1a hash. `k32728` and `k261234` collide on
// 0x92c402be, found by search. The generated switch uses the hash only to
// narrow the candidates, so the document's key must still be compared:
// without that, `k261234` would be read into the `k32728` field.
@JSONDecodable
struct Colliding {
    var k32728: String?
    var k261234: String?
}

@JSONDecodable
struct Duplicated {
    var value: String?
}

@JSONDecodable
struct Required {
    var x: Int
}

@JSONDecodable
struct Mixed: ~Copyable {
    var name: String
    var count: Int
    var tags: UniqueArray<String>
}

// MARK: - Tests

struct ObjectDecodingTests {
    @Test("A hash collision does not read a value under the wrong key")
    func collision() throws {
        let document = #"{"k261234":"second"}"#
        let value = try JSON.decode(Colliding.self, from: bytes(document))
        #expect(value.k32728 == nil)
        #expect(value.k261234 == "second")
    }

    @Test("The first occurrence of a duplicated key wins")
    func duplicateKey() throws {
        let document = #"{"value":"first","value":"second"}"#
        let value = try JSON.decode(Duplicated.self, from: bytes(document))
        #expect(value.value == "first")
    }

    @Test("An unknown key is skipped")
    func unknownKey() throws {
        let document = #"{"skip":{"a":[1,2,{"b":null}]},"x":7}"#
        let value = try JSON.decode(Required.self, from: bytes(document))
        #expect(value.x == 7)
    }

    @Test("A missing required key is an error")
    func missingKey() {
        #expect(throws: JSON.DecodeError.self) {
            _ = try JSON.decode(Required.self, from: bytes(#"{"y":1}"#))
        }
    }

    @Test("Keys in any order fill the model")
    func anyOrder() throws {
        let document = #"{"tags":["b","a"],"count":2,"name":"x"}"#
        let value = try JSON.decode(Mixed.self, from: bytes(document))
        #expect(value.name == "x")
        #expect(value.count == 2)
        #expect(value.tags.count == 2)
    }

    @Test("Null and absence both leave an optional nil")
    func optionalNull() throws {
        let document = #"{"value":null}"#
        let value = try JSON.decode(Duplicated.self, from: bytes(document))
        #expect(value.value == nil)
    }
}

private func bytes(_ string: String) -> [UInt8] {
    Array(string.utf8)
}
