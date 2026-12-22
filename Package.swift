// swift-tools-version:6.4
import PackageDescription
import CompilerPluginSupport

let package = Package(
    name: "JSON",
    platforms: [
        .iOS(.v27),
        .tvOS(.v27),
        .macOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(
            name: "JSON",
            targets: ["JSON"]),
    ],
    dependencies: [
        .package(
            name: "ASCII"),
        .package(
            name: "UniqueString"),
        .package(
            name: "Number"),
        .package(
            url: "https://github.com/swiftlang/swift-syntax.git",
            from: "604.0.0"),
    ],
    targets: [
        .macro(
            name: "JSONMacrosPlugin",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]),
        .target(
            name: "JSON",
            dependencies: [
                .target(name: "JSONMacrosPlugin"),
                .product(name: "ASCII", package: "ascii"),
                .product(name: "UniqueString", package: "uniquestring"),
                .product(name: "Number", package: "number"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("Lifetimes"),
                .treatWarning("EmbeddedRestrictions", as: .error)
            ]),
        .testTarget(
            name: "Tests",
            dependencies: [
                .target(name: "JSON"),
                .product(name: "UniqueString", package: "uniquestring"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("Lifetimes"),
                .treatWarning("EmbeddedRestrictions", as: .error)
            ]),
        .executableTarget(
            name: "Benchmarks",
            dependencies: [
                .target(name: "JSON"),
            ],
            path: "./Benchmarks",
            exclude: ["data"],
        ),
    ]
)

// MARK: - custom package source

#if canImport(ObjectiveC)
import Darwin.C
#else
import Glibc
#endif

extension Package.Dependency {
    enum Source: String {
        case local, remote, github

        static var `default`: Self { .github }

        var baseUrl: String {
            switch self {
            case .local: return "../"
            case .remote: return "https://swiftstack.io/"
            case .github: return "https://github.com/swiftstack/"
            }
        }

        func url(for name: String) -> String {
            return self == .local
                ? baseUrl + name.lowercased()
                : baseUrl + name.lowercased() + ".git"
        }
    }

    static func package(name: String) -> Package.Dependency {
        guard let pointer = getenv("SWIFTSTACK") else {
            return .package(name: name, source: .default)
        }
        guard let source = Source(rawValue: String(cString: pointer)) else {
            fatalError("Invalid source. Use local, remote or github")
        }
        return .package(name: name, source: source)
    }

    static func package(name: String, source: Source) -> Package.Dependency {
        return source == .local
            ? .package(name: name, path: source.url(for: name))
            : .package(url: source.url(for: name), branch: "dev")
    }
}
