extension JSON {
    /// A type that can both decode from and encode to JSON.
    ///
    /// The composition of `JSON.Decodable` and `JSON.Encodable`: one
    /// conformance for a model that travels in both directions, such as a
    /// stored entity or a request argument.
    public protocol Codable: JSON.Decodable & JSON.Encodable {}
}
