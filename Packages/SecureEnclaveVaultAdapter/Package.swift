// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SecureEnclaveVaultAdapter",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "SecureEnclaveVaultAdapter", targets: ["SecureEnclaveVaultAdapter"])
    ],
    dependencies: [
        .package(path: "../SmaltiCore")
    ],
    targets: [
        .target(
            name: "SecureEnclaveVaultAdapter",
            dependencies: [.product(name: "SmaltiCore", package: "SmaltiCore")]),
        .testTarget(
            name: "SecureEnclaveVaultAdapterTests",
            dependencies: [
                "SecureEnclaveVaultAdapter",
                .product(name: "SmaltiCore", package: "SmaltiCore"),
                .product(name: "SmaltiCoreTestSupport", package: "SmaltiCore"),
            ]),
    ]
)
