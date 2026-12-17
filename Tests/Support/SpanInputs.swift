@testable import JSON

extension JSON {
    static func index(_ input: [UInt8]) throws -> JSON.StructuralIndex {
        try JSON.index(input.span)
    }
}

extension JSON {
    static func structure(
        _ input: [UInt8],
        borrowing index: borrowing JSON.StructuralIndex
    ) -> JSON.StructuralTape {
        JSON.structure(input.span, borrowing: index)
    }
}
