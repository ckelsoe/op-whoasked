// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpWhoasked",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "op-whoasked", targets: ["OpWhoasked"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0")
    ],
    targets: [
        .target(name: "Core"),
        .executableTarget(
            name: "OpWhoasked",
            dependencies: ["Core", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "CoreTests", dependencies: ["Core"]),
    ]
)
