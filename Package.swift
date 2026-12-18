// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "SidusHomeBridge",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/CryptoSwift.git", exact: "1.9.0"),
        .package(url: "https://github.com/Bouke/HAP.git", revision: "51e3505a34eb842f7491fda48bb4ef873b16b68c")
    ],
    targets: [
        .executableTarget(name: "SidusHomeBridge", dependencies: ["HAP", "CryptoSwift"]),
        .testTarget(name: "BridgeTests", dependencies: ["SidusHomeBridge"])
    ])
