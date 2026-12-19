import Testing
import JSON

@JSONDecodable
@JSONEncodable
struct MacroCustomer {
    var customerId: Int = 0
    var name: String = ""
    var email: String? = nil

    init() {}
}

@JSONDecodable
@JSONEncodable
struct MacroOrder {
    var orderId: String = ""
    var total: Double = 0
    var paid: Bool = false
    var customer: MacroCustomer = MacroCustomer()
    var tags: [MacroCustomer] = []

    init() {}
}

@JSONDecodable
@JSONEncodable
struct MacroAccount {
    let id: Int
    let name: String
}

@JSONDecodable
@JSONEncodable
public struct MacroPublic {
    public var id: Int
    public var name: String
}

@Suite("macro")
struct MacroTests {
    @Test("Fields are read by their own names")
    func fields() throws {
        let order = try JSON.decode(
            MacroOrder.self,
            from: Array(#"{"orderId":"A","total":1.5,"paid":true,"customer":{"customerId":7,"name":"Ann","email":"a@b"},"tags":[]}"#.utf8))
        #expect(order.orderId == "A")
        #expect(order.total == 1.5)
        #expect(order.paid)
        #expect(order.customer.customerId == 7)
        #expect(order.tags.isEmpty)
    }

    @Test("An optional takes absence and null alike")
    func optional() throws {
        let absent = try JSON.decode(
            MacroCustomer.self,
            from: Array(#"{"customerId":1,"name":"Ann"}"#.utf8))
        #expect(absent.email == nil)

        let nulled = try JSON.decode(
            MacroCustomer.self,
            from: Array(#"{"customerId":1,"name":"Ann","email":null}"#.utf8))
        #expect(nulled.email == nil)

        let present = try JSON.decode(
            MacroCustomer.self,
            from: Array(#"{"customerId":1,"name":"Ann","email":"a@b"}"#.utf8))
        #expect(present.email == "a@b")
    }

    @Test("Arrays of models are read")
    func array() throws {
        let order = try JSON.decode(
            MacroOrder.self,
            from: Array(#"{"orderId":"A","total":0,"paid":false,"customer":{"customerId":1,"name":"N"},"tags":[{"customerId":2,"name":"M"},{"customerId":3,"name":"O"}]}"#.utf8))
        #expect(order.tags.count == 2)
        #expect(order.tags[1].name == "O")
    }

    @Test("A missing required key is an error")
    func missing() {
        #expect(throws: JSON.DecodeError.self) {
            try JSON.decode(
                MacroCustomer.self,
                from: Array(#"{"customerId":1}"#.utf8))
        }
    }

    @Test("Let properties are decoded and encoded")
    func lets() throws {
        let account = try JSON.decode(
            MacroAccount.self,
            from: Array(#"{"id":7,"name":"Ann"}"#.utf8))
        #expect(account.id == 7)
        #expect(account.name == "Ann")
        let encoded = collected(try JSON.encode(account))
        #expect(encoded == Array(#"{"id":7,"name":"Ann"}"#.utf8))
    }

    @Test("Encoding follows the property order")
    func encode() throws {
        let order = try JSON.decode(
            MacroOrder.self,
            from: Array(#"{"orderId":"A","total":1.5,"paid":true,"customer":{"customerId":7,"name":"Ann","email":"a@b"},"tags":[]}"#.utf8))
        let encoded = collected(try JSON.encode(order))
        #expect(encoded == Array(#"{"orderId":"A","total":1.5,"paid":true,"customer":{"customerId":7,"name":"Ann","email":"a@b"},"tags":[]}"#.utf8))
    }

    @Test("A model without its own initializer keeps the memberwise one")
    func memberwise() throws {
        let value = MacroPublic(id: 1, name: "Ann")
        let encoded = collected(try JSON.encode(value))
        #expect(encoded == Array(#"{"id":1,"name":"Ann"}"#.utf8))
    }

    @Test("A public model conforms through the macro")
    func publicModel() throws {
        let value = try JSON.decode(
            MacroPublic.self,
            from: Array(#"{"id":3,"name":"Ada"}"#.utf8))
        #expect(value.id == 3)
        #expect(value.name == "Ada")
        let encoded = collected(try JSON.encode(value))
        #expect(encoded == Array(#"{"id":3,"name":"Ada"}"#.utf8))
    }
}
