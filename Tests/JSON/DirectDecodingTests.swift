import Testing

@testable import JSON

// MARK: - Models

private struct Mutable: JSON.Decodable, Equatable {
    var a: Int?
    var b: String?

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.a = try object.optionalInt("a")
            value.b = try object.optional(String.self, "b")
        })
        return value
    }
}

private struct Order: JSON.Decodable, Equatable {
    var id: String = ""
    var total: Double = 0

    init() {}

    init(id: String, total: Double) {
        self.id = id
        self.total = total
    }

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.id = try object.require(String.self, "id")
            value.total = try object.requireDouble("total")
        })
        return value
    }
}

struct DirectDecodingTests {
    @Test("Fields are read and the rest ignored")
    func readsFields() throws {
        let model = try JSON.decode(
            Order.self,
            from: bytes(#"{"id":"a","junk":[1,2,3],"total":9.5}"#))
        #expect(model == Order(id: "a", total: 9.5))
    }

    @Test("Nested containers are skipped, not walked")
    func skipsContainers() throws {
        let document = #"{"skip":{"deep":{"deeper":[1,{"x":2}]}},"id":"z","total":1}"#
        let model = try JSON.decode(Order.self, from: bytes(document))
        #expect(model == Order(id: "z", total: 1))
    }

    @Test("Missing optional fields stay nil")
    func optionals() throws {
        let model = try JSON.decode(Mutable.self, from: bytes(#"{"a":1}"#))
        #expect(model.a == 1)
        #expect(model.b == nil)
    }

    @Test("Key order does not matter")
    func orderIndependence() throws {
        let one = try JSON.decode(Order.self, from: bytes(#"{"id":"a","total":2}"#))
        let other = try JSON.decode(Order.self, from: bytes(#"{"total":2,"id":"a"}"#))
        #expect(one == other)
    }

    @Test("Numbers keep integers exact")
    func integers() throws {
        struct Small: JSON.Decodable {
            var n = 0
            init() {}
            static func decode(from decoder: inout JSON.Decoder) throws -> Self {
                var value = Self()
                try decoder.object({ object in
                    value.n = try object.requireInt("n")
                })
                return value
            }
        }
        let model = try JSON.decode(
            Small.self, from: bytes(#"{"n":9007199254740993}"#))
        #expect(model.n == 9007199254740993)
    }

    @Test("Reals decode as Double")
    func reals() throws {
        let model = try JSON.decode(Order.self, from: bytes(#"{"id":"","total":1.25e2}"#))
        #expect(model.total == 125)
    }

    @Test("Whitespace anywhere is fine")
    func whitespace() throws {
        let document = "{\n\t\"id\" : \"a\" ,\r\n \"total\" : 2\n}"
        #expect(try JSON.decode(Order.self, from: bytes(document)) == Order(id: "a", total: 2))
    }

    @Test("Escapes in values are decoded")
    func escapes() throws {
        let model = try JSON.decode(
            Order.self, from: bytes(#"{"id":"a\u00e9\n","total":0}"#))
        #expect(model.id == "aé\n")
    }

    @Test("Empty object")
    func empty() throws {
        let model = try JSON.decode(Mutable.self, from: bytes("{}"))
        #expect(model.a == nil)
        #expect(model.b == nil)
    }

    @Test("Trailing content is rejected")
    func trailing() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(Order.self, from: bytes(#"{"id":"a","total":1} x"#))
        }
    }

    @Test("Type mismatch names the key")
    func typeMismatch() {
        do {
            _ = try JSON.decode(Order.self, from: bytes(#"{"id":"a","total":"no"}"#))
            Issue.record("expected a type mismatch")
        } catch let error as JSON.DecodeError {
            guard case .typeMismatch(let key, _) = error else {
                Issue.record("wrong error kind")
                return
            }
            #expect(key == "total")
        } catch {
            Issue.record("wrong error kind")
        }
    }

    @Test("Malformed document is rejected")
    func malformed() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(Order.self, from: bytes(#"{"id":"a","total":}"#))
        }
    }

    private func bytes(_ string: String) -> [UInt8] {
        Array(string.utf8)
    }
}

// MARK: - The whole document

private struct Sample: JSON.Decodable, Equatable {
    var orderId = "", orderDate = ""
    var customerId = 0, email = "", customerName = ""
    var productIds: [String] = []
    var quantities: [Int] = []
    var prices: [Double] = []
    var street = "", city = "", state = "", zip = ""
    var method = "", last4 = "", paymentStatus = "", status = ""

    init() {}

    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.orderId = try object.require(String.self, "orderId")
            value.orderDate = try object.require(String.self, "orderDate")
            try object.require(Customer.self, "customer").store(into: &value)
            let items = try object.requireArray(of: Item.self, "items")
            for item in items {
                item.store(into: &value)
            }
            try object.require(Shipping.self, "shipping").store(into: &value)
            try object.require(Payment.self, "payment").store(into: &value)
            value.status = try object.require(String.self, "status")
        })
        return value
    }

    private struct Customer: JSON.Decodable {
        var id = 0, name = "", email = ""
        init() {}
        static func decode(from decoder: inout JSON.Decoder) throws -> Self {
            var value = Self()
            try decoder.object({ object in
                value.id = try object.requireInt("customerId")
                value.name = try object.require(String.self, "name")
                value.email = try object.require(String.self, "email")
            })
            return value
        }
        func store(into sample: inout Sample) {
            sample.customerId = id
            sample.customerName = name
            sample.email = email
        }
    }

    private struct Item: JSON.Decodable {
        var id = ""
        var quantity = 0
        var price = 0.0
        init() {}
        static func decode(from decoder: inout JSON.Decoder) throws -> Self {
            var value = Self()
            try decoder.object({ object in
                value.id = try object.require(String.self, "productId")
                value.quantity = try object.requireInt("quantity")
                value.price = try object.requireDouble("price")
            })
            return value
        }
        func store(into sample: inout Sample) {
            sample.productIds.append(id)
            sample.quantities.append(quantity)
            sample.prices.append(price)
        }
    }

    private struct Shipping: JSON.Decodable {
        var method = "", street = "", city = "", state = "", zip = ""
        init() {}
        static func decode(from decoder: inout JSON.Decoder) throws -> Self {
            var value = Self()
            try decoder.object({ object in
                value.method = try object.require(String.self, "method")
                try object.require(Address.self, "address").store(into: &value)
            })
            return value
        }
        func store(into sample: inout Sample) {
            sample.method = method
            sample.street = street
            sample.city = city
            sample.state = state
            sample.zip = zip
        }
        private struct Address: JSON.Decodable {
            var street = "", city = "", state = "", zip = ""
            init() {}
            static func decode(from decoder: inout JSON.Decoder) throws -> Self {
                var value = Self()
                try decoder.object({ object in
                    value.street = try object.require(String.self, "street")
                    value.city = try object.require(String.self, "city")
                    value.state = try object.require(String.self, "state")
                    value.zip = try object.require(String.self, "zipCode")
                })
                return value
            }
            func store(into shipping: inout Shipping) {
                shipping.street = street
                shipping.city = city
                shipping.state = state
                shipping.zip = zip
            }
        }
    }

    private struct Payment: JSON.Decodable {
        var method = "", last4 = "", status = ""
        init() {}
        static func decode(from decoder: inout JSON.Decoder) throws -> Self {
            var value = Self()
            try decoder.object({ object in
                value.method = try object.require(String.self, "method")
                value.last4 = try object.require(String.self, "last4")
                value.status = try object.require(String.self, "status")
            })
            return value
        }
        func store(into sample: inout Sample) {
            sample.last4 = last4
            sample.paymentStatus = status
        }
    }
}

private let sampleDocument = """
{
  "orderId": "ORD-2025-12345",
  "orderDate": "2025-01-15T10:30:00Z",
  "customer": {
    "customerId": 5678,
    "name": "Michael Chen",
    "email": "michael.chen@example.com"
  },
  "items": [
    { "productId": "PROD-001", "name": "Wireless Mouse", "quantity": 2, "price": 29.99 },
    { "productId": "PROD-002", "name": "USB Cable", "quantity": 3, "price": 9.99 }
  ],
  "shipping": {
    "method": "Express",
    "cost": 15.00,
    "address": {
      "street": "789 Pine Street",
      "city": "Seattle",
      "state": "WA",
      "zipCode": "98101"
    }
  },
  "payment": { "method": "credit_card", "last4": "4242", "status": "paid" },
  "subtotal": 89.95,
  "tax": 8.10,
  "total": 113.05,
  "status": "processing"
}
"""

struct FullDocumentTests {
    @Test("Every field of the sample document is read")
    func wholeDocument() throws {
        let model = try JSON.decode(Sample.self, from: Array(sampleDocument.utf8))
        #expect(model.orderId == "ORD-2025-12345")
        #expect(model.orderDate == "2025-01-15T10:30:00Z")
        #expect(model.customerId == 5678)
        #expect(model.customerName == "Michael Chen")
        #expect(model.email == "michael.chen@example.com")
        #expect(model.productIds == ["PROD-001", "PROD-002"])
        #expect(model.quantities == [2, 3])
        #expect(model.prices == [29.99, 9.99])
        #expect(model.method == "Express")
        #expect(model.street == "789 Pine Street")
        #expect(model.city == "Seattle")
        #expect(model.state == "WA")
        #expect(model.zip == "98101")
        #expect(model.last4 == "4242")
        #expect(model.paymentStatus == "paid")
        #expect(model.status == "processing")
    }

    @Test("Ignored fields do not change the result")
    func extrasIgnored() throws {
        // the same document with a nested value the model never asks for
        let document = """
        {
          "extra": {"deep": [1, 2, 3]},
          "orderId": "ORD-2025-12345",
          "orderDate": "2025-01-15T10:30:00Z",
          "customer": {
            "customerId": 5678,
            "name": "Michael Chen",
            "email": "michael.chen@example.com",
            "unused": [true, false, null]
          },
          "items": [
            { "name": "Wireless Mouse", "productId": "PROD-001", "quantity": 2, "price": 29.99 },
            { "productId": "PROD-002", "name": "USB Cable", "quantity": 3, "price": 9.99 }
          ],
          "shipping": {
            "method": "Express",
            "cost": 15.00,
            "address": {
              "street": "789 Pine Street",
              "city": "Seattle",
              "state": "WA",
              "zipCode": "98101",
              "country": "US"
            }
          },
          "payment": { "method": "credit_card", "last4": "4242", "status": "paid" },
          "subtotal": 89.95,
          "tax": 8.10,
          "total": 113.05,
          "status": "processing"
        }
        """
        let plain = try JSON.decode(Sample.self, from: Array(sampleDocument.utf8))
        let padded = try JSON.decode(Sample.self, from: Array(document.utf8))
        #expect(plain == padded)
    }
}

// MARK: - Required keys

private struct StrictPrice: JSON.Decodable, Equatable {
    var price = 0.0
    init() {}
    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            value.price = try object.requireDouble("price")
        })
        return value
    }
}

private struct TypoPrice: JSON.Decodable {
    var price = 0.0
    init() {}
    static func decode(from decoder: inout JSON.Decoder) throws -> Self {
        var value = Self()
        try decoder.object({ object in
            // the key is asked for with the wrong name, so nothing is read
            value.price = try object.requireDouble("prices")
        })
        return value
    }
}

struct RequiredKeyTests {
    @Test("A present required key is read")
    func present() throws {
        let model = try JSON.decode(StrictPrice.self, from: Array(#"{"price":2.5}"#.utf8))
        #expect(model.price == 2.5)
    }

    @Test("A missing required key is an error")
    func missing() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(StrictPrice.self, from: Array(#"{"note":"x"}"#.utf8))
        }
    }

    @Test("An empty object cannot satisfy a required key")
    func empty() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(StrictPrice.self, from: Array("{}".utf8))
        }
    }

    @Test("A misspelled key in the model is caught")
    func typo() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(TypoPrice.self, from: Array(#"{"price":1}"#.utf8))
        }
    }

    @Test("Extra keys are still ignored")
    func extras() throws {
        let document = #"{"junk":[1,{"x":2}],"price":1,"more":{"y":3}}"#
        let model = try JSON.decode(StrictPrice.self, from: Array(document.utf8))
        #expect(model.price == 1)
    }
}

// Invalid UTF-8 is rejected once, for the whole document, before any string is
// read. Bad bytes inside a string therefore fail at the document level, with or
// without an escape nearby, and string decoding does not check them again.
@Test("Invalid UTF-8 inside a string is rejected by the document, not the string")
func invalidUTF8InsideStringIsRejectedUpFront() {
    let plain: [UInt8] = Array(#"{"b":""#.utf8) + [0xe2, 0x82] + Array(#""}"#.utf8)
    let escaped: [UInt8] = Array(#"{"b":""#.utf8) + [0xe2, 0x82, 0x5c, 0x6e] + Array(#""}"#.utf8)

    for document in [plain, escaped] {
        do {
            _ = try JSON.decode(Mutable.self, from: document)
            Issue.record("accepted invalid UTF-8 in \(document)")
        } catch JSON.DecodeError.invalidUTF8 {
            // expected: rejected by the document-level pass
        } catch {
            Issue.record("wrong error rather than invalidUTF8")
        }
    }
}
