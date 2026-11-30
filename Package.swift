// swift-tools-version: 6.4
import PackageDescription

let strictSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .strictMemorySafety()
]

let aemiDependency: Package.Dependency = .package(
    url: "https://github.com/Aemi-Studio/aemi.git",
    revision: "4a09fe9f7d8a0d3d3b0b406456e842eb7064a654"
)

let hmmmlDependency: Package.Dependency = .package(
    url: "https://github.com/g-cqd/AemiHMMML.git",
    revision: "f914cd5897ed9ddb9b09f48323ee15b316b6793f"
)

let package = Package(
    name: "AemiMermaid",
    platforms: [.macOS(.v15), .iOS(.v18), .tvOS(.v18), .watchOS(.v11), .visionOS(.v2)],
    products: [
        .library(name: "AemiMermaidSyntax", targets: ["AemiMermaidSyntax"]),
        .library(name: "AemiMermaidScene", targets: ["AemiMermaidScene"]),
        .library(name: "AemiMermaidLayout", targets: ["AemiMermaidLayout"]),
        .library(name: "AemiMermaidText", targets: ["AemiMermaidText"]),
        .library(name: "AemiMermaidSVG", targets: ["AemiMermaidSVG"]),
        .executable(name: "aemi-mermaid", targets: ["aemi-mermaid"])
    ],
    dependencies: [aemiDependency, hmmmlDependency],
    targets: [
        .target(
            name: "AemiMermaidSyntax",
            dependencies: [
                "AemiMermaidScene",
                .product(name: "AemiInterner", package: "aemi"),
                .product(name: "AemiFrontMatter", package: "AemiHMMML"),
                .product(name: "AemiHMMMLCore", package: "AemiHMMML"),
                .product(name: "AemiYAML", package: "AemiHMMML")
            ],
            swiftSettings: strictSettings
        ),
        .target(name: "AemiMermaidScene", swiftSettings: strictSettings),
        .target(
            name: "AemiMermaidLayout",
            dependencies: ["AemiMermaidSyntax", "AemiMermaidScene"],
            swiftSettings: strictSettings
        ),
        .target(
            name: "AemiMermaidText",
            dependencies: ["AemiMermaidScene"],
            swiftSettings: strictSettings
        ),
        .target(
            name: "AemiMermaidSVG",
            dependencies: ["AemiMermaidScene", "AemiMermaidSyntax"],
            swiftSettings: strictSettings
        ),
        .executableTarget(
            name: "aemi-mermaid",
            dependencies: [
                "AemiMermaidSyntax", "AemiMermaidScene", "AemiMermaidLayout", "AemiMermaidText", "AemiMermaidSVG"
            ],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "AemiMermaidGrowthTests",
            dependencies: [
                "AemiMermaidSyntax", "AemiMermaidScene", "AemiMermaidLayout", "AemiMermaidText",
                .product(name: "AemiTestKit", package: "aemi"),
                .product(name: "AemiMetrics", package: "aemi")
            ],
            swiftSettings: strictSettings
        ),
        .testTarget(
            name: "AemiMermaidTests",
            dependencies: [
                "AemiMermaidSyntax", "AemiMermaidScene", "AemiMermaidLayout", "AemiMermaidText", "AemiMermaidSVG",
                .product(name: "AemiTestKit", package: "aemi"),
                .product(name: "AemiHMMMLCore", package: "AemiHMMML"),
                .product(name: "AemiYAML", package: "AemiHMMML")
            ],
            swiftSettings: strictSettings
        )
    ]
)
