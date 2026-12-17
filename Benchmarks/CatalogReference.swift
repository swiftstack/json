import Foundation

// The Foundation reference: the same document, the same fields, but as a
// Copyable Codable model. `Foundation` requires `Decodable`, which requires
// `Copyable`, so it cannot read the ~Copyable `Catalog`.

public struct CatalogReference: Codable {
    public let version: Int
    public let generatedAt: String
    public let store: Store
    public let categories: [String]
    public let promotions: [Promotion]
    public let orders: [Order]
    public let summary: Summary

    public struct Store: Codable {
        public let id: Int
        public let name: String
        public let active: Bool
        public let rating: Double
        public let latitude: Double
        public let longitude: Double
        public let region: String?
    }

    public struct Promotion: Codable {
        public let code: String
        public let percent: Int
        public let active: Bool
        public let multiplier: Double
        public let expires: String?
    }

    public struct Order: Codable {
        public let orderId: String
        public let orderDate: String
        public let customer: Customer
        public let items: [Item]
        public let shipping: Shipping
        public let payment: Payment
        public let subtotal: Double
        public let tax: Double
        public let total: Double
        public let discount: Double
        public let trackingNumber: Int
        public let status: String
        public let coupon: Coupon?
        public let note: String
    }

    public struct Customer: Codable {
        public let customerId: Int
        public let name: String
        public let email: String
        public let verified: Bool
    }

    public struct Item: Codable {
        public let productId: String
        public let name: String
        public let quantity: Int
        public let price: Double
        public let inStock: Bool
        public let weight: Double
        public let serialNumber: Int
        public let tags: [String]
    }

    public struct Shipping: Codable {
        public let method: String
        public let cost: Double
        public let address: Address
    }

    public struct Address: Codable {
        public let street: String
        public let city: String
        public let state: String
        public let zipCode: String
    }

    public struct Payment: Codable {
        public let method: String
        public let last4: String
        public let status: String
    }

    public struct Coupon: Codable {
        public let code: String
        public let percent: Int
    }

    public struct Summary: Codable {
        public let count: Int
        public let revenue: Double
        public let refunded: Bool
        public let averageTicket: Double
        public let exchangeRate: Double
        public let totalScanned: UInt
        public let notes: String?
    }
}
