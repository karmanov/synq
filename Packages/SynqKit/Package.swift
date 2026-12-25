// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SynqKit",
    platforms: [
        .iOS("27.0"),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "SynqKit",
            targets: ["SynqKit"]
        )
    ],
    targets: [
        .target(
            name: "SynqKit",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "SynqKitTests",
            dependencies: ["SynqKit"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
