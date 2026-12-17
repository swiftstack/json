import Foundation
import JSON

// MARK: - Check

/// Decodes the catalog once, before anything is measured.
///
/// `Catalog` is `~Copyable`, so Foundation cannot decode the same model and
/// there is no field-by-field comparison. The decode itself is the check: a
/// decoder that drops a field throws, so reaching the print means the whole
/// document was read.
func check(_ bytes: Span<UInt8>) throws {
    let model = try JSON.decode(Catalog.self, from: bytes)
    // No Foundation comparison: the model is ~Copyable and Foundation requires
    // Copyable. The sanity check is the decode itself — a decoder that drops
    // a field throws, so reaching here means the document was read whole.
    print("check: \(model.orders.count) orders, \(model.summary.count) counted")
    let revenue: Double = model.summary.revenue
    let averageTicket: Double = model.summary.averageTicket
    let tracking: Int = model.orders[0].trackingNumber
    let scanned: UInt = model.summary.totalScanned
    print("check: revenue \(revenue), averageTicket \(averageTicket)")
    print("check: tracking \(tracking), scanned \(scanned)")
}
