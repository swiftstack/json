import Testing

@testable import JSON

/// The bytes as a `String`, for the assertions.
private func string(_ span: Span<UInt8>) -> String? {
    span.withUnsafeBufferPointer { String(validating: $0, as: UTF8.self) }
}

@Suite("text")
struct TextTests {
    @Test("An unescaped string borrows the document")
    func borrowed() throws {
        let bytes = Array(#""hello""#.utf8)
        try bytes.withUnsafeBufferPointer { buffer in
            let text = try JSON.decode(JSON.Text.self, from: buffer.span)
            let read = text.withUTF8(in: buffer.span) { string($0) }
            #expect(read == "hello")
        }
    }

    @Test("An escaped string owns its decoded bytes")
    func owned() throws {
        let bytes = Array(#""a\nb\u00e9""#.utf8)
        try bytes.withUnsafeBufferPointer { buffer in
            let text = try JSON.decode(JSON.Text.self, from: buffer.span)
            let read = text.withUTF8(in: buffer.span) { string($0) }
            #expect(read == "a\nbé")
        }
    }

    @Test("Non-ASCII without escapes still borrows")
    func nonASCII() throws {
        let bytes = Array(#""héllo€""#.utf8)
        try bytes.withUnsafeBufferPointer { buffer in
            let text = try JSON.decode(JSON.Text.self, from: buffer.span)
            let read = text.withUTF8(in: buffer.span) { string($0) }
            #expect(read == "héllo€")
        }
    }

    @Test("A bad escape is still rejected")
    func invalid() {
        let bytes = Array(#""a\x""#.utf8)
        #expect(throws: JSON.DecodeError.self) {
            try bytes.withUnsafeBufferPointer { buffer in
                _ = try JSON.decode(JSON.Text.self, from: buffer.span)
            }
        }
    }
}
