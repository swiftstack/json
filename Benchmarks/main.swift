import Foundation
import JSON

// Benchmark layout
//
// One document, one model. The catalog is 80 KB and holds every shape the
// decoder handles — literals, nulls, integers, doubles, escaped and non-ASCII
// strings, nested objects, arrays of strings and of objects, an empty object
// and empty arrays. A regression anywhere shows up in the same headline number.
//
// The competitor is `Foundation`: it is the only decoder in the standard
// library, and it is what a caller would otherwise use. The C++ and Rust
// benchmarks read the same file.

let bytes = try loadCatalog()
// `Data` is what Foundation takes, and it is built once, outside the timing.
// Appended byte by byte rather than through a pointer bridge: it runs once, so
// the safe form costs nothing measured.
var catalogData = Data(capacity: bytes.count)
for byte in bytes { catalogData.append(byte) }

// A benchmark that timed a parser which quietly dropped data would be
// worthless: the model is decoded once before anything is timed.
try check(bytes.span)

// MARK: - The headline

report("Full model (catalog, \(bytes.count) B)")
measure(name: "SwiftStack") {
    blackHole(try! JSON.decode(Catalog.self, from: bytes.span))
}
measure(name: "Foundation") {
    blackHole(try! JSONDecoder().decode(CatalogReference.self, from: catalogData))
}

// MARK: - The passes

report("Passes (catalog)")
measure(name: "structural index (with utf8)") {
    blackHole(try! JSON.index(bytes.span).count)
}
measure(name: "structural tape") {
    let index = try! JSON.index(bytes.span)
    blackHole(JSON.structure(bytes.span, borrowing: index).count)
}

// MARK: - What the passes cost inside a decode

// The same decode through a document prepared once, so the difference against
// the headline is exactly the first pass.
let prepared = try! JSON.Parsed(bytes.span)

report("Decode with the passes done once (catalog)")
measure(name: "walk only (prepared)") {
    blackHole(try! prepared.decode(Catalog.self))
}

// MARK: - Scaling

// The same document repeated, decoded as newline-separated values: one index
// and one validation for the whole buffer, then a walk per copy. Reported in
// megabytes per second so the sizes can be compared with each other.
report("Scaling (newline-separated copies of the catalog)")
for repeats in [1, 4, 16] {
    // Bytes, not a String: repeating the document is a copy, and the
    // separator is the one newline byte. Setup is outside the timing, so the
    // element-by-element append costs nothing measured.
    var scaledBytes = UniqueArray<UInt8>(
        capacity: bytes.count &* repeats &+ repeats &- 1)
    for repeatIndex in 0..<repeats {
        if repeatIndex > 0 { scaledBytes.append(0x0a) }
        for byte in bytes { scaledBytes.append(byte) }
    }
    measureThroughput(
        name: "\(repeats) copies (\(scaledBytes.count) B)",
        bytes: scaledBytes.count
    ) {
        blackHole(try! JSON.decodeAll(Catalog.self, from: scaledBytes.span))
    }
}
