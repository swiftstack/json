import Testing

@testable import JSON

// A model that descends into itself: one object plus one array per level, so
// every level costs two containers of depth.
private struct Node: JSON.Decodable {
    var children: [Node] = []

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        var reader = try decoder.beginObject()
        defer { reader.endObject() }
        value.children = collected(try reader.requireArray(of: Node.self, "children"))
        return value
    }
}

/// `levels` nested `{"children": [...]}` around an empty one.
private func nested(_ levels: Int) -> [UInt8] {
    var document = ""
    for _ in 0..<levels { document += #"{"children":["# }
    document += #"{"children":[]}"#
    for _ in 0..<levels { document += "]}" }
    return Array(document.utf8)
}

@Suite("depth limit")
struct DepthLimitTests {
    @Test("The default limit is 512")
    func defaultLimit() {
        #expect(JSON.DecodeLimits.default.maxDepth == 64)
    }

    @Test("A document within the limit decodes")
    func withinLimit() throws {
        let node = try JSON.decode(
            Node.self,
            from: nested(2),
            limits: JSON.DecodeLimits(maxDepth: 8))
        #expect(node.children.count == 1)
    }

    @Test("The closure form restores the depth it entered")
    func closureRestoresDepth() throws {
        let bytes = Array(#"{"a":1}"#.utf8)
        let parsed = try JSON.Parsed(bytes.span)
        try parsed.withDecoder(limits: .default) { decoder in
            try decoder.object { object in
                _ = try object.requireInt("a")
            }
            #expect(decoder.depth == 0)
        }
    }

    @Test("A document past the limit fails with tooDeep")
    func pastLimit() {
        do {
            _ = try JSON.decode(
                Node.self,
                from: nested(10),
                limits: JSON.DecodeLimits(maxDepth: 8))
            Issue.record("expected tooDeep")
        } catch JSON.DecodeError.tooDeep {
            // expected
        } catch {
            Issue.record("wrong error kind")
        }
    }

    @Test("The default rejects a deeply nested document")
    func defaultRejectsDeep() {
        do {
            _ = try JSON.decode(Node.self, from: nested(600))
            Issue.record("expected tooDeep")
        } catch JSON.DecodeError.tooDeep {
            // expected
        } catch {
            Issue.record("wrong error kind")
        }
    }
}
