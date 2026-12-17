@testable import JSON

extension JSON {
    static func index(_ input: [UInt8]) throws -> JSON.StructuralIndex {
        try JSON.index(input.span)
    }
}
