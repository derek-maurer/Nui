// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "NuiCore",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "NuiCore", targets: ["NuiCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown", exact: "0.9.0"),
    ],
    targets: [
        .target(
            name: "NuiCore",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "NuiCoreTests",
            dependencies: ["NuiCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
