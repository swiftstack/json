// MARK: - Structural tape reference

struct TapeReferenceEntry: Sendable, Equatable {
    var offset: Int
    var character: UInt8
    var depth: Int
}

/// Collects the shape characters in order, skipping string bodies.
func tapeReference(_ input: [UInt8]) -> [TapeReferenceEntry] {
    let reference = StructuralReference(input)
    var result: [TapeReferenceEntry] = []
    var current = 0

    for (i, byte) in input.enumerated() where !reference.isStringBody[i] {
        switch byte {
        case 0x7b, 0x5b:
            result.append(.init(offset: i, character: byte, depth: current))
            current += 1
        case 0x7d, 0x5d:
            current -= 1
            result.append(.init(offset: i, character: byte, depth: current))
        case 0x3a, 0x2c:
            result.append(.init(offset: i, character: byte, depth: current))
        default:
            break
        }
    }
    return result
}
