import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

struct EncodableMacro: MemberMacro, ExtensionMacro {
    static let name = "JSONEncodable"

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
            try ExtensionDeclSyntax("extension \(type): JSON.Encodable {}")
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
        var lines = [
            "\(visibility)func encode(to encoder: inout JSON.Encoder) throws {",
        ]
        lines += [
            "    encoder.beginObject()",
        ]
        for property in properties {
            lines.append("    encoder.encode(key: \"\(property.name)\")")
            lines.append("    try encoder.encode(self.\(property.memberAccess))")
        }
        lines.append("    encoder.endObject()")
        lines.append("}")

        return [DeclSyntax(stringLiteral: lines.joined(separator: "\n"))]
    }
}
