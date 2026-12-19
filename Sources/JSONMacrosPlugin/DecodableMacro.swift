import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

struct DecodableMacro: MemberMacro, ExtensionMacro {
    static let name = "JSONDecodable"

    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard declaration.as(StructDeclSyntax.self) != nil else {
            throw MacroError.notAStruct(name, declaration.introducer.text)
        }
        return [
            try ExtensionDeclSyntax("extension \(type): JSON.Decodable {}")
        ]
    }

    static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let structDecl = declaration.as(StructDeclSyntax.self) else {
            throw MacroError.notAStruct(name, declaration.introducer.text)
        }

        let visibility = structDecl.isPublic ? "public " : ""
        let properties = rawProperties(of: structDecl)
        let locals = try properties.map { try decodeLocal(for: $0) }

        // An initializer declared in the body suppresses the memberwise one
        // the compiler synthesizes. When there is none, decoding builds the
        // value through that memberwise initializer and leaves it in place, so
        // a model can still be constructed to be encoded back. When there is
        // one, a private helper under `json_` labels cannot collide with it.
        let hasInitializer = structDecl.memberBlock.members.contains {
            $0.decl.is(InitializerDeclSyntax.self)
        }

        var members: [DeclSyntax] = []
        if hasInitializer, !properties.isEmpty {
            members.append(
                DeclSyntax(stringLiteral: try helperInitializer(properties: properties)))
        }

        var code = "\(visibility)static func decode(from decoder: inout JSON.Decoder) throws -> Self {\n"
        code += "    var reader = try decoder.beginObject()\n"
        code += "    defer { reader.endObject() }\n"
        for local in locals {
            code += indent(local, by: 4)
            code += "\n"
        }
        if properties.isEmpty {
            code += "    return Self()\n"
        } else {
            let arguments = properties.map { property in
                "\(hasInitializer ? "json_" : "")\(property.name): \(localName(for: property))"
            }.joined(separator: ", ")
            code += "    return Self(\(arguments))\n"
        }
        code += "}"
        members.append(DeclSyntax(stringLiteral: code))
        return members
    }
}

private func localName(for property: RawProperty) -> String {
    "_jsonValue_\(property.name)"
}

private func helperInitializer(properties: [RawProperty]) throws -> String {
    var parameters: [String] = []
    var assignments: [String] = []
    for property in properties {
        guard let typeSyntax = property.typeSyntax else {
            throw MacroError.propertyWithoutType(DecodableMacro.name, property.name)
        }
        let label = "json_\(property.name)"
        parameters.append("\(label): consuming \(typeSyntax.trimmedDescription)")
        assignments.append("    self.\(property.memberAccess) = \(label)")
    }
    let parameterList = parameters.joined(separator: ", ")
    let body = assignments.joined(separator: "\n")
    return """
    private init(\(parameterList)) {
    \(body)
    }
    """
}

private func decodeLocal(for property: RawProperty) throws -> String {
    guard let typeSyntax = property.typeSyntax else {
        throw MacroError.propertyWithoutType(DecodableMacro.name, property.name)
    }
    if property.isLetWithInitializer {
        throw MacroError.letWithInitializer(property.name)
    }
    guard let type = PropertyType(typeSyntax) else {
        throw MacroError.unsupportedType(
            DecodableMacro.name,
            property.name,
            typeSyntax.trimmedDescription)
    }

    let key = "\"\(property.name)\""
    let value = localName(for: property)

    switch type {
    case .array(let element):
        let source = "_jsonSource_\(property.name)"
        let elementVariable = "_jsonElement_\(property.name)"
        return """
        let \(source) = try reader.requireArray(of: \(element).self, \(key))
        var \(value): [\(element)] = []
        \(value).reserveCapacity(\(source).count)
        for \(elementVariable) in \(source) {
            \(value).append(\(elementVariable))
        }
        """
    case .bool:
        return "let \(value) = try reader.requireBool(\(key))"
    case .int:
        return "let \(value) = try reader.requireInt(\(key))"
    case .uint:
        return "let \(value) = try reader.requireUInt(\(key))"
    case .double:
        return "let \(value) = try reader.requireDouble(\(key))"
    case .uniqueString:
        return "let \(value) = try reader.requireString(\(key))"
    case .model(let name):
        return "let \(value) = try reader.require(\(name).self, \(key))"
    case .uniqueArray(let element):
        return "let \(value) = try reader.requireArray(of: \(element).self, \(key))"
    case .optional(let wrapped):
        guard let expression = optionalExpression(wrapped, key: key) else {
            throw MacroError.unsupportedType(
                DecodableMacro.name,
                property.name,
                typeSyntax.trimmedDescription)
        }
        return "let \(value) = \(expression)"
    }
}

private func optionalExpression(
    _ type: PropertyType,
    key: String
) -> String? {
    switch type {
    case .bool:
        return "try reader.optionalBool(\(key))"
    case .int:
        return "try reader.optionalInt(\(key))"
    case .uint:
        return "try reader.optional(UInt.self, \(key))"
    case .double:
        return "try reader.optionalDouble(\(key))"
    case .uniqueString:
        return "try reader.optionalString(\(key))"
    case .model(let name):
        return "try reader.optional(\(name).self, \(key))"
    case .uniqueArray(let element):
        return "try reader.optionalArray(of: \(element).self, \(key))"
    case .array, .optional:
        return nil
    }
}
