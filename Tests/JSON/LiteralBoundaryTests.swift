import Testing

@testable import JSON

// MARK: - Helpers

private func bytes(_ string: String) -> [UInt8] {
    Array(string.utf8)
}

/// True when `value` is accepted as the value of key `v`.
///
/// `optionalBool` reaches both literal paths: `decodeIfNull` for `null` and
/// `decodeBool` for `true` and `false`.
private func acceptsValue(_ value: String) -> Bool {
    struct Optional: JSON.Decodable {
        static func decode(from decoder: inout JSON.Decoder) throws -> Self {
            try decoder.object { object in
                _ = try object.optionalBool("v")
            }
            return Self()
        }
    }
    do {
        _ = try JSON.decode(Optional.self, from: bytes(#"{"v":\#(value)}"#))
        return true
    } catch {
        return false
    }
}

struct LiteralBoundaryTests {
    @Test("A literal must end where the literal ends")
    func literalNeedsDelimiter() {
        // The comparison reads four bytes, so a token that only starts with a
        // literal must not be accepted as that literal.
        #expect(!acceptsValue("truex"))
        #expect(!acceptsValue("falsex"))
        #expect(!acceptsValue("false1"))
        #expect(!acceptsValue("nullx"))
        #expect(!acceptsValue("nulll"))
    }

    @Test("A literal followed by a delimiter is accepted")
    func literalWithDelimiter() {
        #expect(acceptsValue("true"))
        #expect(acceptsValue("false"))
        #expect(acceptsValue("null"))
    }
}
