import Foundation

func loadCatalog() throws -> UniqueArray<UInt8> {
    let thisFile = URL(fileURLWithPath: #file)
    let path = thisFile
        .deletingLastPathComponent()
        .appendingPathComponent("data/catalog.json")
    let data = try Data(contentsOf: path)
    return UniqueArray(capacity: data.count, copying: data)
}
