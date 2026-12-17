import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

// MARK: - Plugin

@main
struct JSONMacros: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        EncodableMacro.self,
        DecodableMacro.self,
    ]
}

// MARK: - Errors

enum MacroError: CustomStringConvertible, Error {
    case notAStruct(String, String)
    case propertyWithoutType(String, String)
    case unsupportedType(String, String, String)
    case letWithInitializer(String)

    var description: String {
        switch self {
        case .notAStruct(let macro, let kind):
            "\(macro) applies to a struct, not to \(kind)"
        case .propertyWithoutType(let macro, let name):
            "\(macro): property \(name) needs an explicit type; the macro cannot infer one"
        case .unsupportedType(let macro, let name, let type):
            "\(macro): property \(name) has type \(type), which this macro cannot read"
        case .letWithInitializer(let name):
            "property \(name) is a let with an initial value; it cannot be assigned in init(from:)"
        }
    }
}

// MARK: - Properties

struct RawProperty {
    let name: String
    let memberAccess: String
    let typeSyntax: TypeSyntax?
    let isLetWithInitializer: Bool
}

func rawProperties(of declaration: StructDeclSyntax) -> [RawProperty] {
    var properties: [RawProperty] = []
    for member in declaration.memberBlock.members {
        guard
            let variable = member.decl.as(VariableDeclSyntax.self),
            !variable.isStaticOrClass
        else { continue }
        let isLet = variable.bindingSpecifier.tokenKind == .keyword(.let)
        for binding in variable.bindings {
            guard
                binding.accessorBlock == nil,
                let pattern = binding.pattern.as(IdentifierPatternSyntax.self)
            else { continue }
            let identifier = pattern.identifier
            properties.append(RawProperty(
                name: identifier.text,
                memberAccess: identifier.trimmedDescription,
                typeSyntax: binding.typeAnnotation?.type,
                isLetWithInitializer: isLet && binding.initializer != nil))
        }
    }
    return properties
}

// MARK: - Types

indirect enum PropertyType {
    case bool
    case int
    case uint
    case double
    case uniqueString
    case model(String)
    case optional(PropertyType)
    case array(element: String)
    case uniqueArray(element: String)

    init?(_ syntax: TypeSyntax) {
        if let optional = syntax.as(OptionalTypeSyntax.self) {
            guard let wrapped = PropertyType(optional.wrappedType) else { return nil }
            self = .optional(wrapped)
            return
        }

        if let array = syntax.as(ArrayTypeSyntax.self) {
            self = .array(element: array.element.trimmedDescription)
            return
        }

        if let identifier = syntax.as(IdentifierTypeSyntax.self) {
            let name = identifier.name.text
            let firstArgument = identifier.genericArgumentClause?.arguments.first?
                .argument.as(TypeSyntax.self)
            if name == "Optional", let argument = firstArgument {
                guard let wrapped = PropertyType(argument) else { return nil }
                self = .optional(wrapped)
                return
            }
            if name == "Array", let argument = firstArgument {
                self = .array(element: argument.trimmedDescription)
                return
            }
            if name == "UniqueArray", let argument = firstArgument {
                self = .uniqueArray(element: argument.trimmedDescription)
                return
            }
            switch name {
            case "Bool": self = .bool
            case "Int": self = .int
            case "UInt": self = .uint
            case "Double": self = .double
            case "UniqueString": self = .uniqueString
            default: self = .model(syntax.trimmedDescription)
            }
            return
        }

        if syntax.as(MemberTypeSyntax.self) != nil {
            self = .model(syntax.trimmedDescription)
            return
        }

        return nil
    }
}

// MARK: - Shared helpers

func indent(_ text: String, by spaces: Int) -> String {
    let prefix = String(repeating: " ", count: spaces)
    return text.split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.isEmpty ? "" : prefix + $0 }
        .joined(separator: "\n")
}

extension VariableDeclSyntax {
    var isStaticOrClass: Bool {
        modifiers.contains { modifier in
            modifier.name.tokenKind == .keyword(.static)
                || modifier.name.tokenKind == .keyword(.class)
        }
    }
}

extension StructDeclSyntax {
    var isPublic: Bool {
        modifiers.contains { $0.name.tokenKind == .keyword(.public) }
    }
}
