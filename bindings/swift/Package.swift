// swift-tools-version: 5.9
import PackageDescription

// Run `python3 scripts/build_swift.py` first. It builds the Rust core and
// writes the Swift code that calls it. Git ignores both.
let package = Package(
    name: "PaicerCore",
    platforms: [.iOS(.v17)],
    products: [.library(name: "PaicerCore", targets: ["PaicerCore"])],
    targets: [
        .binaryTarget(name: "PaicerCoreFFI", path: "build/PaicerCoreFFI.xcframework"),
        .target(name: "PaicerCore", dependencies: ["PaicerCoreFFI"]),
        .testTarget(name: "PaicerCoreTests", dependencies: ["PaicerCore"]),
    ]
)
