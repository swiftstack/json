// MARK: - Macros

/// Generates `encode(to:)` from a struct's stored properties.
///
/// Each property is written under its own name, in declaration order:
///
/// ```swift
/// @JSONEncodable
/// struct Customer {
///     var customerId: Int
///     var name: String
/// }
/// ```
@attached(member, names: named(encode))
@attached(extension, conformances: JSON.Encodable)
public macro JSONEncodable() = #externalMacro(
    module: "JSONMacrosPlugin",
    type: "EncodableMacro")

/// Generates `decode(from:)` from a struct's stored properties.
///
/// Each property is read by its own name, as in the hand-written decoders.
/// Optionals use the `optional` readers, arrays of models go through
/// `requireArray`, and a `let` property is supported because the macro also
/// generates the initializer that fills it.
///
/// ```swift
/// @JSONDecodable
/// struct Customer {
///     var customerId: Int
///     var name: String
/// }
/// ```
@attached(member, names: named(init), named(decode))
@attached(extension, conformances: JSON.Decodable)
public macro JSONDecodable() = #externalMacro(
    module: "JSONMacrosPlugin",
    type: "DecodableMacro")
