// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [
    .library(name: "FootprintCore", targets: ["FootprintCore"])
]

var targets: [Target] = [
    // Scanning, analysis and safety rules. No UI, so it also builds and runs its tests on Linux.
    .target(name: "FootprintCore"),
    .testTarget(name: "FootprintCoreTests", dependencies: ["FootprintCore"]),
]

#if os(macOS)
products.append(.executable(name: "Footprint", targets: ["Footprint"]))
targets.append(.executableTarget(name: "Footprint", dependencies: ["FootprintCore"]))
#endif

let package = Package(
    name: "Footprint",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
