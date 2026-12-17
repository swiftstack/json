@testable import JSON

// Test fixtures are byte literals (`Array(string.utf8)`), while the library
// now takes `Span` so that it never owns the caller's bytes. These overloads
// keep the fixtures readable: the array lives for the whole call, and the span
// is only borrowed inside it.

extension JSON {
    static func decode<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type = T.self,
        from input: [UInt8],
        limits: JSON.DecodeLimits = .default
    ) throws -> T {
        try JSON.decode(type, from: input.span, limits: limits)
    }

    static func decodeAll<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type = T.self,
        from input: [UInt8],
        limits: JSON.DecodeLimits = .default
    ) throws -> UniqueArray<T> {
        try JSON.decodeAll(type, from: input.span, limits: limits)
    }

    static func index(_ input: [UInt8]) throws -> JSON.StructuralIndex {
        try JSON.index(input.span)
    }

    static func structure(
        _ input: [UInt8],
        borrowing index: borrowing JSON.StructuralIndex
    ) -> JSON.StructuralTape {
        JSON.structure(input.span, borrowing: index)
    }
}

extension JSON.Parsed {
    init(_ input: [UInt8]) throws {
        try self.init(input.span)
    }
}
