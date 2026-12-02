// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pickly",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Pickly", targets: ["Gallery"])],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"), .package(name: "AppUpdates", path: "shared/updates")],
    targets: [
        .executableTarget(name: "Gallery", dependencies: [.product(name: "Sparkle", package: "Sparkle"), .product(name: "AppUpdates", package: "AppUpdates")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "GalleryTests", dependencies: ["Gallery"])
    ]
)
