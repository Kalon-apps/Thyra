// swift-tools-version:5.9
import Foundation
import PackageDescription

// The launcher can be developed without access to the password manager submodule.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasVault = FileManager.default.fileExists(atPath: root.appendingPathComponent("Vault/Package.swift").path)
let vaultKit: [Target.Dependency] = hasVault ? [.product(name: "VaultKit", package: "Vault")] : []
let vaultSettings: [SwiftSetting] = hasVault ? [.define("RAYMARCH_VAULT")] : []

let package = Package(
    name: "Raymarch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "raymarch", targets: ["Raymarch"]),
    ],
    dependencies: hasVault ? [.package(path: "Vault")] : [],
    targets: [
        // Release builds optimize across the two modules, so the app's calls into the core are inlined
        // and its generics specialized as if they were one.
        .target(name: "RayLua"),
        .target(name: "RaymarchCore", dependencies: ["RayLua"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .executableTarget(name: "Raymarch", dependencies: ["RaymarchCore"] + vaultKit,
                          exclude: hasVault ? [] : ["PasswordsExtension.swift"],
                          swiftSettings: vaultSettings + [
                              .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
                          ]),
        .testTarget(name: "RaymarchCoreTests", dependencies: ["RaymarchCore"]),
        .testTarget(name: "RaymarchSecurityTests", dependencies: ["Raymarch", "RaymarchCore"] + vaultKit,
                    exclude: hasVault ? [] : ["PasswordsTests.swift"]),
    ]
)
