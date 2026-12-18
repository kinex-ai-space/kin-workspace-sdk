// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "kin_workspace",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .library(name: "kin-workspace", targets: ["kin_workspace"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        .package(url: "https://github.com/clerk/clerk-ios", from: "1.8.1")
    ],
    targets: [
        .target(
            name: "kin_workspace",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "ClerkKit", package: "clerk-ios"),
                .product(name: "ClerkKitUI", package: "clerk-ios")
            ],
            resources: [.process("PrivacyInfo.xcprivacy")]
        )
    ]
)
