// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Thyra",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "thyra", targets: ["Thyra"]),
    ],
    targets: [
        // Release builds optimize across the two modules, so the app's calls into the core are inlined
        // and its generics specialized as if they were one.
        .target(name: "ThyraLua"),
        .target(name: "ThyraCore", dependencies: ["ThyraLua"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .executableTarget(name: "Thyra", dependencies: ["ThyraCore"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .testTarget(name: "ThyraCoreTests", dependencies: ["ThyraCore"]),
        .testTarget(name: "ThyraTests", dependencies: ["Thyra", "ThyraCore"]),
    ]
)